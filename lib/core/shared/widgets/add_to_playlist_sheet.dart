import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../diagnostics/error_journal.dart';
import '../../storage/database/app_database.dart';
import '../../storage/database/track_repository.dart';
import '../../../features/playlists/data/playlist_providers.dart';
import '../../../features/playlists/data/playlist_repository.dart';
import '../../../features/playlists/data/playlist_track_repository.dart';
import 'playlist_list_sheet.dart';
import 'state_message.dart';

/// Tronque un titre à [maxLength] caractères, suivi de « … » s'il est plus long.
/// Compté en caractères visibles (`characters`) : couper au milieu d'un emoji
/// laissait un « � » dans le snackbar.
String truncateTitle(String title) {
  const int maxLength = 30;
  final Characters chars = title.characters;
  return chars.length <= maxLength ? title : '${chars.take(maxLength)}…';
}

/// Modale de sélection rapide, réutilisée partout où un morceau peut être
/// ajouté à une playlist sans naviguer vers un écran secondaire (Player,
/// Recherche, Bibliothèque, éditeur de playlist).
class AddToPlaylistSheet extends ConsumerWidget {
  const AddToPlaylistSheet({super.key, required this.trackId});

  final String trackId;

  static Future<void> show(BuildContext context, String trackId) {
    return showModalBottomSheet<void>(
      context: context,
      // Par-dessus la barre d'onglets : le Lecteur passe derrière elle.
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => AddToPlaylistSheet(trackId: trackId),
    );
  }

  Future<void> _add(BuildContext context, WidgetRef ref, Playlist playlist) async {
    // Un second appui pendant la fermeture fermerait la page du dessous.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    // Tout est capturé avant de fermer : le snackbar s'affiche sur
    // l'écran en dessous.
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Color errorColor = Theme.of(context).colorScheme.error;
    final PlaylistTrackRepository playlistTracks = ref.read(playlistTrackRepositoryProvider);
    final PlaylistRepository playlistRepository = ref.read(playlistRepositoryProvider);
    final TrackRepository tracks = ref.read(trackRepositoryProvider);

    // Fermée avant d'écrire : balayée pendant l'écriture, puis fermée
    // par le code, elle emportait la page du dessous.
    Navigator.of(context).pop();
    final AddTrackResult result;
    final String title;
    try {
      result = await playlistTracks.addTrack(playlist.id, trackId);
      title = (await tracks.findById(trackId))?.title ?? '';
    } on Object catch (error, stack) {
      recordError('Playlist', error, stack);
      messenger.showSnackBar(
        SnackBar(content: const Text('Ajout impossible, réessaie.'), backgroundColor: errorColor),
      );
      return;
    }

    SnackBar undoable(String message, VoidCallback undo) => SnackBar(
          content: Text(message),
          action: SnackBarAction(label: 'Annuler', onPressed: undo),
          // Un SnackBar à action est `persist` par défaut : sans
          // ceci il ne se ferme jamais et l'alerte suivante
          // (doublon) resterait invisible en file derrière.
          persist: false,
          duration: const Duration(seconds: 4),
        );

    final SnackBar snackBar = switch (result) {
      AddTrackResult.added => undoable(
          '"${truncateTitle(title)}" a été ajouté à la playlist "${playlist.title}"',
          () => playlistTracks.removeTrack(playlist.id, trackId),
        ),
      // Il était dans la playlist : annuler le remasque, le
      // retirer lui ferait perdre sa place.
      AddTrackResult.shownAgain => undoable(
          '"${truncateTitle(title)}" est réaffiché dans la playlist "${playlist.title}"',
          () => playlistRepository.setHidden(playlist.id, trackId, hidden: true),
        ),
      AddTrackResult.alreadyPresent => SnackBar(
          content: const Text('Ce titre est déjà présent dans la playlist'),
          backgroundColor: errorColor,
        ),
      AddTrackResult.notInLibrary => SnackBar(
          content: const Text("Ce titre n'est plus dans la bibliothèque."),
          backgroundColor: errorColor,
        ),
    };
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(snackBar);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<Playlist>> playlists = ref.watch(playlistsProvider);
    final List<Playlist>? data = playlists.value;
    if (data == null && playlists.hasError) {
      return SafeArea(
        child: StateMessage.error(
          'Tes playlists n\'ont pas pu être lues.',
          onRetry: () => ref.invalidate(playlistsProvider),
        ),
      );
    }
    if (data != null && data.isEmpty) {
      return const SafeArea(
        child: StateMessage(
          icon: Icons.queue_music,
          title: 'Aucune playlist',
          message: 'Crée-en une dans l\'onglet Espace.',
        ),
      );
    }
    return PlaylistListSheet(
      title: 'Ajouter à...',
      playlists: data,
      itemBuilder: (playlist) => PlaylistRow(
        key: ValueKey(playlist.id),
        playlist: playlist,
        onTap: () => _add(context, ref, playlist),
      ),
    );
  }
}
