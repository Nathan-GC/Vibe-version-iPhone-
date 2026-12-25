import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/media/pick_photo.dart';
import '../../../../core/shared/widgets/state_message.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/storage/storage_manager/storage_manager_service.dart';
import '../../../../core/theme/vibe_engine/playlist_vibe_resolver.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../../../core/theme/vibe_engine/vibe_haptic_service.dart';
import '../../../library/data/library_providers.dart';
import '../../../player/widgets/fluid_background.dart';
import '../../data/playlist_providers.dart';
import '../../data/playlist_repository.dart';
import 'custom_vibe_editor.dart';
import 'vibe_tile.dart';

/// Vibe Engine (Étape 5) : choix du preset visuel (Layer B) d'une playlist —
/// fond du Lecteur et couleur de ses contrôles. Une tuile par vibe, puis les
/// réglages de la seule vibe choisie.
class VibeCustomizerScreen extends ConsumerWidget {
  const VibeCustomizerScreen({super.key, required this.playlistId, this.pickWindowImage});

  final String playlistId;

  /// Remplaçable en test : renvoie le chemin de l'image choisie, null si on y
  /// renonce. Par défaut, la galerie puis la page « Recadrer ».
  final Future<String?> Function()? pickWindowImage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<Playlist?> playlist = ref.watch(playlistByIdProvider(playlistId));

    return Scaffold(
      appBar: AppBar(title: const Text('Vibe')),
      body: playlist.when(
        data: (data) {
          if (data == null) return const SizedBox.shrink();
          return _VibePage(playlist: data, pickWindowImage: pickWindowImage);
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(
          child: StateMessage.error(
            'Cette playlist n\'a pas pu être lue.',
            onRetry: () => ref.invalidate(playlistByIdProvider(playlistId)),
          ),
        ),
      ),
    );
  }
}

class _VibePage extends ConsumerStatefulWidget {
  const _VibePage({required this.playlist, required this.pickWindowImage});

  final Playlist playlist;
  final Future<String?> Function()? pickWindowImage;

  @override
  ConsumerState<_VibePage> createState() => _VibePageState();
}

class _VibePageState extends ConsumerState<_VibePage> with SingleTickerProviderStateMixin {
  // La seule horloge de la page : la tuile choisie, ou l'aperçu de l'éditeur.
  late final TempoSyncController _tempo = TempoSyncController(vsync: this);

  /// « Personnalisé » touché sans vibe enregistrée : rien n'est écrit avant
  /// « Appliquer ».
  bool _draftCustom = false;

  // Vibe dont les réglages sont à faire voir dès qu'ils sont là.
  VibePreset? _reveal;
  final GlobalKey _settingsHeader = GlobalKey();

  @override
  void dispose() {
    _tempo.dispose();
    super.dispose();
  }

  void _choose(VibePreset preset) {
    VibeHapticService.triggerForPreset(preset, VibeInteraction.vibeSelect);
    final bool draft = preset == VibePreset.custom && !hasCustomVibe(widget.playlist);
    setState(() {
      _draftCustom = draft;
      _reveal = preset == VibePreset.neon || preset == VibePreset.custom ? preset : null;
    });
    if (!draft) ref.read(playlistRepositoryProvider).updateVibeStyle(widget.playlist.id, preset);
  }

  void _showSettings() {
    _reveal = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? header = _settingsHeader.currentContext;
      if (header == null) return;
      Scrollable.ensureVisible(
        header,
        duration: const Duration(milliseconds: 250),
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final Playlist playlist = widget.playlist;
    final VibePreset chosen = _draftCustom ? VibePreset.custom : playlist.vibeStyle;
    final bool still = MediaQuery.disableAnimationsOf(context);
    // Sous l'éditeur, c'est lui qui règle l'horloge, d'après son brouillon.
    if (chosen != VibePreset.custom) {
      if (still || isStillBackground(playlist.resolvedVibe)) {
        _tempo.stop();
      } else {
        _tempo.start();
      }
    }
    if (_reveal == chosen) _showSettings();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.m) + EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              // La marge de la page compte dans les 600 dp de l'écran.
              crossAxisCount: constraints.maxWidth + 2 * AppSpacing.m >= 600 ? 3 : 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 4 / 3,
              children: [
                for (final VibePreset preset in [
                  ...VibePreset.values.where((p) => p != VibePreset.custom),
                  VibePreset.custom,
                ])
                  VibeTile(
                    key: ValueKey('vibe-tile-${preset.name}'),
                    label: preset.label,
                    vibe: preset == VibePreset.custom
                        ? customStartVibe(playlist)
                        : playlist.copyWith(vibeStyle: preset).resolvedVibe,
                    selected: preset == chosen,
                    // « Personnalisé » choisi : c'est l'aperçu de l'éditeur qui bouge.
                    live: preset == chosen && preset != VibePreset.custom && !still ? _tempo : null,
                    onTap: () => _choose(preset),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.l),
          Column(
            key: _settingsHeader,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(chosen.label, style: Theme.of(context).textTheme.titleMedium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Afficher la pochette'),
                value: playlist.showCoverImage,
                onChanged: (value) => ref.read(playlistRepositoryProvider).updateShowCoverImage(playlist.id, value),
              ),
            ],
          ),
          if (chosen == VibePreset.neon) ...[
            _WindowImageControls(
              playlistId: playlist.id,
              imagePath: playlist.windowBackgroundImagePath,
              pickImage: widget.pickWindowImage,
            ),
            _WindowEffectControls(
              playlistId: playlist.id,
              animation: playlist.windowAnimation,
              rain: playlist.windowRain,
            ),
          ],
          if (chosen == VibePreset.custom) CustomVibeEditor(playlist: playlist, tempo: _tempo),
        ],
      ),
    );
  }
}

