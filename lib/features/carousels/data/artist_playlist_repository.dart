import 'package:drift/drift.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart' show isCreditedArtist, songTitleKey;
import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/networking/metadata_api_client/track_match_confidence.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/release_date.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../discovery/data/artist_metadata_api.dart';
import '../../discovery/data/drift_artist_repository.dart';
import '../../settings/data/auto_enrich_preference.dart';

/// Playlists d'artiste (D17 à D19) : de vraies lignes `playlists`, reconnues à
/// leur `artistKey`, dont le contenu et l'ordre suivent la bibliothèque.
class ArtistPlaylistRepository {
  ArtistPlaylistRepository(this._db, this._api) : _artists = DriftArtistRepository(_db);

  final AppDatabase _db;
  final ArtistMetadataApi _api;
  final DriftArtistRepository _artists;

  static int _created = 0;

  /// Retrouve ou crée la playlist de [artistName], puis la met à jour.
  Future<Playlist> ensure(String artistName) async {
    final String key = ArtistNameNormalizer.normalizeForGrouping(artistName);
    final Playlist playlist = await _db.transaction(() async {
      final Playlist? existing =
          await (_db.select(_db.playlists)..where((p) => p.artistKey.equals(key))).getSingleOrNull();
      if (existing != null) return existing;
      return _db.into(_db.playlists).insertReturning(PlaylistsCompanion.insert(
            // Jamais tiré du nom (P1) ; compteur : deux créations peuvent tomber
            // dans la même milliseconde.
            id: 'artist-${DateTime.now().millisecondsSinceEpoch}-${_created++}',
            title: await _canonicalName(artistName),
            vibeStyle: const Value(VibePreset.newOled),
            artistKey: Value(key),
          ));
    });
    await sync(playlist.id);
    return playlist;
  }

