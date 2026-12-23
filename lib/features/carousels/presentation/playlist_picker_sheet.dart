import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/identity/track_search.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/name_dialog.dart';
import '../../../core/shared/widgets/playlist_card.dart';
import '../../../core/shared/widgets/playlist_cover_image.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/theme/design_system/app_spacing.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../playlists/data/playlist_providers.dart';
import '../../playlists/data/playlist_repository.dart';
import '../data/carousel_providers.dart';
import '../data/carousel_repository.dart';

/// Le « + » d'un carrousel de playlists : chaque ligne se coche ou se décoche,
/// la feuille reste ouverte.
Future<void> showPlaylistPickerSheet(BuildContext context, Carousel carousel) {
  return showModalBottomSheet<void>(
    context: context,
    // Au-dessus de la barre d'onglets ; le retour Android ferme alors la feuille
    // avant de toucher au mode modification.
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _PlaylistPickerSheet(carousel: carousel),
  );
}

class _PlaylistPickerSheet extends ConsumerStatefulWidget {
  const _PlaylistPickerSheet({required this.carousel});

  final Carousel carousel;

  @override
  ConsumerState<_PlaylistPickerSheet> createState() => _PlaylistPickerSheetState();
}

class _PlaylistPickerSheetState extends ConsumerState<_PlaylistPickerSheet> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
    final CarouselRepository carousels = ref.read(carouselRepositoryProvider);
    final String? title =
        await askName(context, title: 'Nouvelle playlist', confirmLabel: 'Créer', hint: 'Nom de la playlist');
    if (title == null) return;
    final Playlist created = await playlists.createEmpty(title: title, vibeStyle: VibePreset.newOled);
    await carousels.add(widget.carousel.id, created.id);
  }

  @override
  Widget build(BuildContext context) {
    final String id = widget.carousel.id;
    final List<Playlist> all = ref.watch(playlistsProvider).value ?? const [];
    final Set<String>? checked = ref.watch(carouselPlaylistsProvider(id)).value?.map((playlist) => playlist.id).toSet();
    // « Mes playlists » reprend d'office ce qui n'est rangé nulle part : le
    // décocher n'aurait aucun effet.
    final Set<String>? elsewhere =
        id == kMyPlaylistsCarouselId ? ref.watch(carouselIdsElsewhereProvider(id)).value : null;
    final bool searchable = all.length >= kSearchFieldMinTracks;
    final List<Playlist> shown = !searchable
        ? all
        : all
            .where((p) => trackMatchesSearch(title: p.title, artists: const [], album: '', query: _search.text))
            .toList();

    final Widget list = ListView.builder(
      controller: _scrollController,
      shrinkWrap: !searchable,
      padding: const EdgeInsets.only(bottom: AppSpacing.m),
      itemCount: 1 + shown.length + (shown.isEmpty && all.isNotEmpty ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            leading: const SizedBox.square(dimension: 48, child: Icon(Icons.add)),
            title: const Text('Nouvelle playlist'),
            onTap: _create,
          );
        }
        if (shown.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(AppSpacing.l),
            child: Text('Aucune playlist trouvée.', textAlign: TextAlign.center),
          );
        }
        final Playlist playlist = shown[index - 1];
        final bool isChecked = checked?.contains(playlist.id) ?? false;
        final bool locked =
            id == kMyPlaylistsCarouselId && isChecked && elsewhere != null && !elsewhere.contains(playlist.id);
        return _PlaylistRow(
          key: ValueKey(playlist.id),
          playlist: playlist,
          checked: isChecked,
          note: locked ? 'Toujours rangée ici' : null,
          onChanged: checked == null || locked
              ? null
              : (value) {
                  final CarouselRepository carousels = ref.read(carouselRepositoryProvider);
                  value ? carousels.add(id, playlist.id) : carousels.remove(id, playlist.id);
                },
        );
      },
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      // Avec la recherche, hauteur fixe : la feuille ne rétrécit pas à chaque lettre.
      child: FractionallySizedBox(
        heightFactor: searchable ? 0.9 : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.m, 0, AppSpacing.m, AppSpacing.s),
              child: Semantics(
                header: true,
                child: Text(
                  'Ajouter à « ${widget.carousel.title} »',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            if (searchable)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.xs, AppSpacing.m, AppSpacing.s),
                child: ListSearchField(
                  controller: _search,
                  results: _scrollController,
                  hintText: 'Rechercher une playlist',
                  onChanged: (_) => setState(() {}),
                ),
              ),
            Flexible(child: FastScrollbar(controller: _scrollController, child: list)),
          ],
        ),
      ),
    );
  }
}

class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    super.key,
    required this.playlist,
    required this.checked,
    required this.note,
    required this.onChanged,
  });

  final Playlist playlist;
  final bool checked;
  final String? note;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(playlistEditorEntriesProvider(playlist.id)).value;
    final ValueChanged<bool>? onChanged = this.onChanged;
    return CheckboxListTile(
      value: checked,
      onChanged: onChanged == null ? null : (value) => onChanged(value ?? false),
      contentPadding: const EdgeInsets.only(left: AppSpacing.m, right: FastScrollbar.gutter),
      secondary: ExcludeSemantics(
        child: SizedBox.square(
          dimension: 48,
          child: PlaylistCoverImage(playlist: playlist, borderRadius: const BorderRadius.all(Radius.circular(4))),
        ),
      ),
      title: Text(playlist.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [if (entries != null) playlistCountLabel(entries), if (note != null) note!].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
