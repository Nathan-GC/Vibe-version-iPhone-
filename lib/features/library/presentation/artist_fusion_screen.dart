import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/identity/track_search.dart';
import '../../../core/shared/text/french_count.dart';
import '../../../core/shared/widgets/choice_segments.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../discovery/data/artist_providers.dart';
import '../../discovery/data/artist_repository.dart';
import '../../discovery/domain/artist_track_count.dart';

/// Fusion d'artistes — déplacée des Réglages vers la zone d'importation de
/// la Bibliothèque (bouton à côté de "Importer des MP3", voir LibraryScreen) :
/// c'est juste après un import que les doublons d'artistes apparaissent.
///
/// Deux modes clairement séparés en haut d'écran :
///  - **Fusion automatique** : [TrackRepository.mergeDuplicateCaseArtists]
///    (variantes de casse du même nom, "DAFT PUNK" / "Daft Punk") ;
///  - **Fusion manuelle** : barre de recherche dynamique (insensible à la
///    casse et aux accents) + sélection multiple par appui simple (l'appui
///    long fait de même, voir la convention de gestes de PlaylistCard) :
///     - >= 2 sélectionnés : "Fusionner" (choix du nom cible parmi la
///       sélection ou nom personnalisé) ;
///     - exactement 1 sélectionné : "Renommer".
///    Les deux passent par [TrackRepository.renameOrMergeArtists].
/// La sélection survit au filtrage : les artistes sélectionnés restent
/// visibles en puces au-dessus de la liste même s'ils ne correspondent plus
/// à la recherche.
class ArtistFusionScreen extends ConsumerStatefulWidget {
  const ArtistFusionScreen({super.key});

  @override
  ConsumerState<ArtistFusionScreen> createState() => _ArtistFusionScreenState();
}

enum ArtistFusionMode { automatic, manual }

class _ArtistFusionScreenState extends ConsumerState<ArtistFusionScreen> {
  final Set<String> _selected = {};
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  ArtistFusionMode _mode = ArtistFusionMode.manual;
  bool _busy = false;

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _toggle(String artistName) {
    setState(() {
      if (!_selected.remove(artistName)) _selected.add(artistName);
    });
  }

