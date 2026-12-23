import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import 'carousel_repository.dart';

final Provider<CarouselRepository> carouselRepositoryProvider = Provider<CarouselRepository>((ref) {
  return CarouselRepository(ref.watch(appDatabaseProvider));
});

final carouselsProvider = StreamProvider.family<List<Carousel>, CarouselKind>((ref, kind) {
  return ref.watch(carouselRepositoryProvider).watchCarousels(kind);
});

final carouselPlaylistsProvider = StreamProvider.family<List<Playlist>, String>((ref, carouselId) {
  return ref.watch(carouselRepositoryProvider).watchPlaylists(carouselId);
});

/// Playlists aussi rangées ailleurs : celles qu'on peut retirer de « Mes playlists ».
final carouselIdsElsewhereProvider = StreamProvider.family<Set<String>, String>((ref, carouselId) {
  return ref.watch(carouselRepositoryProvider).watchIdsInOtherCarousels(carouselId);
});
