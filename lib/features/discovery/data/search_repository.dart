import 'package:drift/drift.dart';

import '../../../core/identity/track_search.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../domain/search_result.dart';

/// Recherche unifiée : interroge d'abord la base locale (tracks, playlists,
/// artistes) ; si aucun résultat local, interroge l'API publique iTunes.
class SearchRepository {
  SearchRepository(this._db, this._metadataApiClient);

  final AppDatabase _db;
  final MetadataApiClient _metadataApiClient;

  Future<List<SearchResult>> search(String query) async {
    final String trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final List<SearchResult> localResults = await searchLocal(trimmed);
    if (localResults.isNotEmpty) return localResults;

    final onlineResults = await _metadataApiClient.search(trimmed, retryOnFailure: false);
    return onlineResults.map(OnlineTrackSearchResult.new).toList();
  }

  /// La bibliothèque seule : artistes, playlists puis titres ([maxTracks] au
  /// plus). Filtré en Dart : le LIKE de SQLite ne sait pas ignorer les accents.
  Future<List<SearchResult>> searchLocal(String query, {int? maxTracks}) async {
    final search = trackSearchMatcher(query);
    bool matches(String title, [List<String> artists = const []]) => search(title, artists);

    // Les playlists d'artiste restent à part : leur artiste est déjà dans les résultats.
    final List<Playlist> playlists = await (_db.select(_db.playlists)..where((p) => p.artistKey.isNull())).get();

    return [
      for (final String name in await _searchArtistNames(matches)) ArtistSearchResult(name),
      for (final Playlist playlist in playlists)
        if (matches(playlist.title)) PlaylistSearchResult(playlist),
      for (final Track track in await _searchTracks(matches, maxTracks)) TrackSearchResult(track),
    ];
  }

  /// Trois colonnes suffisent pour filtrer : seuls les titres retenus sont lus
  /// en entier.
  Future<List<Track>> _searchTracks(bool Function(String title, [List<String> artists]) matches, int? max) async {
    final query = _db.selectOnly(_db.tracks)..addColumns([_db.tracks.id, _db.tracks.title, _db.tracks.artists]);

    // Les titres dont le nom correspond passent devant ceux trouvés par l'artiste.
    final List<String> byTitle = [];
    final List<String> byArtist = [];
    for (final TypedResult row in await query.get()) {
      final String title = row.read(_db.tracks.title)!;
      if (matches(title)) {
        byTitle.add(row.read(_db.tracks.id)!);
      } else if (matches(title, row.readWithConverter(_db.tracks.artists)!)) {
        byArtist.add(row.read(_db.tracks.id)!);
      }
    }
    final List<String> ids = [...byTitle, ...byArtist].take(max ?? byTitle.length + byArtist.length).toList();

    final Map<String, Track> byId = {};
    // Par paquets : SQLite limite le nombre de variables d'une requête.
    for (int i = 0; i < ids.length; i += 900) {
      final List<String> slice = ids.sublist(i, i + 900 < ids.length ? i + 900 : ids.length);
      for (final Track track in await (_db.select(_db.tracks)..where((t) => t.id.isIn(slice))).get()) {
        byId[track.id] = track;
      }
    }
    // Retiré entre les deux lectures : sauté.
    return [
      for (final String id in ids)
        if (byId[id] case final Track track) track
    ];
  }

  /// Un seul nom par artiste, quelles que soient ses écritures.
  Future<List<String>> _searchArtistNames(bool Function(String name) matches) async {
    final query = _db.selectOnly(_db.trackArtists, distinct: true)..addColumns([_db.trackArtists.artistName]);
    final Iterable<String> names = (await query.get()).map((row) => row.read(_db.trackArtists.artistName)!);
    return ArtistNameNormalizer.dedupeCaseInsensitive(names.where(matches));
  }
}
