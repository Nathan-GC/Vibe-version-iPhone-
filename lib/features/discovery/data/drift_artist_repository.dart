import 'package:drift/drift.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/coalesced_watch.dart';
import '../../../core/storage/database/release_date.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../domain/artist_filter.dart';
import '../domain/artist_sort.dart';
import '../domain/artist_track_count.dart';
import '../domain/playlist_artist_candidate.dart';
import 'artist_repository.dart';

class DriftArtistRepository implements ArtistRepository {
  DriftArtistRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<List<Track>> watchArtistTracks(
    String artistName, {
    ArtistFilter filter = ArtistFilter.all,
    ArtistSort sort = ArtistSort.chronological,
  }) {
    return watchCoalesced(
      _db.tableUpdates(TableUpdateQuery.onAllTables([_db.tracks, _db.trackArtists])),
      () async => _sort(_filterTracks(await fetchTracksOfArtist(artistName), filter), sort),
    );
  }

  /// Morceaux crédités à l'artiste, featurings compris, sans flux : utilisable
  /// dans une transaction.
  ///
  /// [artistName] peut être le nom canonique de [fetchAllArtistNames], qui
  /// regroupe toutes les variantes de même clé [ArtistNameNormalizer.
  /// normalizeForGrouping] (casse, espaces, ponctuation : "Jay-Z"/"JAY Z") —
  /// chaque variante réellement stockée est donc résolue avec cette MÊME clé
  /// (Lot 2.2). L'ancien `lower(artist_name) = ?` ne couvrait que la casse,
  /// en ASCII seulement ("CÉLINE DION" ≠ "Céline Dion" pour SQLite) : les
  /// morceaux des autres variantes étaient omis de "Ajouter par artiste".
  Future<List<Track>> fetchTracksOfArtist(String artistName) async {
    final List<String> variants = await fetchSpellings(artistName);
    if (variants.isEmpty) return const [];

    final query = _db.select(_db.tracks).join([
      innerJoin(_db.trackArtists, _db.trackArtists.trackId.equalsExp(_db.tracks.id)),
    ])
      ..where(_db.trackArtists.artistName.isIn(variants));

    // Un morceau crédité sous deux variantes ("Daft Punk" + "DAFT PUNK")
    // sort une ligne par variante : une seule entrée par morceau, sans quoi
    // l'ajout en playlist insérerait deux fois la même clé primaire.
    final Map<String, Track> byId = {};
    for (final row in await query.get()) {
      final Track track = row.readTable(_db.tracks);
      byId.putIfAbsent(track.id, () => track);
    }
    return byId.values.toList();
  }

  /// Écritures enregistrées de l'artiste (même clé de regroupement).
  Future<List<String>> fetchSpellings(String artistName) async {
    final String key = ArtistNameNormalizer.normalizeForGrouping(artistName);
    return [
      for (final String name in await _distinctArtistNames())
        if (ArtistNameNormalizer.normalizeForGrouping(name) == key) name,
    ];
  }

  Future<List<String>> _distinctArtistNames() async {
    final query = _db.selectOnly(_db.trackArtists, distinct: true)..addColumns([_db.trackArtists.artistName]);
    return [for (final row in await query.get()) row.read(_db.trackArtists.artistName)!];
  }

  List<Track> _filterTracks(List<Track> tracks, ArtistFilter filter) {
    switch (filter) {
      case ArtistFilter.all:
        return tracks;
      case ArtistFilter.albums:
        return tracks.where((t) => t.album.trim().isNotEmpty).toList();
      case ArtistFilter.singlesEps:
        return tracks.where((t) => t.album.trim().isEmpty).toList();
      case ArtistFilter.collaborations:
        return tracks.where((t) => t.artists.length > 1).toList();
    }
  }

