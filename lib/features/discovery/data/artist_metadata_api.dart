import '../../../core/diagnostics/error_journal.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart';
import '../../../core/networking/metadata_api_client/online_album_result.dart';
import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../domain/album_group.dart';
import '../domain/artist_metadata.dart';

/// Interroge l'API publique iTunes Search (sans clé requise) pour décorer
/// l'en-tête du profil artiste (genre principal + pochette HD), ses morceaux
/// populaires et sa discographie complète, pendant que la liste de morceaux
/// locale se charge séparément.
///
/// Cache mémoire par méthode et par artiste, réinitialisé à chaque redémarrage :
/// un artiste déjà visité revient sans nouvel appel. Toutes ces demandes ont
/// quelqu'un qui attend devant l'écran : une seule tentative.
class ArtistMetadataApi {
  ArtistMetadataApi({MetadataApiClient? metadataApiClient})
      : _metadataApiClient = metadataApiClient ?? MetadataApiClient();

  final MetadataApiClient _metadataApiClient;

  // Requêtes en cours ou réussies, par artiste : deux demandes simultanées n'en
  // font qu'une, un échec est oublié.
  final Map<String, Future<List<OnlineTrackResult>>> _songsCache = {};
  final Map<String, Future<List<OnlineTrackResult>>> _catalogCache = {};
  final Map<String, Future<List<OnlineAlbumResult>>> _albumsCache = {};
  final Map<String, ArtistMetadata?> _metadataCache = {};

  /// "Morceaux populaires" (Profil Artiste) : les [limit] premiers titres
  /// DIFFÉRENTS, ceux que l'utilisateur possède compris.
  Future<List<OnlineTrackResult>> fetchTopTracks(String artistName, {int limit = 5}) async {
    final Map<String, OnlineTrackResult> byTitle = {};
    for (final OnlineTrackResult song in await fetchArtistSongs(artistName)) {
      byTitle.putIfAbsent(songTitleKey(song.title), () => song);
    }
    return byTitle.values.take(limit).toList();
  }

  /// Première des deux requêtes par artiste (P5) : 200 titres, dans l'ordre de
  /// popularité. Une seule tentative.
  Future<List<OnlineTrackResult>> fetchArtistSongs(String artistName) {
    return _once(
      _songsCache,
      artistName,
      () => _metadataApiClient.searchByArtist(artistName, limit: 200, retryOnFailure: false),
    );
  }

  /// Seconde requête : tous les titres de l'artiste, ceux où il n'est qu'invité
  /// compris, d'après l'`artistId` du premier résultat à son nom exact — vide
  /// s'il n'y en a aucun.
  Future<List<OnlineTrackResult>> fetchArtistCatalog(String artistName) {
    return _once(_catalogCache, artistName, () async {
      final String key = ArtistNameNormalizer.normalizeForGrouping(artistName);
      for (final OnlineTrackResult song in await fetchArtistSongs(artistName)) {
        final int? id = song.artistId;
        if (id == null || ArtistNameNormalizer.normalizeForGrouping(song.artist) != key) continue;
        return _metadataApiClient.lookupArtistSongs(id, retryOnFailure: false);
      }
      return const [];
    });
  }

  Future<T> _once<T>(Map<String, Future<T>> cache, String artistName, Future<T> Function() load) {
    final String key = ArtistNameNormalizer.normalizeForGrouping(artistName);
    return cache[key] ??= load().onError((Object error, StackTrace stackTrace) {
      cache.remove(key);
      Error.throwWithStackTrace(error, stackTrace);
    });
  }

  /// "Discographie & Albums" (Profil Artiste), triée du plus récent au plus
  /// ancien — les albums sans date connue sont relégués en fin de liste
  /// plutôt qu'en tête (voir tri ci-dessous).
  Future<List<AlbumGroup>> fetchAlbums(String artistName, {int limit = 20}) async {
    final List<AlbumGroup> groups = [
      for (final OnlineAlbumResult album in await _artistAlbums(artistName, limit: limit))
        AlbumGroup(
          album: album.title,
          releaseYear: album.releaseYear ?? 0,
          tracks: const [],
          artworkUrl: album.artworkUrl,
          label: album.label,
          collectionId: album.collectionId,
        ),
    ];
    groups.sort((a, b) => b.releaseYear.compareTo(a.releaseYear));
    return groups;
  }

  /// Les albums dans l'ordre de pertinence d'iTunes, demandés une fois pour la
  /// discographie et l'en-tête.
  Future<List<OnlineAlbumResult>> _artistAlbums(String artistName, {int limit = 20}) {
    return _once(
      _albumsCache,
      artistName,
      () => _metadataApiClient.searchAlbumsByArtist(artistName, limit: limit, retryOnFailure: false),
    );
  }

  /// Morceaux d'un album de la discographie en ligne, pour l'écran ouvert au
  /// tap sur une vignette d'album (voir AlbumGroup.collectionId).
  Future<List<OnlineTrackResult>> fetchAlbumTracks(int collectionId) {
    return _metadataApiClient.fetchCollectionTracks(collectionId, retryOnFailure: false);
  }

  /// En-tête : genre de l'artiste, pochette et label de son album le plus
  /// pertinent (`musicArtist` n'en donne pas). `null` si iTunes ne connaît pas
  /// ce nom exactement.
  Future<ArtistMetadata?> fetchArtistMetadata(String artistName) async {
    if (_metadataCache.containsKey(artistName)) return _metadataCache[artistName];

    // La discographie d'abord : la page la demande de toute façon, et elle passe
    // ainsi devant le genre dans la file des requêtes.
    OnlineAlbumResult? album;
    try {
      final List<OnlineAlbumResult> albums = await _artistAlbums(artistName);
      if (albums.isNotEmpty) album = albums.first;
    } catch (error, stack) {
      // L'en-tête reste utile sans pochette ni label.
      recordError('Catalogue', error, stack);
    }

    final artist = await _metadataApiClient.searchArtist(artistName, retryOnFailure: false);
    return _metadataCache[artistName] =
        artist == null ? null : ArtistMetadata(genre: artist.genre, artworkUrl: album?.artworkUrl, label: album?.label);
  }
}
