import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../core/diagnostics/error_journal.dart';
import '../../../core/theme/vibe_engine/neon/neon_analysis.dart';
import '../../../core/theme/vibe_engine/neon/neon_signal.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import 'window_backdrop.dart';

/// Nuit bleue affichée sans image, pendant son décodage ou s'il échoue.
const Color kWindowNight = Color(0xFF050D1A);

/// Fond de la Vibe "Behind the window" : l'image de l'utilisateur vue derrière
/// une vitre de gratte-ciel. Ses néons respirent et crépitent avec les basses
/// (neon_signal.dart), la pluie coule dessus (behind_window.frag).
///
/// Shader indisponible (chargement, appareil sans support) : l'image seule, sans
/// effet ni erreur visible.
class BehindWindowBackground extends StatefulWidget {
  const BehindWindowBackground({
    super.key,
    required this.tempo,
    required this.imagePath,
    required this.animation,
    required this.rain,
  });

  final TempoSyncController tempo;
  final String? imagePath;
  final WindowAnimation animation;
  final bool rain;

  @override
  State<BehindWindowBackground> createState() => _BehindWindowBackgroundState();
}

class _BehindWindowBackgroundState extends State<BehindWindowBackground> {
  // Partagés par toutes les instances : ils ne dépendent d'aucune playlist,
  // inutile de les recharger à chaque ouverture du lecteur. Résultats et non
  // futurs : un chargement raté est ainsi retenté à l'ouverture suivante.
  static ui.FragmentProgram? _program;
  static ui.Image? _blankImage;
  // Dernière image décodée : rouvrir le lecteur sur la même playlist ne redécode
  // rien. Remplacée seulement quand le chemin ou, nettement, la taille cible
  // change (voir _syncBackdrop).
  static final ValueNotifier<WindowBackdrop?> _decoded = ValueNotifier(null);
  // Zap rapide : seul le dernier chargement demandé peut remplir le cache, un
  // plus lent parti avant est jeté. La clé évite de relancer le même chargement
  // à chaque rebuild, y compris après un échec.
  static int _requestId = 0;
  static String? _pendingKey;

  ui.FragmentShader? _shader;
  ui.Image? _blank;
  // Poignée propre à cette instance : la page Vibe d'une autre playlist décode
  // la sienne pendant que le Lecteur reste derrière, sans lui retirer son image.
  WindowBackdrop? _held;
  late _NeonClock _clock = _NeonClock(_backdrop?.analysis ?? NeonAnalysis.dark, widget.animation);

  /// Image tenue, seulement si c'est bien celle de la Vibe affichée.
  WindowBackdrop? get _backdrop => _held?.path == widget.imagePath ? _held : null;

  @override
  void initState() {
    super.initState();
    _decoded.addListener(_onDecoded);
    _loadShader();
  }

  @override
  void dispose() {
    _decoded.removeListener(_onDecoded);
    _held?.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Premier affichage, puis changement de taille d'écran (rotation).
    _syncBackdrop();
  }

  @override
  void didUpdateWidget(covariant BehindWindowBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncBackdrop();
  }

  Future<void> _loadShader() async {
    try {
      final ui.FragmentProgram program =
          _program ??= await ui.FragmentProgram.fromAsset('assets/shaders/behind_window.frag');
      final ui.Image blank = _blankImage ??= await _paintBlank();
      if (!mounted) return;
      setState(() {
        _shader = program.fragmentShader();
        _blank = blank;
      });
    } catch (error, stack) {
      // Dégradation silencieuse : l'image reste affichée sans effet.
      recordError('Vibe', error, stack);
    }
  }

