import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../features/library/data/library_providers.dart' show storageManagerServiceProvider;
import '../diagnostics/error_journal.dart';
import '../shared/text/clock.dart';
import '../storage/storage_manager/insufficient_storage_exception.dart';
import '../storage/storage_manager/storage_manager_service.dart';
import '../theme/design_system/app_spacing.dart';
import 'crop_frame.dart';
import 'crop_geometry.dart';
import 'pick_video.dart';
import 'video_export.dart';

/// Page « Recadrer » d'une vidéo de fond : la zone gardée, l'extrait, puis la conversion en un clip léger. Se ferme avec
/// le chemin de ce clip dans le cache de l'app, ou sans rien si on la quitte, même en pleine conversion.
class VideoCropScreen extends ConsumerStatefulWidget {
  const VideoCropScreen({
    super.key,
    required this.source,
    required this.preview,
    this.converter = const VideoConverter(),
  });

  /// Adresse `content://` ou `file://` de la vidéo d'origine, jamais modifiée.
  final String source;

  /// Prête à être jouée (voir [openPreview]) ; la page la libère.
  final VideoPlayerController preview;

  final VideoConverter converter;

  @override
  ConsumerState<VideoCropScreen> createState() => _VideoCropScreenState();
}

class _VideoCropScreenState extends ConsumerState<VideoCropScreen> {
  late final Size _media = widget.preview.value.size;
  late final Duration _length = widget.preview.value.duration;

  /// Lu une fois : plier ou tourner le téléphone ne change pas le cadre sous les doigts.
  late final Size _target = videoTarget(screenTarget(context));
  late Rect _crop = centeredCrop(_media, _target.aspectRatio);

  Duration _start = Duration.zero;
  late Duration _end = _length < kMaxClip ? _length : kMaxClip;

  /// `null` pendant la conversion.
  late VideoPlayerController? _preview = widget.preview;
  bool _trimming = false;
  bool _seeking = false;

  /// De 0 à 1 ; `null` hors conversion.
  double? _progress;

  /// « Arrêter » a pu être touché avant même que le téléphone ne commence.
  bool _stopped = false;

  Size get _clipSize => exportSize(media: _media, crop: _crop, target: _target);

  @override
  void initState() {
    super.initState();
    _preview!.addListener(_loop);
    unawaited(_preview!.play());
  }

  @override
  void dispose() {
    if (_progress != null) unawaited(widget.converter.cancel());
    unawaited(_closePreview());
    super.dispose();
  }

  Future<void> _closePreview() async {
    final VideoPlayerController? preview = _preview;
    _preview = null;
    preview?.removeListener(_loop);
    await preview?.dispose();
  }

  /// Au bout de l'extrait, retour à son début.
  void _loop() {
    final VideoPlayerValue value = _preview!.value;
    if (_trimming || !value.isInitialized) return;
    if (value.position >= _end || value.isCompleted) unawaited(_playFrom(_start));
  }

  Future<void> _playFrom(Duration position) async {
    if (_seeking) return;
    _seeking = true;
    try {
      await _preview?.seekTo(position);
      await _preview?.play();
    } finally {
      _seeking = false;
    }
  }

  /// Trente secondes au plus, une au moins : la poignée tirée entraîne l'autre.
  void _trim(RangeValues values) {
    Duration start = Duration(milliseconds: values.start.round());
    Duration end = Duration(milliseconds: values.end.round());
    final bool startMoved = start != _start;
    final Duration shortest = _length < kMinClip ? _length : kMinClip;
    if (end - start > kMaxClip) {
      startMoved ? end = start + kMaxClip : start = end - kMaxClip;
    } else if (end - start < shortest) {
      startMoved ? start = end - shortest : end = start + shortest;
    }
    if (start < Duration.zero) (start, end) = (Duration.zero, shortest);
    if (end > _length) (start, end) = (_length - shortest, _length);

    if (!_trimming) unawaited(_preview?.pause());
    _trimming = true;
    // L'image du bord qu'on règle.
    unawaited(_preview?.seekTo(startMoved ? start : end));
    setState(() {
      _start = start;
      _end = end;
    });
  }

  void _endTrim(RangeValues _) {
    _trimming = false;
    unawaited(_playFrom(_start));
  }

