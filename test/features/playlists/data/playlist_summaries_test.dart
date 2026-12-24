import 'dart:math';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/local_cover_image.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/playlists/domain/playlist_editor_entry.dart';
import 'package:playlist_app/features/playlists/domain/playlist_summary.dart';

/// Copie exacte de ce que les cartes calculaient avant à partir de toutes les
/// lignes d'une playlist (`playlistSummaryLabel` et `_CompositeFallback`) : la
/// lecture groupée doit donner la même chose.
PlaylistSummary _oldSummary(List<PlaylistEditorEntry> entries) {
  final Map<String, String> coverOfAlbum = {};
  for (final PlaylistEditorEntry(:track, :hidden) in entries) {
    final String path = track?.coverArtPath ?? '';
    if (hidden || path.isEmpty || isRemoteCoverPath(path) || coverOfAlbum.containsValue(path)) continue;
    final String album = track!.album.trim().toLowerCase();
    coverOfAlbum.putIfAbsent(album.isEmpty ? path : album, () => path);
    if (coverOfAlbum.length == 4) break;
  }
  return PlaylistSummary(
    visible: entries.where((e) => !e.isMissing && !e.hidden).length,
    missing: entries.where((e) => e.isMissing).length,
    covers: coverOfAlbum.values.toList(),
  );
}

class _CountSelects extends QueryInterceptor {
  int selects = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    selects++;
    return executor.runSelect(statement, args);
  }
}