  List<Track> _sort(List<Track> tracks, ArtistSort sort) {
    final List<Track> sorted = [...tracks];
    switch (sort) {
      case ArtistSort.chronological:
        // L'inverse exact de l'ordre de parution (le plus récent d'abord) :
        // « Ajouter par artiste » le retourne pour retrouver celui-ci.
        return sortChronologically(tracks).reversed.toList();
      case ArtistSort.popularity:
        sorted.sort((a, b) => b.playCount.compareTo(a.playCount));
      case ArtistSort.alphabetical:
        sorted.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }
    return sorted;
  }

  @override
  Future<List<String>> fetchAllArtistNames() async {
    final List<String> rawNames = await _distinctArtistNames();
    // QA Section 3.A : un même artiste tagué sous plusieurs casses d'un
    // fichier à l'autre (ex. "ABBA" et "Abba") apparaissait jusqu'ici comme
    // deux entrées distinctes dans "Ajouter par artiste" — une seule entrée
    // canonique par variante désormais (voir fetchTracksOfArtist pour la
    // résolution par clé qui garde ce choix sûr en aval).
    final List<String> names = ArtistNameNormalizer.dedupeCaseInsensitive(rawNames);
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return names;
  }

  @override
  Future<List<PlaylistArtistCandidate>> fetchArtistsForPlaylist([String? playlistId]) async {
    // Deux lectures en bloc puis regroupement en Dart (pas une requête par
    // artiste : bibliothèques de plusieurs milliers de titres). Même clé de
    // regroupement et même nom canonique que fetchTracksOfArtist /
    // fetchAllArtistNames, pour que le compte annoncé soit exactement ce que
    // l'ajout insérera.
    final creditsQuery = _db.selectOnly(_db.trackArtists)
      ..addColumns([_db.trackArtists.trackId, _db.trackArtists.artistName]);
    final List<TypedResult> credits = await creditsQuery.get();

    final Set<String> inPlaylist = {};
    if (playlistId != null) {
      final inPlaylistQuery = _db.selectOnly(_db.playlistTracks)
        ..addColumns([_db.playlistTracks.trackId])
        ..where(_db.playlistTracks.playlistId.equals(playlistId));
      inPlaylist.addAll([for (final row in await inPlaylistQuery.get()) row.read(_db.playlistTracks.trackId)!]);
    }

    final Set<String> rawNames = {for (final row in credits) row.read(_db.trackArtists.artistName)!};
    final Map<String, String> canonicalByKey = {
      for (final String name in ArtistNameNormalizer.dedupeCaseInsensitive(rawNames))
        ArtistNameNormalizer.normalizeForGrouping(name): name,
    };

    // Ensemble : un morceau crédité sous deux variantes ne compte qu'une fois.
    final Map<String, Set<String>> trackIdsByKey = {};
    for (final row in credits) {
      final String key = ArtistNameNormalizer.normalizeForGrouping(row.read(_db.trackArtists.artistName)!);
      trackIdsByKey.putIfAbsent(key, () => {}).add(row.read(_db.trackArtists.trackId)!);
    }

    final List<PlaylistArtistCandidate> result = [
      for (final MapEntry<String, Set<String>> entry in trackIdsByKey.entries)
        PlaylistArtistCandidate(
          artistName: canonicalByKey[entry.key]!,
          totalTracks: entry.value.length,
          missingTracks: entry.value.where((id) => !inPlaylist.contains(id)).length,
        ),
    ];
    result.sort((a, b) => a.artistName.toLowerCase().compareTo(b.artistName.toLowerCase()));
    return result;
  }

  @override
  Future<List<ArtistTrackCount>> fetchAllArtistsWithTrackCount() async {
    final countExp = _db.trackArtists.trackId.count();
    final query = _db.selectOnly(_db.trackArtists)
      ..addColumns([_db.trackArtists.artistName, countExp])
      ..groupBy([_db.trackArtists.artistName])
      ..orderBy([OrderingTerm.asc(_db.trackArtists.artistName)]);
    final List<TypedResult> rows = await query.get();

    return [
      for (final row in rows)
        ArtistTrackCount(artistName: row.read(_db.trackArtists.artistName)!, trackCount: row.read(countExp) ?? 0),
    ];
  }
}
