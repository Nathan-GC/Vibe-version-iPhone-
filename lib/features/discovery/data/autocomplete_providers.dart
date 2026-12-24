import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../library/data/library_providers.dart' show metadataApiClientProvider;
import 'autocomplete_repository.dart';
import 'search_providers.dart';

final Provider<AutocompleteRepository> autocompleteRepositoryProvider = Provider<AutocompleteRepository>((ref) {
  return AutocompleteRepository(ref.watch(searchRepositoryProvider), ref.watch(metadataApiClientProvider));
});

/// Texte tapé en direct, à chaque frappe — pilote seulement l'affichage
/// (ouvrir/fermer le panneau) ; la requête réseau, elle, attend le texte
/// débouncé ci-dessous.
class LiveQuery extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final NotifierProvider<LiveQuery, String> liveQueryProvider = NotifierProvider<LiveQuery, String>(LiveQuery.new);

/// Texte débouncé (300ms d'inactivité) écrit par un `Timer` géré dans
/// `_DiscoveryScreenState` — c'est cette valeur, pas `liveQueryProvider`, qui
/// déclenche la requête de suggestions.
class DebouncedAutocompleteQuery extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final NotifierProvider<DebouncedAutocompleteQuery, String> debouncedAutocompleteQueryProvider =
    NotifierProvider<DebouncedAutocompleteQuery, String>(DebouncedAutocompleteQuery.new);

/// Suggestions pour le texte débouncé courant : celles de la bibliothèque, puis
/// complétées en ligne. Chaque changement de texte annule la requête en vol :
/// une réponse périmée ne s'affiche jamais après une plus récente.
final autocompleteSuggestionsProvider = StreamProvider.autoDispose<Suggestions>((ref) {
  final String query = ref.watch(debouncedAutocompleteQueryProvider).trim();
  if (query.length < 2) return Stream.value((library: const [], online: const []));

  final CancelToken cancelToken = CancelToken();
  ref.onDispose(cancelToken.cancel);

  return ref.watch(autocompleteRepositoryProvider).suggest(query, cancelToken: cancelToken);
});
