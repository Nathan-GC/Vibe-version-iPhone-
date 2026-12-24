import 'package:drift/drift.dart';

import '../../identity/track_match_key.dart';
import 'app_database.dart';

/// Dégrisage automatique des titres de playlists importées (voir
/// [PlaylistMissingTracks]) : dès qu'un morceau entre en bibliothèque, tout
/// titre grisé qui lui correspond redevient une vraie entrée de playlist, à
/// la même position — sans réimporter la playlist.
///
/// Correspondance retenue (volontairement stricte, aucun choix à faire à la
/// place de l'utilisateur) : même `sanitizedKey` (titre + album + artiste),
/// ou même titre normalisé ET l'un des artistes du morceau égal à l'artiste
/// du titre grisé (voir `buildTrackMatchKey`). Un titre identique chez un
/// autre artiste reste grisé : c'est au matching manuel de trancher.
///
/// Cette clé ignore les parenthèses : une playlist qui attend « Titre » et
/// « Titre (Remix) » a deux lignes de même clé. Un fichier n'en remplit qu'UNE,
/// celle dont le titre est écrit pareil si elle existe ; les autres restent
/// grisées, sauf un vrai doublon (même titre écrit deux fois).
class MissingPlaylistTrackReconciler {
  MissingPlaylistTrackReconciler(this._db);

  final AppDatabase _db;

  /// Retourne le nombre de titres dégrisés. À appeler dans la même
  /// transaction que l'insertion du morceau.
  Future<int> reconcileTrack({required String trackId, required String title, required List<String> artists}) async {
    final Set<String> matchKeys = {
      for (final String artist in artists) buildTrackMatchKey(title: title, artist: artist),
    };
    final List<PlaylistMissingTrack> matches = await (_db.select(_db.playlistMissingTracks)
          ..where((m) => m.sanitizedKey.equals(trackId) | m.matchKey.isIn(matchKeys))
          ..orderBy([(m) => OrderingTerm.asc(m.id)]))
        .get();

    final Map<String, List<PlaylistMissingTrack>> byPlaylist = {};
    for (final PlaylistMissingTrack missing in matches) {
      (byPlaylist[missing.playlistId] ??= []).add(missing);
    }

    int restored = 0;
    for (final MapEntry<String, List<PlaylistMissingTrack>> entry in byPlaylist.entries) {
      bool sameSpelling(PlaylistMissingTrack m) =>
          m.sanitizedKey == trackId || foldDiacritics(m.title.trim()) == foldDiacritics(title.trim());
      // Ligne remplie par ce morceau ; déjà présent (réimport, doublon du
      // fichier d'origine), il n'en remplit aucune : la clé primaire (playlist,
      // morceau) interdit une 2e ligne.
      final bool alreadyInPlaylist = await (_db.select(_db.playlistTracks)
            ..where((t) => t.playlistId.equals(entry.key) & t.trackId.equals(trackId)))
          .getSingleOrNull()
          .then((row) => row != null);
      final PlaylistMissingTrack? filled =
          alreadyInPlaylist ? null : entry.value.where(sameSpelling).firstOrNull ?? entry.value.first;
      if (filled != null) {
        await _db.into(_db.playlistTracks).insert(
              PlaylistTracksCompanion.insert(
                playlistId: entry.key,
                trackId: trackId,
                position: filled.position,
                isPendingPlacement: const Value(false),
              ),
            );
        restored++;
      }
      final List<int> done = [
        for (final PlaylistMissingTrack m in entry.value)
          if (m.id == filled?.id || sameSpelling(m)) m.id,
      ];
      await (_db.delete(_db.playlistMissingTracks)..where((m) => m.id.isIn(done))).go();
    }
    return restored;
  }
}
