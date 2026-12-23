import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../../discovery/data/artist_providers.dart';
import 'artist_playlist_repository.dart';
import 'carousel_providers.dart';

/// Une carte d'un carrousel d'artistes. [trackCount] : ses titres dans la
/// bibliothèque ; s'il vaut 0, l'écran décide de l'afficher ou non.
/// [visibleCount] : sans les titres masqués, le nombre affiché (P10).
typedef ArtistCard = ({Playlist playlist, int trackCount, int visibleCount});

final Provider<ArtistPlaylistRepository> artistPlaylistRepositoryProvider = Provider<ArtistPlaylistRepository>((ref) {
  return ArtistPlaylistRepository(ref.watch(appDatabaseProvider), ref.watch(artistMetadataApiProvider));
});

final artistTrackCountsProvider = StreamProvider<Map<String, int>>((ref) {
  return ref.watch(artistPlaylistRepositoryProvider).watchTrackCounts();
});

final _hiddenCountsProvider = StreamProvider<Map<String, int>>((ref) {
  return ref.watch(artistPlaylistRepositoryProvider).watchHiddenCounts();
});

/// Artistes d'un carrousel : le plus de titres d'abord, puis par nom (D15).
final artistCarouselProvider = Provider.family<AsyncValue<List<ArtistCard>>, String>((ref, carouselId) {
  final AsyncValue<List<Playlist>> playlists = ref.watch(carouselPlaylistsProvider(carouselId));
  return switch ((ref.watch(artistTrackCountsProvider), ref.watch(_hiddenCountsProvider))) {
    (AsyncValue(value: final counts?), AsyncValue(value: final hidden?)) =>
      playlists.whenData((list) => _cards(list, counts, hidden)),
    (AsyncError(:final error, :final stackTrace), _) ||
    (_, AsyncError(:final error, :final stackTrace)) =>
      AsyncValue.error(error, stackTrace),
    _ => const AsyncValue.loading(),
  };
});

List<ArtistCard> _cards(List<Playlist> playlists, Map<String, int> counts, Map<String, int> hidden) {
  ArtistCard card(Playlist playlist) {
    final int total = counts[playlist.artistKey] ?? 0;
    // Jamais négatif : un titre retiré peut être compté masqué le temps d'une mise à jour.
    return (playlist: playlist, trackCount: total, visibleCount: math.max(0, total - (hidden[playlist.id] ?? 0)));
  }

  String name(ArtistCard card) => ArtistNameNormalizer.normalizeForGrouping(card.playlist.title);
  return playlists.map(card).toList()
    ..sort((a, b) {
      final int byCount = b.visibleCount.compareTo(a.visibleCount);
      return byCount != 0 ? byCount : name(a).compareTo(name(b));
    });
}
