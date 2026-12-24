import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/database/database_provider.dart';
import '../../library/data/library_providers.dart' show metadataApiClientProvider;
import '../domain/search_result.dart';
import 'search_repository.dart';

final Provider<SearchRepository> searchRepositoryProvider = Provider<SearchRepository>((ref) {
  return SearchRepository(ref.watch(appDatabaseProvider), ref.watch(metadataApiClientProvider));
});

/// Requête actuellement soumise par l'utilisateur (mise à jour à la validation).
class SearchQuery extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final NotifierProvider<SearchQuery, String> searchQueryProvider =
    NotifierProvider<SearchQuery, String>(SearchQuery.new);

/// Sans la reprise automatique de Riverpod : hors ligne, elle laissait les
/// squelettes des minutes avant de dire qu'il n'y a pas de réponse.
final FutureProvider<List<SearchResult>> searchResultsProvider = FutureProvider<List<SearchResult>>(
  retry: (_, __) => null,
  (ref) {
    final String query = ref.watch(searchQueryProvider);
    return ref.watch(searchRepositoryProvider).search(query);
  },
);
