import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/identity/track_search.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/domain/search_result.dart';

import 'fake_itunes.dart';

/// Les lectures de `tracks`, et le nombre de lignes complètes rendues.
class _Statements extends QueryInterceptor {
  final List<String> onTracks = [];
  int loaded = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) async {
    final List<Map<String, Object?>> rows = await executor.runSelect(statement, args);
    if (statement.contains('FROM "tracks"')) {
      onTracks.add(statement);
      if (statement.contains('*')) loaded = rows.length;
    }
    return rows;
  }
}

void main() {
  late AppDatabase db;
  late SearchRepository repository;
  late _Statements statements;

  setUp(() {
    statements = _Statements();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(statements));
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

  test('same tracks in the same order as reading the whole table', () async {
    // Rangés dans la base dans un ordre qui n'est pas celui des identifiants.
    await track('z', 'Nova dernier', ['A']);
    await track('a', 'Premier', ['Nova Twins']);
    await track('m', 'Nova express', ['B']);
    await track('b', 'Rien', ['C']);
    await track('c', 'Été', ['D', 'Nova']);
    await (db.delete(db.tracks)..where((t) => t.id.equals('z'))).go();
    await (db.delete(db.trackArtists)..where((t) => t.trackId.equals('z'))).go();
    await track('z', 'Nova dernier', ['A']);

    final List<Track> all = await db.select(db.tracks).get();
    bool matches(Track t, {bool artists = true}) =>
        trackMatchesSearch(title: t.title, artists: artists ? t.artists : const [], query: 'nova');
    final List<Track> before = [
      ...all.where((t) => matches(t, artists: false)),
      ...all.where((t) => !matches(t, artists: false) && matches(t)),
    ];

    final List<SearchResult> results = await repository.searchLocal('nova');

    // Titres complets, comparés par leur texte : Drift compare les listes par référence.
    expect([for (final r in results.whereType<TrackSearchResult>()) '${r.track}'], [for (final t in before) '$t']);
    expect(titles(results), ['Nova express', 'Nova dernier', 'Premier', 'Été']);
  });

  test('reads three columns, then only the tracks it keeps', () async {
    for (int i = 0; i < 2000; i++) {
      await track('t$i', i < 1200 ? 'Nova $i' : 'Autre $i', ['A']);
    }
    statements.onTracks.clear();

    expect(titles(await repository.searchLocal('nova')), hasLength(1200));
    // Aucune lecture de toute la table avec toutes ses colonnes.
    expect(statements.onTracks.where((s) => !s.contains('WHERE') && s.contains('*')), isEmpty);

    statements.onTracks.clear();
    final List<SearchResult> first = await repository.searchLocal('nova', maxTracks: 3);
    expect(titles(first), ['Nova 0', 'Nova 1', 'Nova 2']);
    expect(statements.loaded, 3);
  });

  test('one artist line for all the spellings of a name', () async {
    await track('1', 'a', ['ABBA']);
    await track('2', 'b', ['Abba']);

    final List<SearchResult> results = await repository.search('abba');

    expect(results.whereType<ArtistSearchResult>(), hasLength(1));
  });
}