  /// Un sampler exige une image, même quand le shader ne la lit pas.
  static Future<ui.Image> _paintBlank() {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(0, 0, 1, 1), Paint()..color = Colors.black);
    return recorder.endRecording().toImage(1, 1);
  }

  /// Une image vient d'être décodée, demandée ici ou par une autre instance.
  void _onDecoded() {
    if (_decoded.value?.path == widget.imagePath) setState(_holdDecoded);
  }

  void _holdDecoded() {
    final WindowBackdrop? previous = _held;
    _held = _decoded.value!.clone();
    // L'ancienne image n'est libérée qu'après la frame qui affiche déjà la
    // nouvelle : le shader ne doit jamais peindre une ui.Image disposée.
    if (previous != null) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => previous.dispose())
        ..ensureVisualUpdate();
    }
  }

  /// Lance le décodage de l'image si aucune déjà décodée ne correspond au chemin
  /// et à la taille de l'écran (pixels physiques, pour une image nette sans en
  /// décoder plus que l'écran).
  void _syncBackdrop() {
    final String? path = widget.imagePath;
    if (path == null || path.isEmpty) return;
    if (_backdrop == null && _decoded.value?.path == path) _holdDecoded();
    final Size screen = MediaQuery.sizeOf(context) * MediaQuery.devicePixelRatioOf(context);
    final WindowBackdrop? held = _backdrop;
    if (held != null &&
        !windowDecodeSizeChanged(
          held.decodeSize,
          windowDecodeSize(held.sourceWidth, held.sourceHeight, screen),
        )) {
      // Retour sur cette image pendant qu'une autre charge : l'autre est
      // abandonnée, sinon elle prendrait sa place dans le cache.
      _requestId++;
      _pendingKey = null;
      return;
    }
    final String key = '$path|${screen.width.round()}x${screen.height.round()}';
    if (key == _pendingKey) return;
    _pendingKey = key;
    _loadBackdrop(path, screen, ++_requestId);
  }

  static Future<void> _loadBackdrop(String path, Size screen, int requestId) async {
    final WindowBackdrop? loaded = await loadWindowBackdrop(path, screen);
    if (requestId != _requestId) {
      loaded?.dispose();
      return;
    }
    // Échec (fichier absent, illisible, format non supporté) : la nuit reste
    // affichée, et la clé en attente empêche de réessayer en boucle.
    if (loaded == null) return;
    final WindowBackdrop? previous = _decoded.value;
    _decoded.value = loaded;
    // Rien ne peint avec cette poignée-là : chaque instance a la sienne.
    previous?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final NeonAnalysis analysis = _backdrop?.analysis ?? NeonAnalysis.dark;
    if (!_clock.matches(analysis, widget.animation)) _clock = _NeonClock(analysis, widget.animation);
    return CustomPaint(
      size: Size.infinite,
      painter: _BehindWindowPainter(
        tempo: widget.tempo,
        clock: _clock,
        shader: _shader,
        blank: _blank,
        backdrop: _backdrop,
        rain: widget.rain,
        still: MediaQuery.disableAnimationsOf(context),
      ),
    );
  }
}

/// Fait avancer les enseignes d'une image avec la musique, une fois par frame.
class _NeonClock {
  _NeonClock(this.analysis, this.animation) : signal = NeonSignal(analysis.zones, animation.preset);

  final NeonAnalysis analysis;
  final WindowAnimation animation;
  final NeonSignal signal;
  final NeonMusic _music = NeonMusic();
  double? _last;

  bool matches(NeonAnalysis analysis, WindowAnimation animation) =>
      identical(analysis, this.analysis) && animation == this.animation;

  void advance(TempoSyncController tempo, {required bool still}) {
    final double now = tempo.elapsedSeconds;
    if (still) return signal.hold();
    // Même frame repeinte (défilement, changement de réglage) : déjà calculée.
    if (now == _last) return;
    final double beat = 60 / tempo.bpm.clamp(40, 240);
    _music.advance(now - (_last ?? now), bass: tempo.bassLevel, pulse: tempo.pulse, beat: beat);
    signal.advance(now, music: _music, beat: beat);
    _last = now;
  }
}

class _BehindWindowPainter extends CustomPainter {
  _BehindWindowPainter({
    required this.tempo,
    required this.clock,
    required this.shader,
    required this.blank,
    required this.backdrop,
    required this.rain,
    required this.still,
  }) : super(repaint: still ? null : tempo);

  final TempoSyncController tempo;
  final _NeonClock clock;
  final ui.FragmentShader? shader;
  final ui.Image? blank;
  final WindowBackdrop? backdrop;
  final bool rain;

