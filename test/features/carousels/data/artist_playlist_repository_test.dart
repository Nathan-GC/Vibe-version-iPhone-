import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm, TableUpdate, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_providers.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_repository.dart';
import 'package:playlist_app/features/carousels/data/carousel_repository.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/domain/playlist_editor_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../discovery/data/fake_itunes.dart';

void main() {
  late AppDatabase db;
  late FakeItunes itunes;
  late ArtistPlaylistRepository repo;
  late DriftPlaylistRepository playlists;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    itunes = FakeItunes();
    repo = ArtistPlaylistRepository(db, itunes.api());
    playlists = DriftPlaylistRepository(db);
  });

  tearDown(() => db.close());

  Future<void> credit(String trackId, List<String> artists) async {
    await (db.delete(db.trackArtists)..where((a) => a.trackId.equals(trackId))).go();
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: trackId, artistName: artists[i], position: i));
    }
    await (db.update(db.tracks)..where((t) => t.id.equals(trackId))).write(TracksCompanion(artists: Value(artists)));
  }

  Future<void> add(
    String id, {
    List<String> artists = const ['Queen'],
    String? title,
    String date = '',
    int year = 0,
    String album = '',
    EnrichmentStatus status = EnrichmentStatus.pending,
  }) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
          id: id,
          title: title ?? id,
          album: album,
          artists: artists,
          durationSeconds: 180,
          filePath: '/music/$id.mp3',
          releaseDate: Value(date),
          releaseYear: Value(year),
          enrichmentStatus: Value(status),
        ));
    await credit(id, artists);
  }

  Future<List<PlaylistTrack>> rows(String playlistId) => (db.select(db.playlistTracks)
        ..where((t) => t.playlistId.equals(playlistId))
        ..orderBy([(t) => OrderingTerm.asc(t.position)]))
      .get();

  Future<List<String>> ids(String playlistId) async => [for (final row in await rows(playlistId)) row.trackId];

  Future<Playlist> row(String playlistId) =>
      (db.select(db.playlists)..where((p) => p.id.equals(playlistId))).getSingle();

  Future<String> dateOf(String trackId) async =>
      (await (db.select(db.tracks)..where((t) => t.id.equals(trackId))).getSingle()).releaseDate;

  Future<void> reorderByHand(String playlistId, List<String> order) async {
    final List<PlaylistEditorEntry> entries = await playlists.watchEditorEntries(playlistId).first;
    await playlists.commitOrder(playlistId, [for (final id in order) entries.firstWhere((e) => e.track!.id == id)]);
  }

  group('contenu', () {
    test('ensure creates one OLED playlist keyed by the artist, featurings included, oldest first', () async {
      await add('new', date: '1991-02-04');
      await add('old', date: '1975-10-31');
      await add('feat', artists: ['David Bowie', 'QUEEN'], date: '1981-10-26');
      await add('other', artists: ['Queen Naija'], date: '2018-06-08');

      final Playlist playlist = await repo.ensure('queen');

      expect(playlist.id, startsWith('artist-'));
      expect(playlist.artistKey, 'queen');
      expect(playlist.title, 'Queen');
      expect(playlist.vibeStyle, VibePreset.newOled);
      expect(playlist.manualOrder, isFalse);
      expect(await ids(playlist.id), ['old', 'feat', 'new']);
      expect((await rows(playlist.id)).map((r) => r.isPendingPlacement), [false, false, false]);
      expect((await rows(playlist.id)).map((r) => r.position), [0, 1, 2]);
    });

    test('ensure keeps the single stored spelling, and finds the playlist whatever the spelling', () async {
      await add('a', artists: ['AC/DC']);

      final Playlist first = await repo.ensure('Ac/dc');
      final Playlist again = await repo.ensure('ACDC');

      expect(first.title, 'AC/DC');
      expect(again.id, first.id);
      expect(await db.select(db.playlists).get(), hasLength(1));
    });

    test('two simultaneous ensure calls create a single row, two artists two rows', () async {
      await add('a');
      await add('b', artists: ['Muse']);

      final List<Playlist> created =
          await Future.wait([repo.ensure('Queen'), repo.ensure('queen'), repo.ensure('Muse')]);

      expect(created[0].id, created[1].id);
      expect(created[2].id, isNot(created[0].id));
      expect(await db.select(db.playlists).get(), hasLength(2));
    });

    test('sync adds new tracks and drops those no longer credited to the artist', () async {
      await add('a', date: '1975');
      await add('b', date: '1980');
      final Playlist playlist = await repo.ensure('Queen');

      await credit('a', ['Muse']);
      await add('c', date: '1977');
      await repo.sync(playlist.id);

      expect(await ids(playlist.id), ['c', 'b']);
    });

    test('sync never rewrites a hidden track', () async {
      await add('a', date: '1975');
      await add('b', date: '1980');
      final Playlist playlist = await repo.ensure('Queen');
      await playlists.setHidden(playlist.id, 'b', hidden: true);

      await add('c', date: '1970');
      await repo.sync(playlist.id);

      expect({for (final r in await rows(playlist.id)) r.trackId: r.hidden}, {'c': false, 'a': false, 'b': true});
    });

    test('sync without any change writes nothing', () async {
      await add('a', date: '1975');
      await add('b', date: '1980');
      final Playlist playlist = await repo.ensure('Queen');
      final List<Set<TableUpdate>> updates = [];
      final StreamSubscription<Set<TableUpdate>> subscription = db.tableUpdates().listen(updates.add);
      addTearDown(subscription.cancel);
      final List<Playlist?> emitted = [];
      final StreamSubscription<Playlist?> watched = playlists.watchPlaylist(playlist.id).listen(emitted.add);
      addTearDown(watched.cancel);
      await pumpEventQueue();

      await repo.sync(playlist.id);
      await pumpEventQueue();

      expect(updates, isEmpty);
      expect(emitted, hasLength(1));
    });

    test('sync leaves an ordinary playlist alone', () async {
      await add('a');
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'mine', title: 'Queen'));

      await repo.sync('mine');
      await repo.sync('unknown');

      expect(await ids('mine'), isEmpty);
      expect(await repo.loadReleaseDates('mine', requested: true), isTrue);
      expect(itunes.requests, isEmpty);
    });
  });

  group('ordre modifié à la main', () {
    late String id;

    setUp(() async {
      await add('b', date: '1975');
      await add('d', date: '1980');
      await add('f', date: '1985');
      id = (await repo.ensure('Queen')).id;
      await reorderByHand(id, ['f', 'b', 'd']);
    });

    test('commitOrder marks an artist playlist, not an ordinary one', () async {
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'mine', title: 'Mine'));
      await playlists.commitOrder('mine', const []);

      expect((await row(id)).manualOrder, isTrue);
      expect((await row('mine')).manualOrder, isFalse);
      await repo.sync(id);
      expect(await ids(id), ['f', 'b', 'd']);
    });

    test('a new track goes right after its chronological predecessor', () async {
      await add('c', date: '1977');
      await repo.sync(id);

      expect(await ids(id), ['f', 'b', 'c', 'd']);
    });

    test('a new track without predecessor goes to the head, several in a row stay together', () async {
      await add('a2', date: '1972');
      await add('a1', date: '1970');
      await add('e1', date: '1981');
      await add('e2', date: '1982');
      await repo.sync(id);

      expect(await ids(id), ['a1', 'a2', 'f', 'b', 'd', 'e1', 'e2']);
    });

    test('new dates do not reorder it, until the chronological order is asked back', () async {
      itunes.search = itunesBody([('Queen', 'f', '1960-01-01')]);

      expect(await repo.loadReleaseDates(id, requested: true), isTrue);
      expect(await ids(id), ['f', 'b', 'd']);
      await reorderByHand(id, ['b', 'd', 'f']);

      expect(await repo.resetOrder(id), isTrue);

      expect((await row(id)).manualOrder, isFalse);
      expect(await ids(id), ['f', 'b', 'd']);
    });
  });

  group('dates', () {
    test('writes the dates of the search, then looks up only what is still missing', () async {
      itunes.search = itunesFixture('itunes_queen_search.json');
      itunes.lookup = itunesFixture('itunes_queen_lookup.json');
      await add('show', title: 'The Show Must Go On');
      await add('bohemian', title: 'Bohemian Rhapsody');
      await add('pressure', title: 'Under Pressure', artists: ['Queen', 'David Bowie']);
      final Playlist playlist = await repo.ensure('Queen');

      expect(await repo.loadReleaseDates(playlist.id), isTrue);

      expect(await dateOf('show'), '1991-02-04');
      expect(await dateOf('bohemian'), '1975-10-31');
      expect(await dateOf('pressure'), '1981-10-26');
      expect(await ids(playlist.id), ['bohemian', 'pressure', 'show']);
      expect(itunes.requests.map((u) => u.path), ['/search']);

      await add('unknown', title: 'Not On iTunes');
      await repo.loadReleaseDates(playlist.id);

      expect(itunes.requests.map((u) => u.path), ['/search', '/lookup']);
    });

    test('dates a title written the Spotify way, and one where the artist is only a guest', () async {
      itunes.search = itunesFixture('itunes_daft_punk_search.json');
      itunes.lookup = itunesFixture('itunes_daft_punk_lookup.json');
      await add('more', title: 'One More Time - Remastered 2021', artists: ['Daft Punk']);
      await add('starboy', title: 'Starboy', artists: ['The Weeknd', 'Daft Punk']);
      await add('homonym', title: 'Starboy', artists: ['Daft Punk']);
      final Playlist playlist = await repo.ensure('Daft Punk');

      expect(await repo.loadReleaseDates(playlist.id), isTrue);

      expect(await dateOf('more'), '2000-11-13');
      expect(await dateOf('starboy'), '2016-09-21');
      expect(await dateOf('homonym'), '');
    });

    test('an older date replaces the one of a compilation, a later one never does', () async {
      itunes.search = itunesBody([
        ('Queen', 'a', '2011-01-01'),
        ('Queen', 'a', '1975-10-31'),
        ('Queen', 'b', '2011-01-01'),
      ]);
      await add('a', date: '1981-01-01');
      await add('b', date: '1980-06-30');
      final Playlist playlist = await repo.ensure('Queen');

      await repo.loadReleaseDates(playlist.id, requested: true);

      expect(await dateOf('a'), '1975-10-31');
      expect(await dateOf('b'), '1980-06-30');
    });

    test('titles of one album follow its order, never the one of a compilation', () async {
      const String moon = 'The Dark Side of the Moon';
      itunes.search = jsonEncode({
        'results': [
          for (final (String title, String album, int disc, int track) in [
            ('Time', 'Echoes: The Best of Pink Floyd', 2, 2),
            ('Time', '$moon (50th Anniversary) [Remastered]', 1, 4),
            ('Money', moon, 1, 6),
            ('Breathe', moon, 1, 2),
          ])
            {
              'artistName': 'Pink Floyd',
              'trackName': title,
              'collectionName': album,
              'discNumber': disc,
              'trackNumber': track,
              'releaseDate': '1973-03-01T08:00:00Z',
            },
        ],
      });
      for (final String title in ['Breathe', 'Money', 'Time']) {
        await add(title, artists: ['Pink Floyd'], album: moon);
      }
      // Un numéro déjà connu n'est pas remplacé.
      await (db.update(db.tracks)..where((t) => t.id.equals('Breathe')))
          .write(const TracksCompanion(discNumber: Value(1), trackNumber: Value(9)));
      final Playlist playlist = await repo.ensure('Pink Floyd');

      await repo.loadReleaseDates(playlist.id, requested: true);

      expect(await ids(playlist.id), ['Time', 'Money', 'Breathe']);
    });

    test('dates known but the order of an album is not: the catalogue is asked too', () async {
      String song(String title, int number) => jsonEncode({
            'results': [
              {
                'wrapperType': 'track',
                'artistId': 1,
                'artistName': 'Pink Floyd',
                'trackName': title,
                'collectionName': 'Moon',
                'discNumber': 1,
                'trackNumber': number,
                'releaseDate': '1973-03-01T08:00:00Z',
              },
            ],
          });
      itunes.search = song('Time', 4);
      itunes.lookup = song('Money', 6);
      for (final (String title, String album) in [('Money', 'Moon'), ('Time', 'Moon'), ('Alone', 'Other')]) {
        await add(title, artists: ['Pink Floyd'], album: album, date: '1973-03-01');
      }
      final Playlist playlist = await repo.ensure('Pink Floyd');
      expect(await ids(playlist.id), ['Money', 'Time', 'Alone']);

      await repo.loadReleaseDates(playlist.id, requested: true);

      expect(itunes.requests.map((u) => u.path), ['/search', '/lookup']);
      expect(await ids(playlist.id), ['Time', 'Money', 'Alone']);

      // Tout l'album a sa place, et un titre seul n'en a pas besoin.
      itunes.requests.clear();
      repo = ArtistPlaylistRepository(db, itunes.api());
      await repo.loadReleaseDates(playlist.id, requested: true);
      expect(itunes.requests.map((u) => u.path), ['/search']);
    });

    test('a year typed by hand is respected', () async {
      itunes.search = itunesBody([('Queen', 'a', '1975-10-31'), ('Queen', 'a', '1986-05-01')]);
      await add('a', year: 1986, status: EnrichmentStatus.enrichedManualEdit);
      final Playlist playlist = await repo.ensure('Queen');

      await repo.loadReleaseDates(playlist.id);

      expect(await dateOf('a'), '1986-05-01');
    });

    test('another version or another artist never dates a title', () async {
      itunes.search = itunesBody([
        ('Queen', 'a (Live Aid)', '1960-01-01'),
        ('Queen Naija', 'a', '1961-01-01'),
        ('Queen', 'b', '1962-01-01'),
      ]);
      await add('a');
      await add('live', title: 'b (Live)');
      final Playlist playlist = await repo.ensure('Queen');

      await repo.loadReleaseDates(playlist.id);

      expect(await dateOf('a'), '');
      expect(await dateOf('live'), '');
    });

    test('automatic enrichment off: no request at all without a gesture', () async {
      SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
      itunes.search = itunesBody([('Queen', 'a', '1975-10-31')]);
      await add('a');
      final Playlist playlist = await repo.ensure('Queen');

      expect(await repo.loadReleaseDates(playlist.id), isTrue);
      expect(itunes.requests, isEmpty);

      expect(await repo.loadReleaseDates(playlist.id, requested: true), isTrue);
      expect(await dateOf('a'), '1975-10-31');
    });

    test('every title fully dated: no automatic request', () async {
      await add('a', date: '1975-10-31');
      final Playlist playlist = await repo.ensure('Queen');

      await repo.loadReleaseDates(playlist.id);

      expect(itunes.requests, isEmpty);
    });

    test('offline: false, the order is still set with what is known, and a later call asks again', () async {
      itunes.failSearch = true;
      await add('a', date: '1975');
      final Playlist playlist = await repo.ensure('Queen');
      await add('b', year: 1970);

      expect(await repo.loadReleaseDates(playlist.id), isFalse);
      expect(await ids(playlist.id), ['b', 'a']);
      expect(itunes.requests, hasLength(1));

      itunes
        ..failSearch = false
        ..search = itunesBody([('Queen', 'a', '1975-10-31'), ('Queen', 'b', '1970-01-01')]);
      expect(await repo.loadReleaseDates(playlist.id), isTrue);
      expect(await dateOf('b'), '1970-01-01');
    });

    test('a failed lookup keeps the dates of the search', () async {
      itunes
        ..search = itunesBody([('Queen', 'a', '1975-10-31')])
        ..failLookup = true;
      await add('a');
      await add('b');
      final Playlist playlist = await repo.ensure('Queen');

      expect(await repo.loadReleaseDates(playlist.id), isFalse);

      expect(await dateOf('a'), '1975-10-31');
    });

    test('only the titles whose date changes are written', () async {
      itunes.search = itunesBody([('Queen', 'a', '1975-10-31')]);
      await add('a', date: '1975-10-31');
      final Playlist playlist = await repo.ensure('Queen');
      final List<Set<TableUpdate>> updates = [];
      final StreamSubscription<Set<TableUpdate>> subscription = db.tableUpdates().listen(updates.add);
      addTearDown(subscription.cancel);

      await repo.loadReleaseDates(playlist.id, requested: true);
      await pumpEventQueue();

      expect(updates, isEmpty);
    });
  });

  group('carrousel d\'artistes', () {
    late CarouselRepository carousels;
    late ProviderContainer container;

    setUp(() {
      carousels = CarouselRepository(db);
      container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      addTearDown(container.dispose);
    });

    Future<List<(String, int)>> cards(String carouselId) async {
      final ProviderSubscription<AsyncValue<List<ArtistCard>>> subscription =
          container.listen(artistCarouselProvider(carouselId), (_, __) {});
      await pumpEventQueue();
      return [for (final card in subscription.read().requireValue) (card.playlist.title, card.visibleCount)];
    }

    test('lists the artists by track count then name, those without any title included', () async {
      await add('1', artists: ['Jay-Z']);
      await add('2', artists: ['JAY Z']);
      await add('3', artists: ['Jay-Z', 'JAY Z']);
      await add('4', artists: ['Muse']);
      await add('5', artists: ['Abba']);
      final Carousel rock = await carousels.create(kind: CarouselKind.artists, title: 'Rock');
      final Carousel other = await carousels.create(kind: CarouselKind.artists, title: 'Autres');
      for (final String name in ['Muse', 'Abba', 'Zaz', 'Jay-Z']) {
        await carousels.add(rock.id, (await repo.ensure(name)).id);
      }
      await carousels.add(other.id, (await repo.ensure('Muse')).id);

      expect(await cards(rock.id), [('Jay Z', 3), ('Abba', 1), ('Muse', 1), ('Zaz', 0)]);
      expect(await cards(other.id), [('Muse', 1)]);

      await add('6', artists: ['Muse']);
      await add('7', artists: ['Muse']);
      await add('8', artists: ['Muse']);
      expect(await cards(rock.id), [('Muse', 4), ('Jay Z', 3), ('Abba', 1), ('Zaz', 0)]);
    });

    test('hidden tracks count neither in the number shown nor in the order', () async {
      for (final String id in ['m1', 'm2', 'm3']) {
        await add(id, artists: ['Muse']);
      }
      await add('a1', artists: ['Abba']);
      await add('a2', artists: ['Abba']);
      await add('z', artists: ['Zaz']);
      final Carousel rock = await carousels.create(kind: CarouselKind.artists, title: 'Rock');
      for (final String name in ['Muse', 'Abba', 'Zaz']) {
        await carousels.add(rock.id, (await repo.ensure(name)).id);
      }
      expect(await cards(rock.id), [('Muse', 3), ('Abba', 2), ('Zaz', 1)]);

      await (db.update(db.playlistTracks)..where((t) => t.trackId.isIn(['m1', 'm2', 'z'])))
          .write(const PlaylistTracksCompanion(hidden: Value(true)));
      expect(await cards(rock.id), [('Abba', 2), ('Muse', 1), ('Zaz', 0)]);
    });
  });
}
