import 'dart:async';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/data/drift_artist_repository.dart';
import 'package:playlist_app/features/discovery/domain/artist_filter.dart';
import 'package:playlist_app/features/discovery/domain/artist_sort.dart';
import 'package:playlist_app/features/discovery/domain/playlist_artist_candidate.dart';
import 'package:playlist_app/features/discovery/domain/artist_track_count.dart';

class _Statements extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(QueryExecutor executor, String statement, List<Object?> args) {
    count++;
    return executor.runSelect(statement, args);
  }
}

void main() {
  late AppDatabase db;
  late TrackRepository trackRepository;
  late DriftArtistRepository artistRepository;

  late _Statements statements;

  setUp(() {
    statements = _Statements();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(statements));
    trackRepository = TrackRepository(db);
    artistRepository = DriftArtistRepository(db);
  });

  tearDown(() => db.close());

  // Noms canoniques de tous les artistes, dans l'ordre de « Ajouter par artiste ».
  Future<List<String>> artistNames() async =>
      [for (final PlaylistArtistCandidate a in await artistRepository.fetchArtistsForPlaylist()) a.artistName];

  Future<void> addTrack({required String id, required List<String> artists}) async {
    await trackRepository.upsertTrack(
      ScannedTrack(
        id: id,
        title: 'Title $id',
        album: '',
        primaryArtist: artists.first,
        artists: artists,
        filePath: '/music/$id.mp3',
        durationMs: 180000,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
      ),
    );
  }

  test('artists and titles sort ignoring case and accents', () async {
    for (final (String id, String artist) in [('t1', 'Zazie'), ('t2', 'daft punk'), ('t3', 'Émilie'), ('t4', 'Dido')]) {
      await addTrack(id: id, artists: [artist]);
    }
    await addTrack(id: 't5', artists: ['Elvis']);
    const List<String> expected = ['daft punk', 'Dido', 'Elvis', 'Émilie', 'Zazie'];

    expect((await artistRepository.fetchArtistsForPlaylist()).map((a) => a.artistName), expected);
    expect((await artistRepository.fetchAllArtistsWithTrackCount()).map((a) => a.artistName), expected);

    for (final (String id, String title) in [('a', 'Zoo'), ('b', 'Été'), ('c', 'fin')]) {
      await addTrack(id: id, artists: ['Solo']);
      await (db.update(db.tracks)..where((t) => t.id.equals(id))).write(TracksCompanion(title: Value(title)));
    }
    final List<Track> byTitle = await artistRepository.watchArtistTracks('Solo', sort: ArtistSort.alphabetical).first;
    expect(byTitle.map((t) => t.title), ['Été', 'fin', 'Zoo']);
  });

  test('popularity is read again each time the artist page is opened, plays included', () async {
    await addTrack(id: 't1', artists: ['Queen']);
    await addTrack(id: 't2', artists: ['Queen']);
    await trackRepository.recordPlay('t1');
    final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    const ArtistTracksQuery query = (artistName: 'Queen', filter: ArtistFilter.all, sort: ArtistSort.popularity);
    Future<List<String>> openThePage() async {
      final ProviderSubscription<AsyncValue<List<Track>>> page =
          container.listen(artistTracksProvider(query), (_, __) {});
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final List<String> ids = [for (final Track t in page.read().requireValue) t.id];
      page.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      return ids;
    }

    expect(await openThePage(), ['t1', 't2']);
    // Une écoute ne réveille plus les lectures de `tracks`.
    await trackRepository.recordPlay('t2');
    await trackRepository.recordPlay('t2');

    expect(await openThePage(), ['t2', 't1']);
  });

  test('each artist gets the cover of their latest added track that has one, in one more query', () async {
    Future<void> cover(String id, String path, int day) => (db.update(db.tracks)..where((t) => t.id.equals(id)))
        .write(TracksCompanion(coverArtPath: Value(path), createdAt: Value(DateTime(2026, 1, day))));
    await addTrack(id: 'old', artists: ['Daft Punk']);
    await addTrack(id: 'new', artists: ['DAFT PUNK', 'Pharrell']);
    await addTrack(id: 'bare', artists: ['Daft Punk']);
    await addTrack(id: 'web', artists: ['Daft Punk']);
    await addTrack(id: 'none', artists: ['Sans Image']);
    await cover('old', '/c/old.jpg', 1);
    await cover('new', '/c/new.jpg', 2);
    await cover('bare', '', 3);
    // Pas encore sur l'appareil : jamais affichée, elle cacherait une vraie pochette.
    await cover('web', 'https://exemple.test/a.jpg', 4);
    for (int i = 0; i < 20; i++) {
      await addTrack(id: 'x$i', artists: ['Artiste $i']);
    }

    statements.count = 0;
    final List<PlaylistArtistCandidate> candidates = await artistRepository.fetchArtistsForPlaylist();
    expect(statements.count, 2, reason: 'les crédits, puis les pochettes');
    Map<String, String> byName = {for (final a in candidates) a.artistName.toLowerCase(): a.coverArtPath};
    expect(byName['daft punk'], '/c/new.jpg');
    expect(byName['pharrell'], '/c/new.jpg');
    expect(byName['sans image'], '');

    statements.count = 0;
    final List<ArtistTrackCount> all = await artistRepository.fetchAllArtistsWithTrackCount();
    expect(statements.count, 2);
    byName = {for (final a in all) a.artistName: a.coverArtPath};
    expect(byName['Daft Punk'], '/c/old.jpg', reason: 'écran de fusion : chaque écriture à part');
    expect(byName['DAFT PUNK'], '/c/new.jpg');
    expect(byName['Sans Image'], '');
  });

  test('counts tracks per artist, featurings like primary credits', () async {
    await addTrack(id: 't1', artists: ['Daft Punk']);
    await addTrack(id: 't2', artists: ['Daft Punk']);
    await addTrack(id: 't3', artists: ['Daft Punk', 'Pharrell Williams']);
    await addTrack(id: 't4', artists: ['Pharrell Williams']);

    final List<ArtistTrackCount> all = await artistRepository.fetchAllArtistsWithTrackCount();

    expect(all.map((a) => (a.artistName, a.trackCount)), [('Daft Punk', 3), ('Pharrell Williams', 2)]);
  });

  test('chronological sort is the exact reverse of the release order, within a same year too', () async {
    Future<void> dated(String id, String date, {int year = 1975}) async {
      await addTrack(id: id, artists: ['Queen']);
      await (db.update(db.tracks)..where((t) => t.id.equals(id)))
          .write(TracksCompanion(releaseDate: Value(date), releaseYear: Value(year)));
    }

    await dated('mars', '1975-03-01');
    await dated('janvier', '1975-01-01');
    await dated('decembre', '1975-12-01');

    final List<Track> tracks = await artistRepository.watchArtistTracks('Queen').first;

    expect(tracks.map((t) => t.id), ['decembre', 'mars', 'janvier']);
  });

  group('canonical names (QA Section 3.A — case-insensitive dedup)', () {
    test('collapses case variants of the same artist into a single canonical entry', () async {
      await addTrack(id: 't1', artists: ['ABBA']);
      await addTrack(id: 't2', artists: ['Abba']);

      final List<String> names = await artistNames();

      expect(names, ['Abba']);
    });

    test('keeps genuinely distinct artists separate', () async {
      await addTrack(id: 't1', artists: ['Daft Punk']);
      await addTrack(id: 't2', artists: ['Justice']);

      final List<String> names = await artistNames();

      expect(names, ['Daft Punk', 'Justice']);
    });
  });

  group('watchArtistTracks (QA Section 3.A — comparaison insensible à la casse)', () {
    test('finds tracks regardless of the stored casing, matching the canonical name', () async {
      await addTrack(id: 't1', artists: ['ABBA']);
      await addTrack(id: 't2', artists: ['Abba']);
      final String canonical = (await artistNames()).single;

      final List<Track> tracks = await artistRepository.watchArtistTracks(canonical).first;

      expect(tracks.map((t) => t.id).toSet(), {'t1', 't2'});
    });

    // Lot 2.2 : "Ajouter par artiste" omettait des morceaux — la liste regroupe
    // les variantes par clé (casse, espaces, ponctuation), la requête ne
    // comparait que la casse, et seulement en ASCII (`lower()` SQLite).
    test('returns every spelling grouped under the listed name (punctuation, spacing, accented capitals)', () async {
      await addTrack(id: 't1', artists: ['Jay-Z']);
      await addTrack(id: 't2', artists: ['JAY Z']);
      await addTrack(id: 't3', artists: ['CÉLINE DION']);
      await addTrack(id: 't4', artists: ['Céline Dion']);
      final List<String> names = await artistNames();
      expect(names, hasLength(2));

      Future<Set<String>> idsFor(String fragment) async {
        final String name = names.singleWhere((n) => n.toLowerCase().contains(fragment));
        return (await artistRepository.watchArtistTracks(name).first).map((t) => t.id).toSet();
      }

      expect(await idsFor('jay'), {'t1', 't2'});
      expect(await idsFor('céline'), {'t3', 't4'});
    });

    test('keeps artists written in non-Latin scripts apart instead of collapsing them into one entry', () async {
      await addTrack(id: 't1', artists: ['宇多田ヒカル']);
      await addTrack(id: 't2', artists: ['아이유']);

      final List<String> names = await artistNames();

      expect(names.toSet(), {'宇多田ヒカル', '아이유'});
      expect((await artistRepository.watchArtistTracks('아이유').first).map((t) => t.id), ['t2']);
    });

    test('lists a track credited under two spellings of the same artist only once', () async {
      await addTrack(id: 't1', artists: ['Daft Punk', 'DAFT PUNK']);

      final List<Track> tracks = await artistRepository.watchArtistTracks('Daft Punk').first;

      expect(tracks.map((t) => t.id), ['t1']);
    });

    test('re-emits when a new spelling of the artist is imported later', () async {
      await addTrack(id: 't1', artists: ['Daft Punk']);
      final StreamIterator<List<Track>> updates = StreamIterator(artistRepository.watchArtistTracks('Daft Punk'));
      addTearDown(updates.cancel);
      expect(await updates.moveNext(), isTrue);
      expect(updates.current.map((t) => t.id), ['t1']);

      await addTrack(id: 't2', artists: ['DAFT-PUNK']);

      expect(await updates.moveNext(), isTrue);
      expect(updates.current.map((t) => t.id).toSet(), {'t1', 't2'});
    });
  });

  group('fetchArtistsForPlaylist', () {
    setUp(() async {
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Mix'));
    });

    Future<void> putInPlaylist(String trackId, {bool pending = true}) => db.into(db.playlistTracks).insert(
          PlaylistTracksCompanion.insert(
            playlistId: 'p',
            trackId: trackId,
            position: 0,
            isPendingPlacement: Value(pending),
          ),
        );

    Future<PlaylistArtistCandidate?> candidate(String name) async {
      final List<PlaylistArtistCandidate> all = await artistRepository.fetchArtistsForPlaylist('p');
      return all.where((c) => c.artistName == name).firstOrNull;
    }

    test('reports total and missing counts, sorted alphabetically', () async {
      await addTrack(id: 'b1', artists: ['Beta']);
      await addTrack(id: 'a1', artists: ['Alpha']);
      await addTrack(id: 'a2', artists: ['Alpha']);
      await putInPlaylist('a1', pending: false);

      final List<PlaylistArtistCandidate> all = await artistRepository.fetchArtistsForPlaylist('p');
      expect(all.map((c) => c.artistName), ['Alpha', 'Beta']);
      expect(all.first.totalTracks, 2);
      expect(all.first.missingTracks, 1);
      expect(all.last.totalTracks, 1);
      expect(all.last.missingTracks, 1);
    });

    test('counts featurings in the total', () async {
      await addTrack(id: 't1', artists: ['Main']);
      await addTrack(id: 't2', artists: ['Other', 'Main']);
      await addTrack(id: 't3', artists: ['Other', 'Main']);

      final PlaylistArtistCandidate? main = await candidate('Main');
      expect(main?.totalTracks, 3);
      expect(main?.missingTracks, 3);
    });

    test('groups case variants without double counting a track credited under both', () async {
      await addTrack(id: 't1', artists: ['Daft Punk']);
      await addTrack(id: 't2', artists: ['DAFT PUNK']);
      await addTrack(id: 't3', artists: ['Daft Punk', 'DAFT PUNK']);

      final List<PlaylistArtistCandidate> all = await artistRepository.fetchArtistsForPlaylist('p');
      final Iterable<PlaylistArtistCandidate> daft = all.where((c) => c.artistName.toLowerCase() == 'daft punk');
      expect(daft, hasLength(1));
      expect(daft.single.totalTracks, 3);
      expect(daft.single.missingTracks, 3);
    });

    test('a fully added artist has zero missing tracks', () async {
      await addTrack(id: 't1', artists: ['Solo']);
      await addTrack(id: 't2', artists: ['Solo']);
      await addTrack(id: 't3', artists: ['Solo']);
      for (final String id in ['t1', 't2', 't3']) {
        await putInPlaylist(id);
      }

      final PlaylistArtistCandidate? solo = await candidate('Solo');
      expect(solo?.totalTracks, 3);
      expect(solo?.missingTracks, 0);
    });

    test('a single missing track is reported as 1, other playlists are ignored', () async {
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'q', title: 'Autre'));
      await addTrack(id: 't1', artists: ['Solo']);
      await addTrack(id: 't2', artists: ['Solo']);
      await addTrack(id: 't3', artists: ['Solo']);
      await putInPlaylist('t1');
      await putInPlaylist('t2', pending: false);
      await db
          .into(db.playlistTracks)
          .insert(PlaylistTracksCompanion.insert(playlistId: 'q', trackId: 't3', position: 0));

      final PlaylistArtistCandidate? solo = await candidate('Solo');
      expect(solo?.totalTracks, 3);
      expect(solo?.missingTracks, 1);
    });
  });
}
