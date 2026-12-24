import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import '../domain/playlist_summary.dart';
import 'drift_playlist_repository.dart';
import 'playlist_manifest_service.dart';
import 'playlist_repository.dart';
import 'playlist_track_repository.dart';

final Provider<PlaylistRepository> playlistRepositoryProvider = Provider<PlaylistRepository>((ref) {
  return DriftPlaylistRepository(ref.watch(appDatabaseProvider));
});

final Provider<PlaylistTrackRepository> playlistTrackRepositoryProvider = Provider<PlaylistTrackRepository>((ref) {
  return PlaylistTrackRepository(ref.watch(appDatabaseProvider));
});

final Provider<PlaylistManifestService> playlistManifestServiceProvider = Provider<PlaylistManifestService>((ref) {
  return PlaylistManifestService(ref.watch(appDatabaseProvider));
});

/// Toutes les playlists, celles d'artiste comprises : réservé à qui doit les
/// connaître toutes (le Lecteur, pour appliquer leur Vibe).
final StreamProvider<List<Playlist>> allPlaylistsProvider = StreamProvider<List<Playlist>>((ref) {
  return ref.watch(playlistRepositoryProvider).watchAll();
});

/// Playlists ordinaires, sans celles d'artiste : elles ne se rangent ni ne se
/// remplissent comme les autres (D17).
final Provider<AsyncValue<List<Playlist>>> playlistsProvider = Provider<AsyncValue<List<Playlist>>>((ref) {
  return ref.watch(allPlaylistsProvider).whenData(
        (playlists) => playlists.where((p) => p.artistKey == null).toList(),
      );
});

final playlistByIdProvider = StreamProvider.family<Playlist?, String>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchPlaylist(playlistId);
});

/// Titres, titres attendus et pochettes de toutes les playlists, en un seul flux.
final StreamProvider<Map<String, PlaylistSummary>> playlistSummariesProvider =
    StreamProvider<Map<String, PlaylistSummary>>((ref) {
  return ref.watch(playlistRepositoryProvider).watchSummaries();
});

/// Le résumé d'une playlist, null tant que rien n'est lu. Qui l'observe ne se
/// redessine que si CE résumé change.
ProviderListenable<PlaylistSummary?> playlistSummary(String playlistId) => playlistSummariesProvider.select(
      (all) => all.value == null ? null : all.value![playlistId] ?? PlaylistSummary.empty,
    );

/// État du bouton "J'aime" (Étape 3) — réactif, pas besoin que la playlist
/// "Titres likés" existe déjà pour regarder si `trackId` en fait partie.
final isTrackLikedProvider = StreamProvider.autoDispose.family<bool, String>((ref, trackId) {
  return ref.watch(playlistTrackRepositoryProvider).watchContainsTrack(kLikedPlaylistId, trackId);
});
