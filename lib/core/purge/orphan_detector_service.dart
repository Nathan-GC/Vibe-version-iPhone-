import 'dart:io';

import 'package:drift/drift.dart';

import '../storage/database/app_database.dart';
import '../storage/database/track_repository.dart';
import 'orphan_track.dart';

/// Détecte les fichiers `tracks` rattachés à 0 ligne dans `playlist_tracks`
/// (anti-jointure) et calcule leur taille sur disque.
class OrphanDetectorService {
  OrphanDetectorService(this._db);

  final AppDatabase _db;

  /// Les titres orphelins seuls, sans toucher au disque : de quoi revérifier juste avant d'effacer.
  Future<List<Track>> findOrphanTracks() async {
    // Tout morceau importé est automatiquement lié à la playlist système
    // "Tous les titres importés" (voir TrackRepository._linkToAllImportedPlaylist) :
    // sans l'exclure de la jointure, plus aucun morceau n'a jamais 0 ligne
    // dans playlist_tracks et le détecteur ne trouve plus jamais rien — bug
    // réel signalé après l'introduction de cette playlist système. Exclure
    // cette liaison précise du critère de jointure (pas du WHERE final)
    // pour qu'un morceau seulement rattaché à elle soit toujours considéré
    // orphelin (aucune *vraie* playlist ne le référence).
    // Une playlist d'artiste se remplit toute seule : elle ne dit pas non plus
    // que l'utilisateur tient à un morceau.
    final artistPlaylists = _db.selectOnly(_db.playlists)
      ..addColumns([_db.playlists.id])
      ..where(_db.playlists.artistKey.isNotNull());
    final query = _db.select(_db.tracks).join([
      leftOuterJoin(
        _db.playlistTracks,
        _db.playlistTracks.trackId.equalsExp(_db.tracks.id) &
            _db.playlistTracks.playlistId.equals(kAllImportedPlaylistId).not() &
            _db.playlistTracks.playlistId.isNotInQuery(artistPlaylists),
      ),
    ])
      ..where(_db.playlistTracks.trackId.isNull());

    return (await query.get()).map((row) => row.readTable(_db.tracks)).toList();
  }

  Future<List<OrphanTrack>> findOrphans() async {
    final List<Track> tracks = await findOrphanTracks();
    final List<OrphanTrack> results = [];
    // Par lots : la liste est relue à chaque ouverture, mais des milliers d'appels à la fois saturent le disque.
    for (int i = 0; i < tracks.length; i += _statBatch) {
      results.addAll(await Future.wait(tracks.skip(i).take(_statBatch).map((track) async {
        final FileStat stat = await FileStat.stat(track.filePath);
        final int size = stat.type == FileSystemEntityType.notFound ? 0 : stat.size;
        return OrphanTrack(track: track, fileSizeBytes: size);
      })));
    }
    return results;
  }

  static const int _statBatch = 32;
}
