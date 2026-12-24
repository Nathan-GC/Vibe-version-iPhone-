import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/library_category.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';

import '../../../core/shared/widgets/track_fixture.dart';

class _CountSelects extends QueryInterceptor {
  int selects = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    selects++;
    return executor.runSelect(statement, args);
  }
}

/// La liste, les comptes et les doublons de la Bibliothèque, dérivés d'une seule
/// lecture des titres.
void main() {
  Future<ProviderContainer> containerWith(List<Track> tracks) async {
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryTracksProvider.overrideWith((ref) => Stream.value(tracks))],
    );
    addTearDown(container.dispose);
    container.listen(libraryShownTracksProvider, (_, __) {});
    await container.read(libraryTracksProvider.future);
    return container;
  }

  List<String> shown(ProviderContainer container) =>
      [for (final Track t in container.read(libraryShownTracksProvider).requireValue) t.title];

  test('accented titles and artists sort with their plain letter', () async {
    final ProviderContainer container = await containerWith([
      fakeTrack(id: '1', title: 'Zaz', artists: ['Elvis']),
      fakeTrack(id: '2', title: 'Émilie', artists: ['Zazie']),
      fakeTrack(id: '3', title: 'elle', artists: ['Étienne Daho']),
      fakeTrack(id: '4', title: 'Fou', artists: ['Étienne Daho']),
    ]);

    // Tri « date d'ajout » : l'ordre reçu.
    expect(shown(container), ['Zaz', 'Émilie', 'elle', 'Fou']);
    container.read(librarySortProvider.notifier).setSort(LibrarySort.titleAz);
    expect(shown(container), ['elle', 'Émilie', 'Fou', 'Zaz']);
    container.read(librarySortProvider.notifier).setSort(LibrarySort.artistAz);
    expect(shown(container), ['Zaz', 'elle', 'Fou', 'Émilie']);
  });

  test('filter and search combine, and a short library ignores the search', () async {
    final List<Track> library = [
      for (int i = 0; i < 12; i++) fakeTrack(id: 't$i', title: 'Morceau $i'),
      fakeTrack(id: 'x', title: 'Été').copyWith(enrichmentStatus: EnrichmentStatus.enrichedAutoItunes),
    ];
    final ProviderContainer container = await containerWith(library);
    container.listen(librarySearchQueryProvider, (_, __) {});

    container.read(librarySearchQueryProvider.notifier).set('ete');
    expect(shown(container), ['Été']);
    container.read(libraryFilterProvider.notifier).toggleCategory(LibraryCategory.toEnrich);
    expect(shown(container), isEmpty);

    final ProviderContainer short = await containerWith(library.sublist(0, 3));
    short.listen(librarySearchQueryProvider, (_, __) {});
    short.read(librarySearchQueryProvider.notifier).set('zzz');
    expect(shown(short), ['Morceau 0', 'Morceau 1', 'Morceau 2']);
  });

  test('counts cover the whole library', () async {
    final ProviderContainer container = await containerWith([
      fakeTrack(id: '1'),
      fakeTrack(id: '2').copyWith(enrichmentStatus: EnrichmentStatus.enrichedAutoItunes),
      fakeTrack(id: '3').copyWith(requiresUserReview: true),
    ]);
    container.listen(libraryCountsProvider, (_, __) {});

    final LibraryCounts counts = container.read(libraryCountsProvider);
    expect(counts.categories, {LibraryCategory.toRename: 1, LibraryCategory.toEnrich: 1, LibraryCategory.done: 1});
    expect(counts.statuses, {EnrichmentStatus.pending: 2, EnrichmentStatus.enrichedAutoItunes: 1});
  });

  test('duplicates come from the same list, the oldest first', () async {
    final ProviderContainer container = await containerWith([
      // Les plus récents d'abord, comme `libraryTracksProvider`.
      fakeTrack(id: 'd', title: 'song').copyWith(createdAt: DateTime(2026, 4)),
      fakeTrack(id: 'c', title: 'Autre').copyWith(createdAt: DateTime(2026, 3)),
      fakeTrack(id: 'b', title: 'autre').copyWith(createdAt: DateTime(2026, 2)),
      fakeTrack(id: 'a', title: 'Song').copyWith(createdAt: DateTime(2026, 1)),
    ]);
    container.listen(duplicateTrackGroupsProvider, (_, __) {});

    final groups = container.read(duplicateTrackGroupsProvider).requireValue;
    expect(groups.map((g) => g.title), ['Song', 'autre']);
    expect(groups.map((g) => g.tracks.map((t) => t.id).join()), ['ad', 'bc']);
  });

  test('a write reads the tracks once, duplicates included', () async {
    final _CountSelects counter = _CountSelects();
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(counter));
    final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(db.close);
    addTearDown(container.dispose);
    container.listen(libraryShownTracksProvider, (_, __) {});
    container.listen(duplicateTrackGroupsProvider, (_, __) {});
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));
    await settle();

    counter.selects = 0;
    await db.into(db.tracks).insert(TracksCompanion.insert(
        id: 't', title: 'T', album: '', artists: const ['A'], durationSeconds: 1, filePath: '/m/t.mp3'));
    await settle();

    expect(counter.selects, 1);
  });
}