void main() {
  late AppDatabase db;
  late DriftPlaylistRepository playlists;
  late _CountSelects counter;

  setUp(() {
    counter = _CountSelects();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(counter));
    playlists = DriftPlaylistRepository(db);
  });
  tearDown(() => db.close());

  Future<void> playlist(String id) => db.into(db.playlists).insert(PlaylistsCompanion.insert(id: id, title: id));

  Future<void> track(String id, {String album = '', String cover = ''}) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            id: id,
            title: id,
            album: album,
            artists: const ['A'],
            durationSeconds: 100,
            filePath: '/m/$id.mp3',
            coverArtPath: Value(cover),
          ));

  Future<void> entry(String playlistId, String trackId, int position, {bool hidden = false}) =>
      db.into(db.playlistTracks).insert(PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            trackId: trackId,
            position: position,
            hidden: Value(hidden),
          ));

  Future<void> missing(String playlistId, int position) => db.into(db.playlistMissingTracks).insert(
        PlaylistMissingTracksCompanion.insert(
          playlistId: playlistId,
          position: position,
          title: 'absent $position',
          artist: 'A',
          sanitizedKey: 'k$position',
          matchKey: 'm$position',
        ),
      );

  /// Une playlist faite de couples (album, pochette), dans cet ordre.
  Future<void> albums(String playlistId, List<(String, String)> rows, {Set<int> hidden = const {}}) async {
    await playlist(playlistId);
    for (int i = 0; i < rows.length; i++) {
      await track('$playlistId-$i', album: rows[i].$1, cover: rows[i].$2);
      await entry(playlistId, '$playlistId-$i', i, hidden: hidden.contains(i));
    }
  }

  Future<void> expectSameAsBefore(Iterable<String> ids) async {
    final Map<String, PlaylistSummary> summaries = await playlists.watchSummaries().first;
    for (final String id in ids) {
      expect(
        summaries[id] ?? PlaylistSummary.empty,
        _oldSummary(await playlists.watchEditorEntries(id).first),
        reason: id,
      );
    }
  }

  test('same counts and covers as before on a varied library', () async {
    await playlist('empty');
    await playlist('only-missing');
    await missing('only-missing', 0);
    await missing('only-missing', 1);
    await albums('hidden', [('A', '/c/1.jpg'), ('B', '/c/2.jpg'), ('C', '/c/3.jpg')], hidden: {0});
    await albums('all-hidden', [('A', '/c/1.jpg')], hidden: {0});
    await albums('remote', [('A', 'http://x/a.jpg'), ('B', 'https://x/b.jpg'), ('C', 'HTTP://x/c.jpg'), ('D', '')]);
    await albums('spelling', [
      ('The Wall', '/c/1.jpg'),
      ('the wall ', '/c/2.jpg'),
      ('\tTHE WALL\n', '/c/3.jpg'),
      ('Été', '/c/4.jpg'),
      ('été', '/c/5.jpg'),
      ('Animals', '/c/6.jpg'),
      ('Meddle', '/c/7.jpg'),
      ('More', '/c/8.jpg'),
    ]);
    await albums('no-album', [('', '/c/1.jpg'), ('  ', '/c/1.jpg'), ('\t', '/c/2.jpg'), ('', '/c/3.jpg')]);
    // Le premier titre de B porte la pochette de A : B reste à prendre, plus loin.
    await albums('shared-path', [
      ('A', '/c/1.jpg'),
      ('B', '/c/1.jpg'),
      ('B', '/c/2.jpg'),
      ('C', '/c/3.jpg'),
      ('D', '/c/4.jpg'),
      ('E', '/c/5.jpg'),
    ]);
    // Seize écritures d'un même album pour Dart, que SQLite croit différentes.
    await albums('many-spellings', [
      for (int i = 0; i < 16; i++)
        ([for (int bit = 0; bit < 4; bit++) i & (1 << bit) == 0 ? 'é' : 'É'].join(), '/s/$i.jpg'),
      ('B', '/s/b.jpg'),
      ('C', '/s/c.jpg'),
      ('D', '/s/d.jpg'),
    ]);
    // Une ligne grisée au milieu ne change rien aux pochettes.
    await missing('spelling', 100);
    await missing('hidden', 101);

    final List<String> ids = [for (final Playlist p in await db.select(db.playlists).get()) p.id];
    await expectSameAsBefore(ids);
    final Map<String, PlaylistSummary> summaries = await playlists.watchSummaries().first;
    expect(summaries['shared-path']!.covers, ['/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg']);
    expect(summaries['many-spellings']!.covers, ['/s/0.jpg', '/s/b.jpg', '/s/c.jpg', '/s/d.jpg']);
    expect(summaries['empty'], isNull);
  });

  test('same counts and covers as before on random libraries', () async {
    const List<String> names = ['A', 'a ', 'B', 'b\t', 'Été', 'ÉTÉ', '', ' ', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'];
    final Random random = Random(19);
    final List<String> paths = ['', 'http://x/a', 'https://x/b', for (int i = 0; i < 6; i++) '/c/$i.jpg'];
    for (int i = 0; i < 150; i++) {
      // Beaucoup de fichiers partagés entre albums : le cas difficile.
      final String cover = random.nextInt(4) > 0 ? paths[random.nextInt(paths.length)] : '/own/$i.jpg';
      await track('t$i', album: names[random.nextInt(names.length)], cover: cover);
    }
    final List<String> ids = [];
    for (int p = 0; p < 80; p++) {
      final String id = 'p$p';
      ids.add(id);
      await playlist(id);
      final List<int> picked = List.generate(150, (i) => i)..shuffle(random);
      int position = 0;
      for (final int i in picked.take(random.nextInt(40))) {
        if (random.nextInt(8) == 0) await missing(id, position++);
        await entry(id, 't$i', position++, hidden: random.nextInt(5) == 0);
      }
    }

    await expectSameAsBefore(ids);
  });

  test('one grouped read for all the playlists instead of two per playlist', () async {
    for (int p = 0; p < 30; p++) {
      await albums('p$p', [('A$p', '/c/a$p.jpg'), ('B$p', '/c/b$p.jpg')]);
    }

    counter.selects = 0;
    for (int p = 0; p < 30; p++) {
      await playlists.watchEditorEntries('p$p').first;
    }
    expect(counter.selects, 60);

    counter.selects = 0;
    await playlists.watchSummaries().first;
    expect(counter.selects, 3);
  });

  test('follows the entries, the missing titles and the tracks', () async {
    await albums('p', [('A', '/c/1.jpg')]);
    final List<PlaylistSummary?> seen = [];
    final subscription = playlists.watchSummaries().listen((all) => seen.add(all['p']));
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));
    await settle();

    await missing('p', 5);
    await settle();
    await (db.update(db.playlistTracks)).write(const PlaylistTracksCompanion(hidden: Value(true)));
    await settle();
    await (db.update(db.playlistTracks)).write(const PlaylistTracksCompanion(hidden: Value(false)));
    await (db.update(db.tracks)).write(const TracksCompanion(coverArtPath: Value('/c/new.jpg')));
    await settle();

    expect(seen.first, const PlaylistSummary(visible: 1, covers: ['/c/1.jpg']));
    expect(seen, contains(const PlaylistSummary(visible: 1, missing: 1, covers: ['/c/1.jpg'])));
    expect(seen, contains(const PlaylistSummary(missing: 1)));
    expect(seen.last, const PlaylistSummary(visible: 1, missing: 1, covers: ['/c/new.jpg']));
    await subscription.cancel();
  });

  test('a card is told only when its own summary changes', () async {
    await albums('p', [('A', '/c/1.jpg')]);
    await albums('other', [('B', '/c/2.jpg')]);
    final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    final List<PlaylistSummary?> told = [];
    container.listen(playlistSummary('p'), (_, next) => told.add(next), fireImmediately: true);
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));
    await settle();
    expect(told, [
      null,
      const PlaylistSummary(visible: 1, covers: ['/c/1.jpg'])
    ]);

    await (db.delete(db.playlistTracks)..where((t) => t.playlistId.equals('other'))).go();
    await settle();
    expect(told, hasLength(2));

    await (db.delete(db.playlistTracks)..where((t) => t.playlistId.equals('p'))).go();
    await settle();
    expect(told.last, PlaylistSummary.empty);
  });
}