  /// Le téléphone demande de réduire les animations : enseignes allumées sans
  /// crépiter, gouttes et buée immobiles.
  final bool still;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect screen = Offset.zero & size;
    final ui.FragmentShader? shader = this.shader;
    final ui.Image? blank = this.blank;
    final WindowBackdrop? backdrop = this.backdrop;
    if (shader == null || blank == null) {
      canvas.drawRect(screen, Paint()..color = kWindowNight);
      if (backdrop != null) paintImage(canvas: canvas, rect: screen, image: backdrop.image, fit: BoxFit.cover);
      return;
    }

    // Part de l'image que BoxFit.cover montre sur chaque axe.
    final double canvasAspect = size.aspectRatio;
    final double imageAspect = backdrop == null ? canvasAspect : backdrop.image.width / backdrop.image.height;
    final double shownWidth = math.min(1, canvasAspect / imageAspect);
    final double shownHeight = math.min(1, imageAspect / canvasAspect);
    clock
      ..signal.show(shownWidth, shownHeight)
      ..advance(tempo, still: still);

    writeBehindWindowUniforms(
      shader,
      time: still ? 0 : tempo.elapsedSeconds,
      size: size,
      imageSize: backdrop == null ? Size.zero : Size(backdrop.image.width.toDouble(), backdrop.image.height.toDouble()),
      shown: Size(shownWidth, shownHeight),
      analysis: clock.analysis,
      signal: clock.signal,
      rain: rain,
    );
    shader
      ..setImageSampler(0, backdrop?.image ?? blank, filterQuality: FilterQuality.low)
      ..setImageSampler(1, backdrop?.blur ?? blank, filterQuality: FilterQuality.low)
      ..setImageSampler(2, backdrop?.glow ?? blank, filterQuality: FilterQuality.low)
      ..setImageSampler(3, backdrop?.tubes ?? blank, filterQuality: FilterQuality.low);
    canvas.drawRect(screen, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _BehindWindowPainter oldDelegate) =>
      oldDelegate.tempo != tempo ||
      oldDelegate.clock != clock ||
      oldDelegate.shader != shader ||
      oldDelegate.blank != blank ||
      oldDelegate.backdrop != backdrop ||
      oldDelegate.rain != rain ||
      oldDelegate.still != still;
}

/// Remplit les uniforms de behind_window.frag, dans l'ordre où il les déclare.
@visibleForTesting
void writeBehindWindowUniforms(
  ui.FragmentShader shader, {
  required double time,
  required Size size,
  required Size imageSize,
  required Size shown,
  required NeonAnalysis analysis,
  required NeonSignal signal,
  required bool rain,
}) {
  int slot = 0;
  void put(double value) => shader.setFloat(slot++, value);
  final NeonPreset preset = signal.preset;
  final NeonSpark? spark = signal.spark;
  // Faux contact : rayon physique de 50 dp quel que soit l'écran, donc toujours
  // sous la surface à partir de laquelle un scintillement rapide est dangereux.
  const double sparkRadius = 50;

  put(time);
  put(size.width);
  put(size.height);
  put(imageSize.width);
  put(imageSize.height);
  put(analysis.exposure);
  put(rain ? 1 : 0);
  put(preset.bloom * analysis.gain);
  put(preset.restingGlow * analysis.gain);
  put(preset.backlitRain);
  put(preset.hologram);
  for (final NeonHue hue in [analysis.pink, analysis.blue]) {
    put(hue.center);
    put(hue.halfWidth);
  }
  put(spark?.x ?? 0);
  put(spark?.y ?? 0);
  put(size.width / (shown.width * sparkRadius));
  put(size.height / (shown.height * sparkRadius));
  put(spark?.level ?? 1);
  for (int i = 0; i < kNeonMaxZones; i++) {
    final NeonZone? zone = i < signal.zones.length ? signal.zones[i] : null;
    put(zone?.x ?? 0);
    put(zone?.y ?? 0);
    put(zone?.halfWidth ?? 0);
    put(zone?.halfHeight ?? 0);
  }
  for (int i = 0; i < kNeonMaxZones; i++) {
    final bool used = i < signal.zones.length;
    put(used ? signal.levels[i] : 1);
    put(used && signal.zones[i].isBlue ? 1 : 0);
  }
}