  Future<void> _convert() async {
    // Un second appui peut arriver avant que le bouton ne soit redessiné.
    if (_progress != null) return;
    final NavigatorState navigator = Navigator.of(context);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final StorageManagerService storage = ref.read(storageManagerServiceProvider);
    final Size size = _clipSize;
    _stopped = false;
    setState(() => _progress = 0);
    File? clip;
    bool kept = false;
    try {
      // Le clip, puis sa copie dans le dossier de l'app.
      await storage.checkAvailableStorage(2 * clipBytes(size, _end - _start));
      // L'aperçu d'abord libéré : un téléphone modeste ne sait pas lire deux vidéos 4K à la fois.
      await _closePreview();
      clip = await StorageManagerService.newCropFile('.mp4');
      final bool done = mounted &&
          !_stopped &&
          await widget.converter.convert(
            source: widget.source,
            output: clip.path,
            crop: _crop,
            size: size,
            start: _start,
            end: _end,
            onProgress: (progress) {
              if (mounted && _progress != null) setState(() => _progress = progress);
            },
          );
      if (done && mounted) {
        kept = true;
        _progress = null;
        navigator.pop(clip.path);
        return;
      }
    } on InsufficientStorageException {
      messenger.showSnackBar(const SnackBar(content: Text('Pas assez de place sur le téléphone.')));
    } on Object catch (error, stack) {
      recordError('Vibe', error, stack);
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Ton téléphone n\'arrive pas à convertir cette vidéo.')),
        );
      }
    } finally {
      if (!kept && clip != null) await StorageManagerService.discardCachedFile(clip);
    }
    await _reopenPreview();
  }

  void _stop() {
    _stopped = true;
    unawaited(widget.converter.cancel());
  }

  Future<void> _reopenPreview() async {
    if (!mounted) return;
    if (_preview == null) {
      try {
        final VideoPlayerController preview = await openPreview(widget.source);
        if (!mounted) return unawaited(preview.dispose());
        _preview = preview..addListener(_loop);
        unawaited(_playFrom(_start));
      } on Object catch (error, stack) {
        // Vidéo effacée entre-temps : le cadre reste, sans image.
        recordError('Vibe', error, stack);
      }
    }
    if (mounted) setState(() => _progress = null);
  }

  @override
  Widget build(BuildContext context) {
    final double? progress = _progress;
    final VideoPlayerController? preview = _preview;
    final Duration kept = _end - _start;
    final int megabytes = math.max(1, (clipBytes(_clipSize, kept) / 1e6).round());
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Annuler',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Recadrer'),
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.s, AppSpacing.m, AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (progress == null) ...[
                const Text('Déplace la vidéo, pince pour zoomer.', textAlign: TextAlign.center),
                const SizedBox(height: AppSpacing.s),
              ],
              Expanded(
                child: progress == null
                    ? CropFrame(
                        mediaSize: _media,
                        aspectRatio: _target.aspectRatio,
                        crop: _crop,
                        onChanged: (crop) => setState(() => _crop = crop),
                        child: preview == null ? const SizedBox.shrink() : VideoPlayer(preview),
                      )
                    : _Converting(progress: progress),
              ),
              if (progress == null) ...[
                RangeSlider(
                  max: _length.inMilliseconds.toDouble(),
                  values: RangeValues(_start.inMilliseconds.toDouble(), _end.inMilliseconds.toDouble()),
                  semanticFormatterCallback: (value) => clock(Duration(milliseconds: value.round())),
                  onChanged: _trim,
                  onChangeEnd: _endTrim,
                ),
                Text(
                  'De ${clock(_start)} à ${clock(_end)} · ${(kept.inMilliseconds / 1000).round()} s · '
                  'environ $megabytes Mo',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: AppSpacing.s),
                FilledButton(onPressed: _convert, child: const Text('Valider')),
              ] else
                OutlinedButton(onPressed: _stop, child: const Text('Arrêter')),
            ],
          ),
        ),
      ),
    );
  }
}

class _Converting extends StatelessWidget {
  const _Converting({required this.progress});

  final double progress;

  @override
  Widget build(BuildContext context) {
    // Rien de mesuré encore : pas de « 0 % » qui semblerait bloqué.
    final String? percent = progress > 0 ? '${(progress * 100).round()} %' : null;
    return Center(
      child: SingleChildScrollView(
        child: Column(
          children: [
            CircularProgressIndicator(
              value: percent == null ? null : progress,
              // Le tour complet reste visible : à 4 %, on ne voyait qu'un point.
              backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              semanticsLabel: 'Préparation de la vidéo',
              semanticsValue: percent,
            ),
            const SizedBox(height: AppSpacing.m),
            Text(
              percent == null ? 'Préparation de la vidéo…' : 'Préparation de la vidéo… $percent',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
