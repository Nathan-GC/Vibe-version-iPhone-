import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/name_dialog.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/storage/storage_manager/storage_manager_service.dart';
import '../../../library/data/library_providers.dart' show storageManagerServiceProvider;
import '../../data/playlist_providers.dart';
import '../../data/playlist_repository.dart';

/// Demande un nouveau nom à l'utilisateur, puis renomme la playlist. Jamais pour
/// une playlist système (voir `isSystemPlaylist`) : à l'appelant de ne pas le proposer.
Future<void> renamePlaylist(BuildContext context, WidgetRef ref, Playlist playlist) async {
  // Lu avant le dialogue : l'appelant peut avoir disparu entre-temps.
  final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
  final String? title = await askName(
    context,
    title: 'Renommer la playlist',
    confirmLabel: 'Enregistrer',
    hint: 'Nom de la playlist',
    initial: playlist.title,
  );
  if (title != null) await repository.renamePlaylist(playlist.id, title);
}

/// Demande confirmation puis supprime la playlist. `true` si elle l'a été.
Future<bool> confirmAndDeletePlaylist(BuildContext context, WidgetRef ref, Playlist playlist) async {
  final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
  final StorageManagerService storage = ref.read(storageManagerServiceProvider);
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Supprimer la playlist ?'),
      content: Text('"${playlist.title}" sera définitivement supprimée. Les morceaux restent dans ta bibliothèque.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Supprimer')),
      ],
    ),
  );
  if (confirmed != true) return false;
  await repository.deletePlaylist(playlist.id);
  unawaited(storage.deletePlaylistFiles(playlist.id));
  return true;
}
