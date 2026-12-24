import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/platform/gallery_image_picker.dart';
import '../../../../core/shared/widgets/color_choice.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/storage/storage_manager/storage_manager_service.dart';
import '../../../../core/theme/vibe_engine/playlist_vibe_resolver.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../../../core/theme/design_system/vibe_design_system.dart';
import '../../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../../../core/theme/vibe_engine/vibe_haptic_service.dart';
import '../../../../core/theme/vibe_engine/vibe_readability.dart';
import '../../../library/data/library_providers.dart';
import '../../../player/widgets/fluid_background.dart';
import '../../../player/widgets/vibe_background_image.dart';
import '../../data/custom_color_history.dart';
import '../../data/playlist_providers.dart';
import '../../data/playlist_repository.dart';

/// Vibe personnalisée d'où part l'éditeur : celle enregistrée s'il y en a une,
/// sinon les couleurs de départ. Elle reste en base quand une autre vibe est
/// active : repartir d'elle, sinon « Appliquer » l'écrasait.
VibeVisual customStartVibe(Playlist playlist) {
  if (hasCustomVibe(playlist)) return playlist.copyWith(vibeStyle: VibePreset.custom).resolvedVibe;
  return VibeVisual(
    gradientColors: [kVibeSwatches[0], kVibeSwatches[4]],
    accentColor: playlist.resolvedVibe.accentColor,
    preset: VibePreset.custom,
    showCoverImage: playlist.showCoverImage,
  );
}

bool hasCustomVibe(Playlist playlist) => playlist.vibeStyle == VibePreset.custom || playlist.bgColors.isNotEmpty;

/// Supprime (au mieux) un fichier importé, uniquement s'il vit dans le dossier
/// [folder] de l'app — jamais un fichier externe.
Future<void> deleteOwnedIn(String folder, String path) async {
  if (path.isEmpty || !path.split(RegExp(r'[\\/]')).contains(folder)) return;
  try {
    final File file = File(path);
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Fichier verrouillé ou déjà supprimé : sans conséquence.
  }
}

/// Réglages de la Vibe personnalisée : aperçu vivant, jusqu'à 2 couleurs de
/// dégradé, accent, effet, image ou vidéo de fond. « Appliquer » bascule la
/// playlist sur `VibePreset.custom`.
class CustomVibeEditor extends ConsumerStatefulWidget {
  const CustomVibeEditor({super.key, required this.playlist, required this.tempo});

  final Playlist playlist;

  /// Horloge de la page, qui fait bouger l'aperçu.
  final TempoSyncController tempo;

  @override
  ConsumerState<CustomVibeEditor> createState() => _CustomVibeEditorState();
}

class _CustomVibeEditorState extends ConsumerState<CustomVibeEditor> {
  late List<Color> _selectedColors;
  late Color _selectedAccentColor;
  late VibeCustomEffect _selectedEffect;
  String? _pendingImagePath;
  bool _clearImage = false;
  String? _pendingVideoPath;
  bool _clearVideo = false;
  bool _isSaving = false;

