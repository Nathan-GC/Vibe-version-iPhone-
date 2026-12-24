import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_providers.dart';
import 'package:playlist_app/features/discovery/data/search_providers.dart';
import 'package:playlist_app/features/library/data/library_providers.dart' show metadataApiClientProvider;

import 'fake_itunes.dart';

void main() {
  // Filet : un client resté hors du simulacre reçoit un 400, rien ne sort.
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeItunes itunes;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    itunes = FakeItunes();
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      metadataApiClientProvider.overrideWithValue(itunes.client()),
    ]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('search, suggestions and artist pages all go through the one shared client', () async {
    await container.read(searchRepositoryProvider).search('muse');
    await container.read(autocompleteRepositoryProvider).suggest('muse').drain<void>();
    await container.read(artistMetadataApiProvider).fetchArtistMetadata('Muse');
    await container.read(artistMetadataApiProvider).fetchArtistSongs('Muse');

    expect(itunes.requests, hasLength(5));
  });

  test('a failed online lookup is never retried behind the screen', () async {
    itunes
      ..failSearch = true
      ..failLookup = true;
    container.read(searchQueryProvider.notifier).set('muse');
    final subscriptions = [
      container.listen(searchResultsProvider, (_, __) {}),
      container.listen(artistMetadataProvider('Muse'), (_, __) {}),
      container.listen(artistTopTracksProvider('Muse'), (_, __) {}),
      container.listen(artistDiscographyProvider('Muse'), (_, __) {}),
      container.listen(albumTracksProvider(7), (_, __) {}),
    ];

    // La première reprise de Riverpod partirait au bout de 200 ms.
    await Future<void>.delayed(const Duration(milliseconds: 700));

    // Recherche, discographie, fiche, titres, album : une requête chacun.
    expect(itunes.requests, hasLength(5));
    for (final subscription in subscriptions) {
      expect(subscription.read().hasError, isTrue);
      expect(subscription.read().isLoading, isFalse);
    }
  });
}
