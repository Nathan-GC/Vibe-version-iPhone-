import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/carousels/data/carousel_providers.dart';
import 'package:playlist_app/features/carousels/data/carousel_repository.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';

void main() {
  late AppDatabase db;
  late CarouselRepository repo;
  late DriftPlaylistRepository playlists;

  const String mine = kMyPlaylistsCarouselId;

  Future<void> insert(String id, {String? artistKey}) =>
      db.into(db.playlists).insert(PlaylistsCompanion.insert(id: id, title: id, artistKey: Value(artistKey)));

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = CarouselRepository(db);
    playlists = DriftPlaylistRepository(db);
    // Ordre de création : all-imported, a, b, c.
    for (final String id in [kAllImportedPlaylistId, 'a', 'b', 'c']) {
      await insert(id);
    }
  });

  tearDown(() => db.close());

  Future<List<String>> ids([String carouselId = mine]) async =>
      (await repo.watchPlaylists(carouselId).first).map((p) => p.id).toList();

  Future<Map<String, int>> positions([String carouselId = mine]) async => {
        for (final CarouselItem item
            in await (db.select(db.carouselItems)..where((i) => i.carouselId.equals(carouselId))).get())
          item.playlistId: item.position,
      };

  Future<void> addItem(String carouselId, String playlistId, int position) => db
      .into(db.carouselItems)
      .insert(CarouselItemsCompanion.insert(carouselId: carouselId, playlistId: playlistId, position: position));

  Future<void> addCarousel(String id, {CarouselKind kind = CarouselKind.playlists, int position = 1}) =>
      db.into(db.carousels).insert(CarouselsCompanion.insert(id: id, kind: kind, title: id, position: position));

  Future<List<String>> titles(CarouselKind kind) async =>
      (await repo.watchCarousels(kind).first).map((c) => c.title).toList();

  group('« Mes playlists »', () {
    test('a new database has the "Mes playlists" carousel', () async {
      final Carousel carousel = await db.select(db.carousels).getSingle();
      expect(carousel.id, mine);
      expect(carousel.kind, CarouselKind.playlists);
      expect(carousel.title, 'Mes playlists');
      expect(carousel.position, 0);
    });

    test('carousel includes all-imported and keeps creation order when never ordered', () async {
      expect(await ids(), [kAllImportedPlaylistId, 'a', 'b', 'c']);
    });

    test('never ordered system playlists lead, "Titres likés" first even when created last', () async {
      await playlists.ensureLikedPlaylist();

      expect(await ids(), [kLikedPlaylistId, kAllImportedPlaylistId, 'a', 'b', 'c']);
    });

    test('once the carousel is ordered, a new playlist shows at the end and a new "Titres likés" at the head',
        () async {
      await repo.reorder(mine, ['c', 'a']);
      final Playlist created = await playlists.createEmpty(title: 'd', vibeStyle: VibePreset.newOled);
      expect(await ids(), [kAllImportedPlaylistId, 'c', 'b', 'a', created.id]);

      await playlists.ensureLikedPlaylist();
      expect(await ids(), [kLikedPlaylistId, kAllImportedPlaylistId, 'c', 'b', 'a', created.id]);
    });

    test('reorder fills the slots of the given ids and writes every position', () async {
      await repo.reorder(mine, ['c', 'a']);
      expect(await ids(), [kAllImportedPlaylistId, 'c', 'b', 'a']);
      expect(await positions(), {kAllImportedPlaylistId: 0, 'c': 1, 'b': 2, 'a': 3});

      await repo.reorder(mine, ['b', 'a', 'c']);
      expect(await ids(), [kAllImportedPlaylistId, 'b', 'a', 'c']);
    });

    test('reordering one family leaves the relative order of the others untouched', () async {
      await db
          .into(db.playlists)
          .insert(PlaylistsCompanion.insert(id: 'x', title: 'x', sourceManifestId: const Value('m1')));
      await db
          .into(db.playlists)
          .insert(PlaylistsCompanion.insert(id: 'y', title: 'y', sourceManifestId: const Value('m2')));
      await repo.reorder(mine, ['y', 'x']);

      // Famille « créées » seule : importées et système ne bougent pas.
      await repo.reorder(mine, ['c', 'b', 'a', 'unknown']);

      expect(await ids(), [kAllImportedPlaylistId, 'c', 'b', 'a', 'y', 'x']);
      expect((await positions()).keys, isNot(contains('unknown')));
    });

    test('a playlist only in another carousel is left out; one in none, or only in a vanished one, is shown', () async {
      await addCarousel('other');
      await addItem('other', 'a', 0);
      await addItem('other', 'b', 1);
      await addItem(mine, 'b', 0);
      await addItem('vanished', 'c', 0);

      expect(await ids(), [kAllImportedPlaylistId, 'b', 'c']);
    });

    test('an artist playlist never shows in the carousel, even if linked to it', () async {
      await insert('artist-x', artistKey: 'x');
      await insert('artist-y', artistKey: 'y');
      await addItem(mine, 'artist-y', 0);

      expect(await ids(), [kAllImportedPlaylistId, 'a', 'b', 'c']);
    });

    test('deletePlaylist removes it from every carousel', () async {
      await repo.reorder(mine, ['c', 'b', 'a']);
      await addItem('other', 'b', 0);

      await playlists.deletePlaylist('b');

      expect((await positions()).keys, isNot(contains('b')));
      expect(await positions('other'), isEmpty);
      expect(await ids(), [kAllImportedPlaylistId, 'c', 'a']);
    });

    test('watchPlaylists emits again when the order changes', () async {
      final Future<void> expectation = expectLater(
        repo.watchPlaylists(mine).map((list) => list.map((p) => p.id).join(',')),
        emitsInOrder(['$kAllImportedPlaylistId,a,b,c', '$kAllImportedPlaylistId,c,b,a']),
      );
      await pumpEventQueue();
      await repo.reorder(mine, ['c', 'b', 'a']);
      await expectation;
    });

    test('watchAll (vertical list) is unchanged by carousel ordering', () async {
      await repo.reorder(mine, ['c', 'b', 'a']);
      final List<String> all = (await playlists.watchAll().first).map((p) => p.id).toList();
      expect(all, [kAllImportedPlaylistId, 'a', 'b', 'c']);
    });
  });

  group('carousels', () {
    test('create trims the title and appends it after the carousels of its kind only', () async {
      await repo.create(kind: CarouselKind.artists, title: 'Rock');
      final Carousel second = await repo.create(kind: CarouselKind.playlists, title: '  Sport  ');
      await repo.create(kind: CarouselKind.artists, title: 'Jazz');

      expect(second.title, 'Sport');
      expect(second.position, 1);
      expect(await titles(CarouselKind.playlists), ['Mes playlists', 'Sport']);
      expect(await titles(CarouselKind.artists), ['Rock', 'Jazz']);
      expect((await repo.watchCarousels(CarouselKind.artists).first).map((c) => c.position), [0, 1]);
    });

    test('carousels created in the same millisecond get distinct ids', () async {
      final List<Carousel> created = await Future.wait([
        for (int i = 0; i < 20; i++) repo.create(kind: CarouselKind.playlists, title: '$i'),
      ]);

      expect(created.map((c) => c.id).toSet(), hasLength(20));
    });

    test('rename trims, ignores a blank title and also renames "Mes playlists"', () async {
      await repo.rename(mine, '  Favoris ');
      expect(await titles(CarouselKind.playlists), ['Favoris']);

      await repo.rename(mine, '   ');
      expect(await titles(CarouselKind.playlists), ['Favoris']);
    });

    test('move swaps with the neighbour of the same kind and does nothing at the edges', () async {
      await repo.create(kind: CarouselKind.artists, title: 'Rock');
      final Carousel sport = await repo.create(kind: CarouselKind.playlists, title: 'Sport');

      await repo.move(sport.id, up: true);
      expect(await titles(CarouselKind.playlists), ['Sport', 'Mes playlists']);
      expect(await titles(CarouselKind.artists), ['Rock']);

      await repo.move(sport.id, up: true);
      await repo.move(mine, up: false);
      expect(await titles(CarouselKind.playlists), ['Sport', 'Mes playlists']);

      await repo.move(mine, up: true);
      expect(await titles(CarouselKind.playlists), ['Mes playlists', 'Sport']);
    });

    test('delete removes the carousel and its items, never a playlist', () async {
      final Carousel sport = await repo.create(kind: CarouselKind.playlists, title: 'Sport');
      await repo.add(sport.id, 'a');
      await repo.remove(mine, 'a');
      expect(await ids(), isNot(contains('a')));

      await repo.delete(sport.id);

      expect(await titles(CarouselKind.playlists), ['Mes playlists']);
      expect(await positions(sport.id), isEmpty);
      expect(await db.select(db.playlists).get(), hasLength(4));
      expect(await ids(), contains('a'));
    });

    test('"Mes playlists" cannot be deleted', () async {
      await repo.reorder(mine, ['c', 'b', 'a']);

      await repo.delete(mine);

      expect(await titles(CarouselKind.playlists), ['Mes playlists']);
      expect(await positions(), hasLength(4));
    });
  });

  group('content of a carousel', () {
    late String sport;

    setUp(() async => sport = (await repo.create(kind: CarouselKind.playlists, title: 'Sport')).id);

    test('add appends at the end and ignores a playlist already there', () async {
      await repo.add(sport, 'b');
      await repo.add(sport, 'a');
      await repo.add(sport, 'b');

      expect(await ids(sport), ['b', 'a']);
    });

    test('adding a playlist shown by default in "Mes playlists" keeps it there, at the same place', () async {
      await repo.add(sport, 'b');

      expect(await ids(), [kAllImportedPlaylistId, 'a', 'b', 'c']);
      expect(await positions(), {kAllImportedPlaylistId: 0, 'a': 1, 'b': 2, 'c': 3});
      expect(await ids(sport), ['b']);
    });

    test('a playlist removed from "Mes playlists" is not put back by another add', () async {
      await repo.add(sport, 'b');
      await repo.remove(mine, 'b');
      final String other = (await repo.create(kind: CarouselKind.playlists, title: 'Autre')).id;

      await repo.add(other, 'b');

      expect(await ids(), [kAllImportedPlaylistId, 'a', 'c']);
      expect(await ids(other), ['b']);
    });

    test('adding back to "Mes playlists" puts it after the never ordered playlists', () async {
      await repo.add(sport, 'a');
      await repo.remove(mine, 'a');
      await insert('d');

      await repo.add(mine, 'a');

      expect(await ids(), [kAllImportedPlaylistId, 'b', 'c', 'd', 'a']);
    });

    test('adding to "Mes playlists" a playlist it already shows by default changes nothing', () async {
      await repo.add(mine, 'a');

      expect(await positions(), isEmpty);
    });

    test('an artist playlist never enters "Mes playlists", and only artists go in an artist carousel', () async {
      await insert('artist-x', artistKey: 'x');
      final String rock = (await repo.create(kind: CarouselKind.artists, title: 'Rock')).id;

      await repo.add(rock, 'artist-x');
      await repo.add(mine, 'artist-x');
      await repo.add(sport, 'artist-x');
      await repo.add(rock, 'a');

      expect(await ids(rock), ['artist-x']);
      expect(await positions(rock), {'artist-x': 0});
      expect(await positions(sport), isEmpty);
      expect(await positions(), isEmpty);
      expect(await ids(), contains('a'));
    });

    test('add ignores an unknown carousel or playlist', () async {
      await repo.add('vanished', 'a');
      await repo.add(sport, 'unknown');

      expect(await db.select(db.carouselItems).get(), isEmpty);
    });

    test('each kind of carousel only shows its own kind of playlist', () async {
      await insert('artist-x', artistKey: 'x');
      await addCarousel('art', kind: CarouselKind.artists, position: 0);
      await addItem('art', 'a', 0);
      await addItem('art', 'artist-x', 1);
      await addItem(sport, 'artist-x', 0);
      await addItem(sport, 'b', 1);

      expect(await ids('art'), ['artist-x']);
      expect(await ids(sport), ['b']);
    });

    test('remove from "Mes playlists" a playlist that is nowhere else leaves it in place', () async {
      await repo.reorder(mine, ['c', 'b', 'a']);

      await repo.remove(mine, 'c');

      expect(await ids(), [kAllImportedPlaylistId, 'c', 'b', 'a']);
      expect(await positions(), containsPair('c', 1));
    });

    test('a playlist removed from its last carousel is shown in "Mes playlists" again', () async {
      await repo.add(sport, 'a');
      await repo.remove(mine, 'a');
      expect(await ids(), [kAllImportedPlaylistId, 'b', 'c']);

      await repo.remove(sport, 'a');

      expect(await ids(sport), isEmpty);
      expect(await ids(), [kAllImportedPlaylistId, 'b', 'c', 'a']);
    });

    test('reorder swaps the slots of the given ids only, ignoring unknown and repeated ones', () async {
      for (final String id in ['a', 'b', 'c']) {
        await repo.add(sport, id);
      }

      await repo.reorder(sport, ['c', 'unknown', 'a', 'c']);

      expect(await ids(sport), ['c', 'b', 'a']);
      expect(await positions(sport), {'c': 0, 'b': 1, 'a': 2});
    });

    test('items left by a vanished carousel are ignored everywhere', () async {
      await addItem('vanished', 'a', 0);

      expect(await ids('vanished'), isEmpty);
      expect(await repo.watchIdsInOtherCarousels(mine).first, isEmpty);
      await repo.remove(mine, 'a');
      await repo.reorder('vanished', ['a']);
      expect(await ids(), contains('a'));
      expect(await positions('vanished'), {'a': 0});
    });

    test('watchIdsInOtherCarousels lists what is also stored elsewhere and follows changes', () async {
      final Future<void> expectation = expectLater(
        repo.watchIdsInOtherCarousels(mine).map((s) => s.join(',')),
        emitsInOrder(['', 'a', '']),
      );
      await pumpEventQueue();
      await repo.add(sport, 'a');
      await pumpEventQueue();
      await repo.delete(sport);
      await expectation;

      expect(await repo.watchIdsInOtherCarousels('any').first, {'a', kAllImportedPlaylistId, 'b', 'c'});
    });

    test('the providers expose carousels, their playlists and the ids stored elsewhere', () async {
      await repo.add(sport, 'a');
      final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      addTearDown(container.dispose);

      Future<T> read<T>(ProviderListenable<AsyncValue<T>> provider) async {
        final Completer<void> completer = Completer<void>();
        final ProviderSubscription<AsyncValue<T>> sub = container.listen(provider, (_, next) {
          if (next.hasValue && !completer.isCompleted) completer.complete();
        }, fireImmediately: true);
        await completer.future;
        final T value = sub.read().requireValue;
        sub.close();
        return value;
      }

      expect((await read(carouselsProvider(CarouselKind.playlists))).map((c) => c.id), [mine, sport]);
      expect((await read(carouselPlaylistsProvider(sport))).map((p) => p.id), ['a']);
      expect(await read(carouselIdsElsewhereProvider(mine)), {'a'});
    });
  });

  test('watchCarousels follows the position order', () async {
    await addCarousel('z', position: 2);
    await addCarousel('y', position: 1);

    expect(await titles(CarouselKind.playlists), ['Mes playlists', 'y', 'z']);
  });
}
