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

    final onlineResults = await _metadataApiClient.search(trimmed);
    return onlineResults.map(OnlineTrackSearchResult.new).toList();
  }

  /// La bibliothèque seule : artistes, playlists puis titres. Filtré en Dart : le
  /// LIKE de SQLite ne sait pas ignorer les accents.
  Future<List<SearchResult>> searchLocal(String query) async {
    bool matches(String title, [List<String> artists = const []]) =>
        trackMatchesSearch(title: title, artists: artists, query: query);

    // Les titres dont le nom correspond passent devant ceux trouvés par l'artiste.
    final List<Track> byTitle = [];
    final List<Track> byArtist = [];
    for (final Track track in await _db.select(_db.tracks).get()) {
      if (matches(track.title)) {
        byTitle.add(track);
      } else if (matches(track.title, track.artists)) {
        byArtist.add(track);
      }
    }
    // Les playlists d'artiste restent à part : leur artiste est déjà dans les résultats.
    final List<Playlist> playlists = await (_db.select(_db.playlists)..where((p) => p.artistKey.isNull())).get();

    return [
      for (final String name in await _searchArtistNames(matches)) ArtistSearchResult(name),
      for (final Playlist playlist in playlists)
        if (matches(playlist.title)) PlaylistSearchResult(playlist),
      for (final Track track in [...byTitle, ...byArtist]) TrackSearchResult(track),
    ];
  }

  /// Un seul nom par artiste, quelles que soient ses écritures.
  Future<List<String>> _searchArtistNames(bool Function(String name) matches) async {
    final query = _db.selectOnly(_db.trackArtists, distinct: true)..addColumns([_db.trackArtists.artistName]);
    final Iterable<String> names = (await query.get()).map((row) => row.read(_db.trackArtists.artistName)!);
    return ArtistNameNormalizer.dedupeCaseInsensitive(names.where(matches));
  }
}
