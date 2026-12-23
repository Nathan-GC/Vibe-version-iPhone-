import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/purge/orphan_detector_service.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/domain/search_result.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';

import '../../discovery/data/fake_itunes.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'mine', title: 'Queen mix'));
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: 'artist-1',
          title: 'Queen',
          artistKey: const Value('queen'),
          sourceManifestId: const Value('shared'),
        ));
  });

  tearDown(() => db.close());

  test('playlistsProvider hides artist playlists, allPlaylistsProvider keeps them', () async {
    final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    final ProviderSubscription<AsyncValue<List<Playlist>>> ordinary = container.listen(playlistsProvider, (_, __) {});
    final ProviderSubscription<AsyncValue<List<Playlist>>> every = container.listen(allPlaylistsProvider, (_, __) {});
    await pumpEventQueue();

    expect(ordinary.read().requireValue.map((p) => p.id), ['mine']);
    expect(every.read().requireValue.map((p) => p.id), ['mine', 'artist-1']);
  });

  test('search does not list artist playlists', () async {
    final List<SearchResult> results =
        await SearchRepository(db, MetadataApiClient(dio: FakeItunes().dio)).search('Queen');

    expect(results.whereType<PlaylistSearchResult>().map((r) => r.playlist.id), ['mine']);
  });

  test('a JSON import never targets an artist playlist, by id nor by source', () async {
    final DriftPlaylistRepository repository = DriftPlaylistRepository(db);

    expect(await repository.findImportTarget('artist-1'), isNull);
    expect(await repository.findImportTarget('shared'), isNull);
    expect((await repository.findImportTarget('mine'))?.id, 'mine');
  });

  test('a file only listed by an artist playlist is still an orphan', () async {
    for (final String id in ['alone', 'kept']) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
            id: id,
            title: id,
            album: '',
            artists: const ['Queen'],
            durationSeconds: 1,
            filePath: '/none/$id.mp3',
          ));
      await db
          .into(db.playlistTracks)
          .insert(PlaylistTracksCompanion.insert(playlistId: 'artist-1', trackId: id, position: 0));
    }
    await db
        .into(db.playlistTracks)
        .insert(PlaylistTracksCompanion.insert(playlistId: 'mine', trackId: 'kept', position: 0));

    final orphans = await OrphanDetectorService(db).findOrphans();

    expect(orphans.map((o) => o.track.id), ['alone']);
  });
}
