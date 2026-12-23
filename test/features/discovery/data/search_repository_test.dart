import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/domain/search_result.dart';

import 'fake_itunes.dart';

void main() {
  late AppDatabase db;
  late SearchRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = SearchRepository(db, MetadataApiClient(dio: FakeItunes().dio));
  });
  tearDown(() => db.close());

  Future<void> track(String id, String title, List<String> artists) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
        id: id, title: title, album: '', artists: artists, durationSeconds: 100, filePath: '/m/$id.mp3'));
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: id, artistName: artists[i], position: i));
    }
  }

  Iterable<String> titles(List<SearchResult> results) =>
      results.whereType<TrackSearchResult>().map((r) => r.track.title);

  test('ignores accents for tracks, artists and playlists', () async {
    await track('1', 'Halo', ['Beyoncé']);
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Tout Beyoncé'));

    final List<SearchResult> results = await repository.search('beyonce');

    expect(titles(results), ['Halo']);
    expect(results.whereType<ArtistSearchResult>().map((r) => r.artistName), ['Beyoncé']);
    expect(results.whereType<PlaylistSearchResult>().map((r) => r.playlist.title), ['Tout Beyoncé']);
  });

  test('title matches come before artist matches', () async {
    await track('1', 'Autre', ['Nova']);
    await track('2', 'Nova express', ['Quelqu\'un']);

    expect(titles(await repository.search('nova')), ['Nova express', 'Autre']);
  });

  test('a single spelling is shown as stored', () async {
    await track('1', 'a', ['Christine and the Queens']);

    final List<SearchResult> results = await repository.search('queens');

    expect(results.whereType<ArtistSearchResult>().single.artistName, 'Christine and the Queens');
  });

  test('one artist line for all the spellings of a name', () async {
    await track('1', 'a', ['ABBA']);
    await track('2', 'b', ['Abba']);

    final List<SearchResult> results = await repository.search('abba');

    expect(results.whereType<ArtistSearchResult>(), hasLength(1));
  });
}
