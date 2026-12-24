import 'package:dio/dio.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/identity/track_search.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart';
import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../domain/search_result.dart';
import 'search_repository.dart';

/// Ce que la bibliothèque connaît (artistes, playlists, titres), puis ce
/// qu'iTunes propose en plus (artistes, titres).
typedef Suggestions = ({List<SearchResult> library, List<SearchResult> online});

/// Suggestions pendant la frappe : les premiers résultats de la recherche, sans
/// attendre le réseau. iTunes ne remplit que les places libres, à la suite : une
/// ligne déjà affichée ne bouge pas sous le doigt.
class AutocompleteRepository {
  AutocompleteRepository(this._search, this._metadataApiClient);

  final SearchRepository _search;
  final MetadataApiClient _metadataApiClient;

  static const int _maxArtists = 2;
  static const int _maxPlaylists = 2;
  static const int _maxTracks = 3;
  // Plus que de places libres : une partie des réponses est déjà dans la
  // bibliothèque.
  static const int _onlineFetchLimit = 8;

  Stream<Suggestions> suggest(String query, {CancelToken? cancelToken}) async* {
    final List<SearchResult> local = await _search.searchLocal(query, maxTracks: _maxTracks);
    final List<ArtistSearchResult> artists = local.whereType<ArtistSearchResult>().take(_maxArtists).toList();
    final List<TrackSearchResult> tracks = local.whereType<TrackSearchResult>().take(_maxTracks).toList();
    final List<SearchResult> library = [
      ...artists,
      ...local.whereType<PlaylistSearchResult>().take(_maxPlaylists),
      ...tracks,
    ];
    yield (library: library, online: const []);
    if (artists.length == _maxArtists && tracks.length == _maxTracks) return;

    final List<OnlineTrackResult> online;
    try {
      online = await _metadataApiClient.search(
        query,
        limit: _onlineFetchLimit,
        cancelToken: cancelToken,
        retryOnFailure: false,
      );
    } catch (error, stack) {
      // Hors ligne, ou nouvelle frappe : jamais d'erreur en pleine saisie.
      recordError('Catalogue', error, stack);
      return;
    }
    yield (
      library: library,
      online: [
        ..._newArtists(query, online, artists).take(_maxArtists - artists.length),
        ..._newTracks(online, tracks).take(_maxTracks - tracks.length),
      ],
    );
  }

  /// Les artistes dont le nom a été tapé, et non ceux d'un titre qui correspond.
  /// iTunes donne à « Queen & David Bowie » l'identifiant de Queen : le nom le
  /// plus court d'un identifiant est celui de l'artiste.
  Iterable<SearchResult> _newArtists(
    String query,
    List<OnlineTrackResult> online,
    List<ArtistSearchResult> known,
  ) sync* {
    final Map<Object, String> names = {};
    final matches = trackSearchMatcher(query);
    for (final OnlineTrackResult result in online) {
      final String name = result.artist.trim();
      if (!matches(name, const [])) continue;
      names.update(
        result.artistId ?? name,
        (kept) => name.length < kept.length ? name : kept,
        ifAbsent: () => name,
      );
    }
    final Set<String> seen = {for (final artist in known) ArtistNameNormalizer.normalizeForGrouping(artist.artistName)};
    for (final String name in names.values) {
      if (seen.add(ArtistNameNormalizer.normalizeForGrouping(name))) yield ArtistSearchResult(name);
    }
  }

  /// Ni un titre déjà possédé, ni deux fois le même (iTunes répète un titre
  /// pour chacun de ses albums).
  Iterable<SearchResult> _newTracks(List<OnlineTrackResult> online, List<TrackSearchResult> known) sync* {
    final Set<(String, String)> seen = {};
    for (final OnlineTrackResult result in online) {
      final String key = songTitleKey(result.title);
      final bool owned = known.any((local) =>
          songTitleKey(local.track.title) == key &&
          local.track.artists.any((artist) => isCreditedArtist(result.artist, artist)));
      if (!owned && seen.add((key, ArtistNameNormalizer.normalizeForGrouping(result.artist)))) {
        yield OnlineTrackSearchResult(result);
      }
    }
  }
}
