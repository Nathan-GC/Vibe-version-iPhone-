import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';

void main() {
  late AppDatabase db;
  late DriftPlaylistRepository repo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DriftPlaylistRepository(db);
    for (final String id in ['a', 'b']) {
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: id, title: id));
    }
  });

  tearDown(() => db.close());

  Future<Playlist> read(String id) => (db.select(db.playlists)..where((p) => p.id.equals(id))).getSingle();

  test('a new playlist has the neon animation and rain on', () async {
    final Playlist a = await read('a');
    expect(a.windowAnimation, WindowAnimation.neon);
    expect(a.windowRain, isTrue);
  });

  test('updateWindowAnimation writes only the animation column of that playlist', () async {
    final Playlist before = await read('a');
    final Playlist other = await read('b');

    await repo.updateWindowAnimation('a', WindowAnimation.nightCity);

    // toJson : l'égalité de Drift compare les listes par identité.
    expect((await read('a')).toJson(), before.copyWith(windowAnimation: WindowAnimation.nightCity).toJson());
    expect((await read('b')).toJson(), other.toJson());
  });

  test('updateWindowRain writes only the rain column of that playlist', () async {
    final Playlist before = await read('a');
    final Playlist other = await read('b');

    await repo.updateWindowRain('a', false);

    expect((await read('a')).toJson(), before.copyWith(windowRain: false).toJson());
    expect((await read('b')).toJson(), other.toJson());
  });

  test('updateWindowBackgroundImagePath writes and clears only the window image column', () async {
    await db.update(db.playlists).write(const PlaylistsCompanion(customBackgroundImagePath: Value('/c.jpg')));

    await repo.updateWindowBackgroundImagePath('a', '/m/window_backgrounds/a_1.jpg');
    expect((await read('a')).windowBackgroundImagePath, '/m/window_backgrounds/a_1.jpg');
    expect((await read('a')).customBackgroundImagePath, '/c.jpg');
    expect((await read('a')).vibeStyle, VibePreset.newOled);

    await repo.updateWindowBackgroundImagePath('a', '');
    expect((await read('a')).windowBackgroundImagePath, '');
    expect((await read('a')).customBackgroundImagePath, '/c.jpg');
  });
}