  final TextEditingController _gradientHexController = TextEditingController();
  final TextEditingController _accentHexController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final VibeVisual current = customStartVibe(widget.playlist);
    // "Aucune couleur" : liste vide dans l'éditeur (stockée sous forme de
    // sentinelle transparente, voir `kNoVibeColor`). Une couleur seule revient
    // doublée de la résolution : une fois, sinon deux pastilles identiques.
    _selectedColors = current.hasNoBackgroundColor ? <Color>[] : current.gradientColors.toSet().toList();
    _selectedAccentColor = current.accentColor;
    _selectedEffect = current.effect;
  }

  @override
  void dispose() {
    _gradientHexController.dispose();
    _accentHexController.dispose();
    super.dispose();
  }

  // Section 4.2 : saisie d'un code hexadécimal ("#RRGGBB" ou "#AARRGGBB",
  // "#" optionnel) — sans alpha, opaque par défaut (AA = FF), cohérent avec
  // les nuances du sélecteur ci-dessus qui sont elles aussi toutes opaques.
  static Color? _parseHex(String input) {
    String hex = input.trim().replaceFirst('#', '');
    if (hex.length == 6) hex = 'FF$hex';
    if (hex.length != 8) return null;
    final int? value = int.tryParse(hex, radix: 16);
    return value == null ? null : Color(value);
  }

  void _applyGradientHex() {
    final Color? color = _parseHex(_gradientHexController.text);
    if (color == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code hexadécimal invalide')));
      return;
    }
    ref.read(customColorHistoryProvider.notifier).add(color);
    _toggleColor(color);
    _gradientHexController.clear();
  }

  void _applyAccentHex() {
    final Color? color = _parseHex(_accentHexController.text);
    if (color == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code hexadécimal invalide')));
      return;
    }
    ref.read(customColorHistoryProvider.notifier).add(color);
    setState(() => _selectedAccentColor = color);
    _accentHexController.clear();
  }

  /// Option exclusive "Aucune couleur" : vide le dégradé (fond transparent) ;
  /// choisir ensuite une couleur la désélectionne (voir [_toggleColor]).
  void _selectNoColor() => setState(() => _selectedColors = []);

  /// Réordonne les couleurs sélectionnées : l'ordre = l'ordre du dégradé.
  void _reorderColors(int oldIndex, int newIndex) {
    setState(() {
      // Nouvelle liste (jamais de mutation en place) : l'aperçu passe cette
      // instance au LinearGradient, et une liste partagée entre l'ancienne et la
      // nouvelle BoxDecoration les fait juger égales -> pas de repaint.
      final List<Color> reordered = [..._selectedColors];
      reordered.insert(newIndex, reordered.removeAt(oldIndex));
      _selectedColors = reordered;
    });
  }

  void _toggleColor(Color color) {
    setState(() {
      if (_selectedColors.contains(color)) {
        if (_selectedColors.length > 1) _selectedColors = [..._selectedColors]..remove(color);
      } else if (_selectedColors.length < 2) {
        _selectedColors = [..._selectedColors, color];
      } else {
        _selectedColors = [_selectedColors.last, color];
      }
    });
  }

  Future<void> _pickImage() async {
    final XFile? picked = await pickGalleryImage();
    if (picked == null) return;
    setState(() {
      _pendingImagePath = picked.path;
      _clearImage = false;
    });
  }

  /// Section 4.3 : vidéo verticale courte jouée en boucle à la place des
  /// shaders — voir MasterPlayerScreen/VibeVideoBackground.
  Future<void> _pickVideo() async {
    final XFile? picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    setState(() {
      _pendingVideoPath = picked.path;
      _clearVideo = false;
    });
  }

  Future<void> _save() async {
    VibeHapticService.triggerForPreset(VibePreset.custom, VibeInteraction.vibeSelect);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final StorageManagerService storage = ref.read(storageManagerServiceProvider);
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    // Relu après l'écriture, `widget.playlist` porte déjà les nouveaux chemins.
    final Playlist before = widget.playlist;
    final String id = widget.playlist.id;

    Future<void> write(String videoPath, String imagePath) => repository.updateCustomVibe(
          id,
          colors: _selectedColors.isEmpty ? const [kNoVibeColor] : _selectedColors,
          accentColor: _selectedAccentColor,
          backgroundImagePath: imagePath,
          effect: _selectedEffect,
          backgroundVideoPath: videoPath,
        );
    Future<void> withImage(String videoPath) => _pendingImagePath == null
        ? write(videoPath, _clearImage ? '' : before.customBackgroundImagePath)
        : storage.importVibeBackgroundImage(File(_pendingImagePath!), id, save: (path) => write(videoPath, path));

    setState(() => _isSaving = true);
    try {
      if (_pendingVideoPath == null) {
        await withImage(_clearVideo ? '' : before.customBackgroundVideoPath);
      } else {
        await storage.importVibeBackgroundVideo(File(_pendingVideoPath!), id, save: withImage);
      }
      // Fond retiré : la base ne le référence plus, on libère le fichier.
      if (_clearVideo) await deleteOwnedIn('vibe_backgrounds', before.customBackgroundVideoPath);
      if (_clearImage) await deleteOwnedIn('vibe_backgrounds', before.customBackgroundImagePath);
      // Déjà fait : « Appliquer » de nouveau recopiait la même vidéo.
      _pendingVideoPath = _pendingImagePath = null;
      _clearVideo = _clearImage = false;
      messenger.showSnackBar(const SnackBar(content: Text('Vibe personnalisée appliquée')));
    } on Object catch (error, stack) {
      recordError('Vibe', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text('Enregistrement impossible : la Vibe n\'a pas changé.')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool hasExistingImage =
        !_clearImage && _pendingImagePath == null && widget.playlist.customBackgroundImagePath.isNotEmpty;
    final bool hasExistingVideo =
        !_clearVideo && _pendingVideoPath == null && widget.playlist.customBackgroundVideoPath.isNotEmpty;
    final List<Color> swatches = {...kVibeSwatches, ...ref.watch(customColorHistoryProvider)}.toList();
    // Le brouillon, tel que le Lecteur le montrerait. Sans la vidéo : pas d'aperçu.
    final VibeVisual draft = VibeVisual(
      gradientColors: switch (_selectedColors.length) {
        0 => const [kNoVibeColor, kNoVibeColor],
        1 => [_selectedColors.single, _selectedColors.single],
        _ => _selectedColors,
      },
      accentColor: _selectedAccentColor,
      backgroundImagePath: _pendingImagePath ?? (hasExistingImage ? widget.playlist.customBackgroundImagePath : null),
      preset: VibePreset.custom,
      effect: _selectedEffect,
      showCoverImage: widget.playlist.showCoverImage,
    );
    // Comme le Lecteur : pas d'horloge pour un fond où rien ne bouge.
    if (isStillBackground(draft) || MediaQuery.disableAnimationsOf(context)) {
      widget.tempo.stop();
    } else {
      widget.tempo.start();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: SizedBox(
            height: 140,
            width: double.infinity,
            child: FluidBackground(
              key: const Key('vibe-preview'),
              tempoController: widget.tempo,
              vibe: draft,
              coverArtPath: null,
              child: VibeBackgroundImage(
                backgroundImagePath: draft.backgroundImagePath,
                // Bouton factice : pour juger la couleur d'accentuation.
                child: ExcludeSemantics(
                  child: Center(
                    child: Icon(
                      Icons.play_circle_filled,
                      size: 40,
                      color: playerColors(draft, Theme.of(context).colorScheme.surface).text,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text('Couleurs du dégradé (2 max)', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Semantics(
          button: true,
          selected: _selectedColors.isEmpty,
          label: 'Aucune couleur : fond transparent',
          excludeSemantics: true,
          onTap: _selectNoColor,
          child: ChoiceChip(
            avatar: const Icon(Icons.format_color_reset_outlined, size: 18),
            label: const Text('Aucune couleur'),
            selected: _selectedColors.isEmpty,
            onSelected: (_) => _selectNoColor(),
          ),
        ),
        const SizedBox(height: 8),
        if (_selectedColors.length == 2) ...[
          Text('Ordre du dégradé (appui long, puis glisser)', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 4),
          SizedBox(
            height: 48,
            width: 2 * (48.0 + 8),
            child: ReorderableListView(
              scrollDirection: Axis.horizontal,
              buildDefaultDragHandles: false,
              onReorderItem: _reorderColors,
              children: [
                for (int i = 0; i < _selectedColors.length; i++)
                  ReorderableDelayedDragStartListener(
                    // Clé stable par couleur (jamais deux fois la même, voir
                    // [_toggleColor]) : l'index changerait à chaque déplacement.
                    key: ValueKey(_selectedColors[i].toARGB32()),
                    index: i,
                    child: Semantics(
                      label: 'Couleur ${i + 1} sur 2 du dégradé, appui long puis glisser pour réordonner',
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: SizedBox.square(
                          dimension: 48,
                          child: Center(
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: _selectedColors[i],
                                shape: BoxShape.circle,
                                border: Border.all(color: Theme.of(context).colorScheme.onSurface, width: 2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: AppSpacing.xs,
          children: [
            for (final Color color in swatches)
              ColorChoice(color: color, selected: _selectedColors.contains(color), onTap: () => _toggleColor(color)),
          ],
        ),
        const SizedBox(height: 8),
        _HexColorInput(controller: _gradientHexController, onSubmit: _applyGradientHex),
        const SizedBox(height: 16),
        Text('Couleur d\'accentuation (boutons, contrôles)', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: AppSpacing.xs,
          children: [
            for (final Color color in swatches)
              ColorChoice(
                color: color,
                selected: color == _selectedAccentColor,
                onTap: () => setState(() => _selectedAccentColor = color),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _HexColorInput(controller: _accentHexController, onSubmit: _applyAccentHex),
        const SizedBox(height: 16),
        Text('Effet de fond', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 8),
        SegmentedButton<VibeCustomEffect>(
          segments: const [
            ButtonSegment(value: VibeCustomEffect.fluid, label: Text('Fluide')),
            ButtonSegment(value: VibeCustomEffect.animatedGradient, label: Text('Dégradé animé')),
            ButtonSegment(value: VibeCustomEffect.radiation, label: Text('Radiation')),
          ],
          selected: {_selectedEffect},
          showSelectedIcon: false,
          onSelectionChanged: (selection) => setState(() => _selectedEffect = selection.first),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            // Flexible : le libellé passe à la ligne en grande taille de texte.
            Flexible(
              child: OutlinedButton.icon(
                onPressed: _pickImage,
                icon: const Icon(Icons.image_outlined),
                label: const Text('Image de fond'),
              ),
            ),
            if (hasExistingImage || _pendingImagePath != null) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Retirer l\'image',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _pendingImagePath = null;
                  _clearImage = true;
                }),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            // Flexible : le libellé passe à la ligne en grande taille de texte.
            Flexible(
              child: OutlinedButton.icon(
                onPressed: _pickVideo,
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Ajouter une vidéo'),
              ),
            ),
            if (hasExistingVideo || _pendingVideoPath != null) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: 'Retirer la vidéo',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() {
                  _pendingVideoPath = null;
                  _clearVideo = true;
                }),
              ),
            ],
          ],
        ),
        if (hasExistingVideo || _pendingVideoPath != null) ...[
          const SizedBox(height: 4),
          Text(
            'Une vidéo de fond remplace l\'effet/l\'image ci-dessus dans le Lecteur tant qu\'elle reste définie.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _isSaving ? null : _save,
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Appliquer la Vibe personnalisée'),
          ),
        ),
      ],
    );
  }
}

/// Champ de saisie hexadécimale (Section 4.2) partagé par le dégradé et
/// l'accent — "#" optionnel, complète automatiquement sans canal alpha
/// explicite ("#RRGGBB") en couleur opaque (voir `_parseHex`).
class _HexColorInput extends StatelessWidget {
  const _HexColorInput({required this.controller, required this.onSubmit});

  final TextEditingController controller;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'Code hexadécimal',
              hintText: '#FF5733',
              isDense: true,
              prefixIcon: Icon(Icons.tag, size: 18),
            ),
            onSubmitted: (_) => onSubmit(),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(onPressed: onSubmit, child: const Text('Ajouter')),
      ],
    );
  }
}
