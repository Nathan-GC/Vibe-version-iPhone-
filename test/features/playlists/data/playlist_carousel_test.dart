import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';

void main() {
  late AppDatabase db;
  late DriftPlaylistRepository repo;

  Future<void> insert(String id, {String? artistKey}) => db
      .into(db.playlists)
      .insert(PlaylistsCompanion.insert(id: id, title: id, artistKey: Value(artistKey)));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = DriftPlaylistRepository(db);
    // Ordre de création : all-imported, a, b, c.
    for (final String id in [kAllImportedPlaylistId, 'a', 'b', 'c']) {
      await insert(id);
    }
  });

  tearDown(() => db.close());

  test('updateWindowBackgroundImagePath writes and clears only the window image column', () async {
    await db.update(db.playlists).write(const PlaylistsCompanion(customBackgroundImagePath: Value('/c.jpg')));

    await repo.updateWindowBackgroundImagePath('a', '/m/window_backgrounds/a_1.jpg');
    final Playlist a = await (db.select(db.playlists)..where((p) => p.id.equals('a'))).getSingle();
    expect(a.windowBackgroundImagePath, '/m/window_backgrounds/a_1.jpg');
    expect(a.customBackgroundImagePath, '/c.jpg');
    expect(a.vibeStyle, VibePreset.newOled);

    await repo.updateWindowBackgroundImagePath('a', '');
    final Playlist cleared = await (db.select(db.playlists)..where((p) => p.id.equals('a'))).getSingle();
    expect(cleared.windowBackgroundImagePath, '');
    expect(cleared.customBackgroundImagePath, '/c.jpg');
  });

  Future<List<String>> carouselIds() async => (await repo.watchCarousel().first).map((p) => p.id).toList();

  Future<Map<String, int>> positions([String carouselId = kMyPlaylistsCarouselId]) async => {
        for (final CarouselItem item
            in await (db.select(db.carouselItems)..where((i) => i.carouselId.equals(carouselId))).get())
          item.playlistId: item.position,
      };

  Future<void> addItem(String carouselId, String playlistId, int position) => db.into(db.carouselItems).insert(
      CarouselItemsCompanion.insert(carouselId: carouselId, playlistId: playlistId, position: position));

  test('a new database has the "Mes playlists" carousel', () async {
    final Carousel carousel = await db.select(db.carousels).getSingle();
    expect(carousel.id, kMyPlaylistsCarouselId);
    expect(carousel.kind, CarouselKind.playlists);
    expect(carousel.title, 'Mes playlists');
    expect(carousel.position, 0);
  });

  test('carousel includes all-imported and keeps creation order when never ordered', () async {
    expect(await carouselIds(), [kAllImportedPlaylistId, 'a', 'b', 'c']);
  });

  test('never ordered system playlists lead, "Titres likés" first even when created last', () async {
    await repo.ensureLikedPlaylist();

    expect(await carouselIds(), [kLikedPlaylistId, kAllImportedPlaylistId, 'a', 'b', 'c']);
  });

  test('once the carousel is ordered, a new playlist shows at the end and a new "Titres likés" at the head',
      () async {
    await repo.reorderCarousel(['c', 'a']);
    final Playlist created = await repo.createEmpty(title: 'd', vibeStyle: VibePreset.newOled);
    expect(await carouselIds(), [kAllImportedPlaylistId, 'c', 'b', 'a', created.id]);

    await repo.ensureLikedPlaylist();
    expect(await carouselIds(), [kLikedPlaylistId, kAllImportedPlaylistId, 'c', 'b', 'a', created.id]);
  });

  test('reorderCarousel fills the slots of the given ids and writes every position', () async {
    await repo.reorderCarousel(['c', 'a']);
    expect(await carouselIds(), [kAllImportedPlaylistId, 'c', 'b', 'a']);
    expect(await positions(), {kAllImportedPlaylistId: 0, 'c': 1, 'b': 2, 'a': 3});

    await repo.reorderCarousel(['b', 'a', 'c']);
    expect(await carouselIds(), [kAllImportedPlaylistId, 'b', 'a', 'c']);
  });

  test('reordering one family leaves the relative order of the others untouched', () async {
    await db.into(db.playlists).insert(
        PlaylistsCompanion.insert(id: 'x', title: 'x', sourceManifestId: const Value('m1')));
    await db.into(db.playlists).insert(
        PlaylistsCompanion.insert(id: 'y', title: 'y', sourceManifestId: const Value('m2')));
    await repo.reorderCarousel(['y', 'x']);

    // Famille « créées » seule : importées et système ne bougent pas.
    await repo.reorderCarousel(['c', 'b', 'a', 'unknown']);

    expect(await carouselIds(), [kAllImportedPlaylistId, 'c', 'b', 'a', 'y', 'x']);
    expect((await positions()).keys, isNot(contains('unknown')));
  });

  test('a playlist only in another carousel is left out; one in none, or only in a vanished one, is shown', () async {
    await db.into(db.carousels).insert(
        CarouselsCompanion.insert(id: 'other', kind: CarouselKind.playlists, title: 'Autre', position: 1));
    await addItem('other', 'a', 0);
    await addItem('other', 'b', 1);
    await addItem(kMyPlaylistsCarouselId, 'b', 0);
    await addItem('vanished', 'c', 0);

    expect(await carouselIds(), [kAllImportedPlaylistId, 'b', 'c']);
  });

  test('an artist playlist never shows in the carousel, even if linked to it', () async {
    await insert('artist-x', artistKey: 'x');
    await insert('artist-y', artistKey: 'y');
    await addItem(kMyPlaylistsCarouselId, 'artist-y', 0);

    expect(await carouselIds(), [kAllImportedPlaylistId, 'a', 'b', 'c']);
  });

  test('deletePlaylist removes it from every carousel', () async {
    await repo.reorderCarousel(['c', 'b', 'a']);
    await addItem('other', 'b', 0);

    await repo.deletePlaylist('b');

    expect((await positions()).keys, isNot(contains('b')));
    expect(await positions('other'), isEmpty);
    expect(await carouselIds(), [kAllImportedPlaylistId, 'c', 'a']);
  });

  test('watchCarousel emits again when the order changes', () async {
    final Future<void> expectation = expectLater(
      repo.watchCarousel().map((list) => list.map((p) => p.id).join(',')),
      emitsInOrder(['$kAllImportedPlaylistId,a,b,c', '$kAllImportedPlaylistId,c,b,a']),
    );
    await pumpEventQueue();
    await repo.reorderCarousel(['c', 'b', 'a']);
    await expectation;
  });

  test('watchAll (vertical list) is unchanged by carousel ordering', () async {
    await repo.reorderCarousel(['c', 'b', 'a']);
    final List<String> all = (await repo.watchAll().first).map((p) => p.id).toList();
    expect(all, [kAllImportedPlaylistId, 'a', 'b', 'c']);
  });
}
