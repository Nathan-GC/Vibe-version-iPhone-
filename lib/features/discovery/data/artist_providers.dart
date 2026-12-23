import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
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

final Provider<ArtistMetadataApi> artistMetadataApiProvider = Provider<ArtistMetadataApi>((ref) => ArtistMetadataApi());

final artistMetadataProvider = FutureProvider.family<ArtistMetadata?, String>((ref, artistName) {
  return ref.watch(artistMetadataApiProvider).fetchArtistMetadata(artistName);
});

typedef ArtistTracksQuery = ({String artistName, ArtistFilter filter, ArtistSort sort});

final artistTracksProvider = StreamProvider.family<List<Track>, ArtistTracksQuery>((ref, query) {
  return ref
      .watch(artistRepositoryProvider)
      .watchArtistTracks(query.artistName, filter: query.filter, sort: query.sort);
});

/// "Morceaux populaires" (Profil Artiste) — `autoDispose` : inutile de garder
/// ces résultats en mémoire une fois l'écran quitté.
final artistTopTracksProvider = FutureProvider.autoDispose.family<List<OnlineTrackResult>, String>((ref, artistName) {
  return ref.watch(artistMetadataApiProvider).fetchTopTracks(artistName);
});

/// "Discographie & Albums" (Profil Artiste).
final artistDiscographyProvider = FutureProvider.autoDispose.family<List<AlbumGroup>, String>((ref, artistName) {
  return ref.watch(artistMetadataApiProvider).fetchAlbums(artistName);
});

/// Morceaux d'un album de la discographie en ligne, chargés à la demande
/// (tap sur une vignette d'album) — voir AlbumGroup.collectionId.
final albumTracksProvider = FutureProvider.autoDispose.family<List<OnlineTrackResult>, int>((ref, collectionId) {
  return ref.watch(artistMetadataApiProvider).fetchAlbumTracks(collectionId);
});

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