/// Boutons "Choisir / Changer l'image", "Recadrer" et "Retirer" de "Behind the
/// window".
/// Écrit uniquement `windowBackgroundImagePath` : l'image de la Vibe
/// personnalisée n'est jamais touchée.
class _WindowImageControls extends ConsumerWidget {
  const _WindowImageControls({required this.playlistId, required this.imagePath, required this.pickImage});

  final String playlistId;
  final String imagePath;
  final Future<String?> Function()? pickImage;

  /// Image choisie, ou [current] à recadrer : même enregistrement.
  Future<void> _choose(BuildContext context, WidgetRef ref, {String? current}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final StorageManagerService storage = ref.read(storageManagerServiceProvider);
    try {
      final String? picked = current == null && pickImage != null
          ? await pickImage!()
          : await pickPhoto(navigator, PhotoUse.background, current: current);
      // Sélecteur ou page quittés : rien ne change.
      if (picked == null) return;
      await storage.importWindowBackgroundImage(
        File(picked),
        playlistId,
        save: (path) => repository.updateWindowBackgroundImagePath(playlistId, path),
      );
    } on Object catch (error, stack) {
      // Copie impossible (disque plein, fichier disparu…) : la base garde
      // l'ancienne image.
      recordError('Vibe', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text("Impossible d'importer l'image")));
    }
  }

  Future<void> _remove(WidgetRef ref) async {
    await ref.read(playlistRepositoryProvider).updateWindowBackgroundImagePath(playlistId, '');
    // La base ne référence plus le fichier : on libère l'espace.
    await deleteOwnedIn('window_backgrounds', imagePath);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      child: Wrap(
        spacing: AppSpacing.s,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: () => _choose(context, ref),
            icon: const Icon(Icons.image_outlined),
            label: Text(imagePath.isEmpty ? "Choisir l'image" : "Changer l'image"),
          ),
          if (imagePath.isNotEmpty) ...[
            TextButton(onPressed: () => _choose(context, ref, current: imagePath), child: const Text('Recadrer')),
            TextButton(onPressed: () => _remove(ref), child: const Text('Retirer')),
          ],
        ],
      ),
    );
  }
}

/// Choix de l'animation des néons et de la pluie de "Behind the window".
/// Enregistrés aussitôt, avec ou sans image.
class _WindowEffectControls extends ConsumerWidget {
  const _WindowEffectControls({required this.playlistId, required this.animation, required this.rain});

  final String playlistId;
  final WindowAnimation animation;
  final bool rain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Animation des néons', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: AppSpacing.s),
        Wrap(
          spacing: AppSpacing.s,
          runSpacing: AppSpacing.s,
          children: [
            for (final WindowAnimation choice in WindowAnimation.values)
              ChoiceChip(
                label: Text(choice.label),
                selected: choice == animation,
                onSelected: (selected) {
                  // Retoucher le choix en cours ne le désélectionne pas.
                  if (!selected) return;
                  VibeHapticService.triggerForPreset(VibePreset.neon, VibeInteraction.vibeSelect);
                  ref.read(playlistRepositoryProvider).updateWindowAnimation(playlistId, choice);
                },
              ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Pluie sur la vitre'),
          value: rain,
          onChanged: (value) => ref.read(playlistRepositoryProvider).updateWindowRain(playlistId, value),
        ),
      ],
    );
  }
}
