import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/quick_rename_change.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_repository.dart';
import 'package:playlist_app/features/carousels/data/carousel_repository.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../discovery/data/fake_itunes.dart';

void main() {
  late AppDatabase db;
  late TrackRepository tracks;
  late ArtistPlaylistRepository repo;
  late CarouselRepository carousels;
  late DriftPlaylistRepository playlists;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tracks = TrackRepository(db);
    repo = ArtistPlaylistRepository(db, FakeItunes().api());
    carousels = CarouselRepository(db);
    playlists = DriftPlaylistRepository(db);
  });

  tearDown(() => db.close());

  Future<void> add(String id, List<String> artists) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
          id: id,
          title: id,
          album: '',
          artists: artists,
          durationSeconds: 180,
          filePath: '/music/$id.mp3',
          releaseDate: const Value('1975'),
        ));
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: id, artistName: artists[i], position: i));
    }
  }

  Future<List<Playlist>> all() =>
      db.customSelect('SELECT * FROM playlists ORDER BY rowid').map((row) => db.playlists.map(row.data)).get();

  Future<List<(String, String?, String)>> identities() async =>
      [for (final p in await all()) (p.id, p.artistKey, p.title)];

  Future<List<String>> shown(String carouselId) async =>
      [for (final p in await carousels.watchPlaylists(carouselId).first) p.id];

  Future<Carousel> carousel(String title, List<Playlist> content) async {
    final Carousel created = await carousels.create(kind: CarouselKind.artists, title: title);
    for (final Playlist playlist in content) {
      await carousels.add(created.id, playlist.id);
    }
    return created;
  }

  group('fusion manuelle', () {
    test('towards an artist without a playlist: same row and settings, new key and title', () async {
      await add('t1', ['Daftpunk Duo']);
      final Playlist source = await repo.ensure('Daftpunk Duo');
      final Carousel rock = await carousel('Rock', [source]);
      await playlists.updateVibeStyle(source.id, VibePreset.retro);
      await playlists.setHidden(source.id, 't1', hidden: true);

      await tracks.renameOrMergeArtists(['Daftpunk Duo'], 'Daft Punk');

      expect(await identities(), [(source.id, 'daftpunk', 'Daft Punk')]);
      expect((await all()).single.vibeStyle, VibePreset.retro);
      expect((await db.select(db.playlistTracks).getSingle()).hidden, isTrue);
      expect(await shown(rock.id), [source.id]);
    });

    test('towards an artist with its own playlist: its settings win and it takes the missing places', () async {
      await add('t1', ['Queen Band']);
      await add('t2', ['Queen']);
      await add('t3', ['Muse']);
      final Playlist source = await repo.ensure('Queen Band');
      final Playlist target = await repo.ensure('Queen');
      final Playlist muse = await repo.ensure('Muse');
      final Carousel onlySource = await carousel('A', [source, muse]);
      final Carousel both = await carousel('B', [target, muse, source]);
      await playlists.updateVibeStyle(target.id, VibePreset.retro);

      await tracks.renameOrMergeArtists(['Queen Band'], 'Queen');

      expect(await identities(), [(target.id, 'queen', 'Queen'), (muse.id, 'muse', 'Muse')]);
      expect((await all()).first.vibeStyle, VibePreset.retro);
      expect(await shown(onlySource.id), [target.id, muse.id]);
      expect(await shown(both.id), [target.id, muse.id]);
      expect((await db.select(db.playlistTracks).get()).map((r) => r.playlistId), isNot(contains(source.id)));
      expect((await db.select(db.carouselItems).get()).map((r) => r.playlistId), isNot(contains(source.id)));
    });

    test('case only: the title follows, the key stays', () async {
      await add('t1', ['JAY Z']);
      final Playlist source = await repo.ensure('JAY Z');

      await tracks.renameOrMergeArtists(['JAY Z'], 'Jay-Z');

      expect(await identities(), [(source.id, 'jayz', 'Jay-Z')]);
    });

    test('the playlist stays while another spelling of the artist keeps titles', () async {
      await add('t1', ['JAY Z']);
      await add('t2', ['Jay-Z']);
      final Playlist source = await repo.ensure('Jay-Z');
      final List<(String, String?, String)> before = await identities();

      await tracks.renameOrMergeArtists(['JAY Z'], 'Kanye West');

      expect(source.artistKey, 'jayz');
      expect(await identities(), before);
    });
  });

  test('merging case duplicates updates the title only', () async {
    await add('t1', ['DAFT PUNK']);
    final Playlist source = await repo.ensure('DAFT PUNK');
    await add('t2', ['daft punk']);

    await tracks.mergeDuplicateCaseArtists();

    expect(await identities(), [(source.id, 'daftpunk', 'Daft Punk')]);
  });

  group('renommage rapide', () {
    late Playlist source;

    setUp(() async {
      await add('t1', ['Quen']);
      await add('t2', ['Quen', 'Muse']);
      source = await repo.ensure('Quen');
    });

    QuickRenameChange change(String id, List<String> artists) =>
        QuickRenameChange(trackId: id, title: id, artists: artists);

    test('every title of the artist moved to the same name: the playlist follows', () async {
      await tracks.applyQuickRename([
        change('t1', ['Queen']),
        change('t2', ['Queen', 'Muse']),
      ]);

      expect(await identities(), [(source.id, 'queen', 'Queen')]);
    });

    test('only part of the titles renamed: the playlist stays', () async {
      await tracks.applyQuickRename([
        change('t1', ['Queen']),
      ]);

      expect(await identities(), [(source.id, 'quen', 'Quen')]);
    });

    test('two different new names: the playlist stays', () async {
      await tracks.applyQuickRename([
        change('t1', ['Queen']),
        change('t2', ['Quin', 'Muse']),
      ]);

      expect(await identities(), [(source.id, 'quen', 'Quen')]);
    });

    test('the artist simply removed from a title is not a rename', () async {
      await tracks.applyQuickRename([
        change('t1', ['Queen']),
        change('t2', ['Muse']),
      ]);

      expect(await identities(), [(source.id, 'quen', 'Quen')]);
    });

    test('new spelling of the same key on every title: the title follows', () async {
      await tracks.applyQuickRename([
        change('t1', ['QUEN']),
        change('t2', ['QUEN', 'Muse']),
      ]);

      expect(await identities(), [(source.id, 'quen', 'QUEN')]);
    });
  });
}