  /// Met le contenu à jour (P2), sans réseau. N'écrit que ce qui change : sinon
  /// chaque ouverture relancerait tous les flux. `hidden` n'est jamais réécrit.
  /// Sans effet sur une playlist ordinaire.
  Future<void> sync(String playlistId) {
    return _db.transaction(() async {
      final Playlist? playlist = await _find(playlistId);
      final String? key = playlist?.artistKey;
      if (playlist == null || key == null) return;

      final List<Track> chronological = sortChronologically(await _artists.fetchTracksOfArtist(key));
      final List<PlaylistTrack> rows = await (_db.select(_db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final Set<String> wanted = {for (final Track t in chronological) t.id};

      final List<String> order;
      if (playlist.manualOrder) {
        order = [
          for (final PlaylistTrack row in rows)
            if (wanted.contains(row.trackId)) row.trackId,
        ];
        // Un nouveau titre suit son prédécesseur chronologique, déjà placé à ce
        // stade puisque les titres sont parcourus dans cet ordre.
        final Set<String> placed = order.toSet();
        for (int i = 0; i < chronological.length; i++) {
          final String id = chronological[i].id;
          if (placed.contains(id)) continue;
          order.insert(i == 0 ? 0 : order.indexOf(chronological[i - 1].id) + 1, id);
        }
      } else {
        order = [for (final Track t in chronological) t.id];
      }

      final Map<String, PlaylistTrack> rowById = {for (final PlaylistTrack row in rows) row.trackId: row};
      final List<PlaylistTrack> dropped = rows.where((row) => !wanted.contains(row.trackId)).toList();
      final List<int> misplaced = [
        for (int i = 0; i < order.length; i++)
          if (rowById[order[i]] case final row when row == null || row.position != i || row.isPendingPlacement) i,
      ];
      if (dropped.isEmpty && misplaced.isEmpty) return;
      // Un seul lot : des dates reçues peuvent déplacer des centaines de titres.
      await _db.batch((batch) {
        for (final PlaylistTrack row in dropped) {
          batch.delete(_db.playlistTracks, row);
        }
        for (final int i in misplaced) {
          final String id = order[i];
          if (rowById.containsKey(id)) {
            batch.update(
              _db.playlistTracks,
              PlaylistTracksCompanion(position: Value(i), isPendingPlacement: const Value(false)),
              where: (t) => t.playlistId.equals(playlistId) & t.trackId.equals(id),
            );
          } else {
            batch.insert(
              _db.playlistTracks,
              PlaylistTracksCompanion.insert(
                playlistId: playlistId,
                trackId: id,
                position: i,
                isPendingPlacement: const Value(false),
              ),
            );
          }
        }
      });
    });
  }

  /// Complète les dates depuis iTunes (P5), puis [sync]. Sans geste
  /// ([requested] faux) : seulement si l'enrichissement automatique est activé
  /// et qu'un titre n'a pas de date complète. `false` : échec réseau.
  Future<bool> loadReleaseDates(String playlistId, {bool requested = false}) async {
    final Playlist? playlist = await _find(playlistId);
    final String? key = playlist?.artistKey;
    if (playlist == null || key == null) return true;

    final List<Track> tracks = await _artists.fetchTracksOfArtist(key);
    final bool ask = requested
        ? tracks.isNotEmpty
        : tracks.any((t) => _lacksDay(t.releaseDate)) && await AutoEnrichPreference.isEnabled();
    bool ok = true;
    if (ask) {
      final List<OnlineTrackResult>? songs = await _attempt(() => _api.fetchArtistSongs(playlist.title));
      ok = songs != null;
      if (songs != null && await _applyDates(key, songs)) {
        final List<OnlineTrackResult>? catalog = await _attempt(() => _api.fetchArtistCatalog(playlist.title));
        ok = catalog != null;
        if (catalog != null) await _applyDates(key, catalog);
      }
    }
    await sync(playlistId);
    return ok;
  }

  /// « Remettre l'ordre chronologique ». `false` : échec réseau, l'ordre est
  /// alors établi avec les dates connues.
  Future<bool> resetOrder(String playlistId) async {
    await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId) & p.artistKey.isNotNull()))
        .write(const PlaylistsCompanion(manualOrder: Value(false)));
    // Tout de suite, sans attendre le réseau.
    await sync(playlistId);
    return loadReleaseDates(playlistId, requested: true);
  }

  /// Nombre de titres par clé d'artiste, en un seul flux pour tous les
  /// carrousels. Un titre crédité sous deux écritures ne compte qu'une fois.
  Stream<Map<String, int>> watchTrackCounts() {
    final query = _db.selectOnly(_db.trackArtists)..addColumns([_db.trackArtists.trackId, _db.trackArtists.artistName]);
    return query.watch().map((rows) {
      final Map<String, Set<String>> trackIds = {};
      // Chaque nom n'est normalisé qu'une fois : ce flux réémet à chaque titre importé.
      final Map<String, String> keys = {};
      for (final TypedResult row in rows) {
        final String name = row.read(_db.trackArtists.artistName)!;
        final String key = keys[name] ??= ArtistNameNormalizer.normalizeForGrouping(name);
        (trackIds[key] ??= {}).add(row.read(_db.trackArtists.trackId)!);
      }
      return {for (final MapEntry<String, Set<String>> entry in trackIds.entries) entry.key: entry.value.length};
    });
  }

  /// Nombre de titres masqués par playlist, celles qui n'en ont pas exclues.
  Stream<Map<String, int>> watchHiddenCounts() {
    final Expression<int> count = _db.playlistTracks.trackId.count();
    final query = _db.selectOnly(_db.playlistTracks)
      ..addColumns([_db.playlistTracks.playlistId, count])
      ..where(_db.playlistTracks.hidden.equals(true))
      ..groupBy([_db.playlistTracks.playlistId]);
    return query.watch().map((rows) => {
          for (final TypedResult row in rows) row.read(_db.playlistTracks.playlistId)!: row.read(count)!,
        });
  }

  Future<Playlist?> _find(String playlistId) =>
      (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).getSingleOrNull();

  Future<String> _canonicalName(String artistName) async {
    final Set<String> spellings = (await _artists.fetchSpellings(artistName)).toSet();
    return spellings.isEmpty
        ? ArtistNameNormalizer.normalize(artistName)
        : ArtistNameNormalizer.pickCanonical(spellings);
  }

  static bool _lacksDay(String releaseDate) => releaseDate.length < 10;

  // Échec silencieux (P5) : on garde l'ordre calculé avec ce qu'on a.
  static Future<List<OnlineTrackResult>?> _attempt(Future<List<OnlineTrackResult>> Function() request) async {
    try {
      return await request();
    } catch (error, stack) {
      recordError('Catalogue', error, stack);
      return null;
    }
  }

  /// Écrit les dates qui changent, et la place dans l'album si elle est
  /// inconnue : elle départage les titres d'un même jour. `true` s'il manque
  /// encore une date, ou une place dans un album qui a d'autres titres.
  Future<bool> _applyDates(String artistKey, List<OnlineTrackResult> results) {
    final Map<String, List<OnlineTrackResult>> byTitle = {};
    for (final OnlineTrackResult result in results) {
      (byTitle[songTitleKey(result.title)] ??= []).add(result);
    }
    return _db.transaction(() async {
      bool lacking = false;
      final Map<String, int> albumSizes = {};
      final Set<String> unplaced = {};
      for (final Track track in await _artists.fetchTracksOfArtist(artistKey)) {
        final String album = songTitleKey(track.album);
        String date = track.releaseDate;
        OnlineTrackResult? onAlbum;
        for (final OnlineTrackResult result in byTitle[songTitleKey(track.title)] ?? const []) {
          // Un live ou un remix a sa propre date.
          if (!TrackMatchConfidence.sameVersionKeywords(track.title, result.title)) continue;
          // « Starboy » est crédité à The Weeknd, même dans la playlist de Daft Punk.
          if (!track.artists.any((artist) => isCreditedArtist(result.artist, artist))) continue;
          date = mergeReleaseDate(date, result.releaseDate, onlyYear: lockedReleaseYear(track));
          // Même album, édition à part : sur une compilation, la place est autre.
          if (track.trackNumber == 0 &&
              result.trackNumber != null &&
              result.album != null &&
              songTitleKey(result.album!) == album) {
            onAlbum ??= result;
          }
        }
        if (date != track.releaseDate || onAlbum != null) {
          await (_db.update(_db.tracks)..where((t) => t.id.equals(track.id))).write(TracksCompanion(
            releaseDate: Value(date),
            trackNumber: Value.absentIfNull(onAlbum?.trackNumber),
            discNumber: Value.absentIfNull(onAlbum?.discNumber),
          ));
        }
        lacking = lacking || _lacksDay(date);
        if (album.isEmpty) continue;
        albumSizes.update(album, (size) => size + 1, ifAbsent: () => 1);
        if (track.trackNumber == 0 && onAlbum == null) unplaced.add(album);
      }
      return lacking || unplaced.any((album) => albumSizes[album]! > 1);
    });
  }
}
