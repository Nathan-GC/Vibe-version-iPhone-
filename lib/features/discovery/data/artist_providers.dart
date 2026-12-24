import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import '../../library/data/library_providers.dart' show metadataApiClientProvider;
import '../domain/album_group.dart';
import '../domain/artist_filter.dart';
import '../domain/artist_metadata.dart';
import '../domain/artist_sort.dart';
import '../domain/artist_track_count.dart';
import '../domain/playlist_artist_candidate.dart';
import 'artist_metadata_api.dart';
import 'artist_repository.dart';
import 'drift_artist_repository.dart';

final Provider<ArtistRepository> artistRepositoryProvider = Provider<ArtistRepository>((ref) {
  return DriftArtistRepository(ref.watch(appDatabaseProvider));
});

final Provider<ArtistMetadataApi> artistMetadataApiProvider =
    Provider<ArtistMetadataApi>((ref) => ArtistMetadataApi(metadataApiClient: ref.watch(metadataApiClientProvider)));

// Les lectures en ligne ci-dessous n'ont pas la reprise automatique de Riverpod
// (`retry`) : un écran dit vite qu'il n'a pas de réponse.

/// `autoDispose` : sans lui, un premier échec resterait jusqu'au redémarrage.
final artistMetadataProvider = FutureProvider.autoDispose.family<ArtistMetadata?, String>(
  retry: (_, __) => null,
  (ref, artistName) => ref.watch(artistMetadataApiProvider).fetchArtistMetadata(artistName),
);

typedef ArtistTracksQuery = ({String artistName, ArtistFilter filter, ArtistSort sort});

/// `autoDispose` : la base est relue à chaque ouverture de la page. Une écoute
/// ne réveille plus les lectures de `tracks`, le tri « Popularité » resterait
/// sinon celui de la première visite.
final artistTracksProvider = StreamProvider.autoDispose.family<List<Track>, ArtistTracksQuery>((ref, query) {
  return ref
      .watch(artistRepositoryProvider)
      .watchArtistTracks(query.artistName, filter: query.filter, sort: query.sort);
});

/// "Morceaux populaires" (Profil Artiste) — `autoDispose` : inutile de garder
/// ces résultats en mémoire une fois l'écran quitté.
final artistTopTracksProvider = FutureProvider.autoDispose.family<List<OnlineTrackResult>, String>(
  retry: (_, __) => null,
  (ref, artistName) => ref.watch(artistMetadataApiProvider).fetchTopTracks(artistName),
);

/// "Discographie & Albums" (Profil Artiste).
final artistDiscographyProvider = FutureProvider.autoDispose.family<List<AlbumGroup>, String>(
  retry: (_, __) => null,
  (ref, artistName) => ref.watch(artistMetadataApiProvider).fetchAlbums(artistName),
);

/// Morceaux d'un album de la discographie en ligne, chargés à la demande
/// (tap sur une vignette d'album) — voir AlbumGroup.collectionId.
final albumTracksProvider = FutureProvider.autoDispose.family<List<OnlineTrackResult>, int>(
  retry: (_, __) => null,
  (ref, collectionId) => ref.watch(artistMetadataApiProvider).fetchAlbumTracks(collectionId),
);

/// Artistes avec leurs compteurs (total / manquants) pour la playlist donnée —
/// filtre de "Ajouter par artiste", et sans playlist (`null`) liste de la
/// feuille d'un carrousel d'artistes. Pas de flux réactif : la bibliothèque ne
/// change pas pendant qu'une de ces feuilles est ouverte.
final artistsForPlaylistProvider =
    FutureProvider.autoDispose.family<List<PlaylistArtistCandidate>, String?>((ref, playlistId) {
  return ref.watch(artistRepositoryProvider).fetchArtistsForPlaylist(playlistId);
});

/// Écran de Fusion Manuelle (Section 4, Réglages) — `autoDispose` : inutile
/// de garder cette liste en mémoire une fois l'écran fermé.
final allArtistsWithTrackCountProvider = FutureProvider.autoDispose<List<ArtistTrackCount>>((ref) {
  return ref.watch(artistRepositoryProvider).fetchAllArtistsWithTrackCount();
});