  /// Lance [action], boutons grisés pendant ce temps ; une écriture refusée le dit.
  Future<void> _write(Future<String> Function() action) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    String message;
    try {
      message = await action();
    } catch (error, stack) {
      recordError('Bibliothèque', error, stack);
      message = 'Fusion impossible. Réessaie.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _runAutomaticFusion() => _write(() async {
        final TrackRepository tracks = ref.read(trackRepositoryProvider);
        final ArtistRepository artists = ref.read(artistRepositoryProvider);
        final int mergedGroups = await tracks.mergeDuplicateCaseArtists();
        // La sélection oublie les noms que la fusion a fait disparaître.
        final Set<String> names = {for (final a in await artists.fetchAllArtistsWithTrackCount()) a.artistName};
        if (mounted) {
          _selected.retainAll(names);
          ref.invalidate(allArtistsWithTrackCountProvider);
        }
        return mergedGroups == 0 ? 'Aucun artiste en double.' : '${countOf(mergedGroups, 'artiste fusionné')}.';
      });

  Future<void> _rename() async {
    final String current = _selected.single;
    final String? newName = await _promptForName(initial: current, title: 'Renommer "$current"');
    if (newName == null || newName.trim().isEmpty) return;
    await _apply([current], newName.trim());
  }

  Future<void> _merge() async {
    final String? targetName = await _pickMergeTargetName();
    if (targetName == null || targetName.trim().isEmpty) return;
    await _apply(_selected.toList(), targetName.trim());
  }

  Future<void> _apply(List<String> sources, String target) => _write(() async {
        await ref.read(trackRepositoryProvider).renameOrMergeArtists(sources, target);
        if (mounted) {
          ref.invalidate(allArtistsWithTrackCountProvider);
          _selected.clear();
        }
        return '« $target » appliqué à ${countOf(sources.length, 'artiste')}.';
      });

  Future<String?> _promptForName({required String initial, required String title}) {
    return showDialog<String>(
      context: context,
      builder: (context) => _WithController(
        initial: initial,
        builder: (context, controller) => AlertDialog(
          title: Text(title),
          content:
              TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'Nom')),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.of(context).pop(controller.text), child: const Text('Valider')),
          ],
        ),
      ),
    );
  }

  /// Choix du nom cible parmi la sélection, ou saisie d'un nom personnalisé
  /// (ex. fusionner "Artist & A" + "Artist & B" en "Artist") — les deux
  /// options s'excluent mutuellement : taper dans le champ personnalisé
  /// désélectionne la radio, et inversement.
  Future<String?> _pickMergeTargetName() {
    final List<String> choices = _selected.toList()..sort();
    String? selectedChoice = choices.first;

    return showDialog<String>(
      context: context,
      builder: (context) => _WithController(
        builder: (context, customController) => StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Fusionner vers...'),
              content: SingleChildScrollView(
                child: RadioGroup<String>(
                  groupValue: selectedChoice,
                  onChanged: (value) => setDialogState(() {
                    selectedChoice = value;
                    customController.clear();
                  }),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final choice in choices) RadioListTile<String>(title: Text(choice), value: choice),
                      const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider()),
                      TextField(
                        controller: customController,
                        decoration: const InputDecoration(labelText: 'Nom personnalisé'),
                        onChanged: (value) => setDialogState(() {
                          if (value.trim().isNotEmpty) selectedChoice = null;
                        }),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(
                    customController.text.trim().isNotEmpty ? customController.text.trim() : selectedChoice,
                  ),
                  child: const Text('Fusionner'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool manual = _mode == ArtistFusionMode.manual;
    final int selectedCount = _selected.length;

    return Scaffold(
      appBar: AppBar(
        title: Text(manual && selectedCount > 0 ? countOf(selectedCount, 'sélectionné') : 'Fusion d\'artistes'),
        actions: [
          if (manual && selectedCount == 1)
            TextButton(onPressed: _busy ? null : _rename, child: const Text('Renommer')),
          if (manual && selectedCount >= 2)
            TextButton(onPressed: _busy ? null : _merge, child: const Text('Fusionner')),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: ChoiceSegments<ArtistFusionMode>(
                showSelectedIcon: true,
                segments: const [
                  ButtonSegment(
                    value: ArtistFusionMode.automatic,
                    icon: Icon(Icons.auto_fix_high_outlined),
                    label: Text('Fusion automatique'),
                  ),
                  ButtonSegment(
                    value: ArtistFusionMode.manual,
                    icon: Icon(Icons.checklist_outlined),
                    label: Text('Fusion manuelle'),
                  ),
                ],
                selected: _mode,
                onChanged: _busy ? null : (mode) => setState(() => _mode = mode),
              ),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: manual ? _buildManual(context) : _buildAutomatic(context)),
        ],
      ),
    );
  }

  Widget _buildAutomatic(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Regroupe les écritures d\'un même nom d\'artiste (« DAFT PUNK », « daft punk ») sous une seule : '
          '« Daft Punk ».',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const Icon(Icons.auto_fix_high_outlined),
          label: const Text('Lancer la fusion automatique'),
          onPressed: _busy ? null : _runAutomaticFusion,
        ),
        const SizedBox(height: 16),
        Text(
          'Pour réunir des noms différents, utilise la fusion manuelle.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildManual(BuildContext context) {
    final AsyncValue<List<ArtistTrackCount>> artists = ref.watch(allArtistsWithTrackCountProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: ListSearchField(
            controller: _searchController,
            results: _scrollController,
            hintText: 'Rechercher un artiste',
            onChanged: (_) => setState(() {}),
          ),
        ),
        // Une seule ligne, qui défile : cocher ne prend pas de place à la liste.
        if (_selected.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                spacing: 8,
                children: [
                  for (final String name in (_selected.toList()..sort()))
                    InputChip(label: Text(name), onDeleted: () => _toggle(name)),
                ],
              ),
            ),
          ),
        Expanded(
          child: artists.when(
            data: (data) {
              if (data.isEmpty) {
                return const Center(
                  child: StateMessage(
                    icon: Icons.people_outline,
                    message: 'Aucun artiste : importe d\'abord des titres.',
                  ),
                );
              }
              final matches = trackSearchMatcher(_searchController.text);
              final List<ArtistTrackCount> filtered = data.where((a) => matches(a.artistName, const [])).toList();
              if (filtered.isEmpty) {
                return const Center(
                  child: StateMessage(icon: Icons.search_off, message: 'Aucun artiste ne correspond.'),
                );
              }
              return FastScrollbar(
                controller: _scrollController,
                child: ListView.builder(
                  controller: _scrollController,
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final ArtistTrackCount artist = filtered[index];
                    final bool selected = _selected.contains(artist.artistName);
                    return ListTile(
                      selected: selected,
                      leading: Stack(
                        children: [
                          TrackCover(path: artist.coverArtPath),
                          // Voile sombre : la coche se lit sur toute pochette.
                          if (selected)
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Icon(Icons.check, color: Colors.white),
                            ),
                        ],
                      ),
                      title: Text(artist.artistName),
                      subtitle: Text(countOf(artist.trackCount, 'titre')),
                      onTap: _busy ? null : () => _toggle(artist.artistName),
                      onLongPress: _busy ? null : () => _toggle(artist.artistName),
                    );
                  },
                ),
              );
            },
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, __) => Center(
              child: StateMessage.error(
                'Tes artistes n\'ont pas pu être lus.',
                onRetry: () => ref.invalidate(allArtistsWithTrackCountProvider),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Contrôleur de texte d'un dialogue, libéré quand le dialogue a fini de se fermer.
class _WithController extends StatefulWidget {
  const _WithController({required this.builder, this.initial = ''});

  final String initial;
  final Widget Function(BuildContext context, TextEditingController controller) builder;

  @override
  State<_WithController> createState() => _WithControllerState();
}

class _WithControllerState extends State<_WithController> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}
