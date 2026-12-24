import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/name_dialog.dart';
import '../../../core/shared/widgets/playlist_list_sheet.dart';
import '../../../core/storage/database/app_database.dart';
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

class _PlaylistPickerSheet extends ConsumerWidget {
  const _PlaylistPickerSheet({required this.carousel});

  final Carousel carousel;

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
    final CarouselRepository carousels = ref.read(carouselRepositoryProvider);
    final String? title =
        await askName(context, title: 'Nouvelle playlist', confirmLabel: 'Créer', hint: 'Nom de la playlist');
    if (title == null) return;
    final Playlist created = await playlists.createEmpty(title: title, vibeStyle: VibePreset.newOled);
    await carousels.add(carousel.id, created.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String id = carousel.id;
    final Set<String>? checked = ref.watch(carouselPlaylistsProvider(id)).value?.map((playlist) => playlist.id).toSet();
    // « Mes playlists » reprend d'office ce qui n'est rangé nulle part : le
    // décocher n'aurait aucun effet.
    final Set<String>? elsewhere =
        id == kMyPlaylistsCarouselId ? ref.watch(carouselIdsElsewhereProvider(id)).value : null;

    return PlaylistListSheet(
      title: 'Ajouter à « ${carousel.title} »',
      playlists: ref.watch(playlistsProvider).value,
      header: ListTile(
        leading: const SizedBox.square(dimension: 48, child: Icon(Icons.add)),
        title: const Text('Nouvelle playlist'),
        onTap: () => _create(context, ref),
      ),
      itemBuilder: (playlist) {
        final bool isChecked = checked?.contains(playlist.id) ?? false;
        final bool locked =
            id == kMyPlaylistsCarouselId && isChecked && elsewhere != null && !elsewhere.contains(playlist.id);
        return PlaylistRow(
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
  }
}
