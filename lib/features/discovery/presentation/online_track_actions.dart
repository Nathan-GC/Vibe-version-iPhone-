import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_repository.dart';

/// Le titre de la bibliothèque qui correspond à un titre en ligne : seul un
/// titre possédé peut être ajouté à une playlist. `autoDispose` : ces résultats ne servent qu'à l'affichage de la feuille de
/// discographie ouverte, inutile de les garder en mémoire au-delà.
final localTrackMatchProvider =
    FutureProvider.autoDispose.family<Track?, ({String title, String artist})>((ref, query) {
  return ref.watch(trackRepositoryProvider).findLocalMatch(query.title, query.artist);
});
