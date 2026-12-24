import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';

OnlineTrackResult _match(String? date, {int? year}) =>
    OnlineTrackResult(title: 'Halo', artist: 'Beyoncé', releaseDate: date, releaseYear: year);

void main() {
  late AppDatabase db;
  late TrackRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
  });

  tearDown(() => db.close());

  Future<void> insert({
    String date = '',
    int year = 0,
    String title = 'Halo',
    String artist = 'Beyoncé',
    bool overwrite = false,
    EnrichmentStatus status = EnrichmentStatus.pending,
  }) =>
      db.into(db.tracks).insert(TracksCompanion.insert(
            id: 't1',
            title: title,
            album: '',
            artists: [artist],
            durationSeconds: 200,
            filePath: '/music/t1.mp3',
            releaseDate: Value(date),
            releaseYear: Value(year),
            overwriteOnEnrich: Value(overwrite),
            enrichmentStatus: Value(status),
          ));

  Future<Track> track() async => (await repository.findById('t1'))!;

  group('what the file says', () {
    ScannedTrack file({String? date, int? number, int? disc}) => ScannedTrack(
          id: 't1',
          title: 'Halo',
          album: 'I Am… Sasha Fierce',
          primaryArtist: 'Beyoncé',
          artists: const ['Beyoncé'],
          filePath: '/music/t1.mp3',
          durationMs: 200000,
          requiresUserReview: false,
          trimStartMs: 0,
          trimEndMs: 0,
          releaseDate: date,
          trackNumber: number,
          discNumber: disc,
        );
    Future<(String, int, int, int)> place() async {
      final Track t = await track();
      return (t.releaseDate, t.releaseYear, t.trackNumber, t.discNumber);
    }

    test('gives an imported title its date and its place in the album', () async {
      await repository.upsertTrack(file(date: '2008-11-12', number: 5, disc: 1));
      expect(await place(), ('2008-11-12', 2008, 5, 1));
    });

    test('fills a title found again with another file', () async {
      await insert();
      await repository.relinkFile('t1', file(date: '2008-11-12', number: 5, disc: 1));
      expect(await place(), ('2008-11-12', 2008, 5, 1));
    });

    test('leaves a title without tags as unknown', () async {
      await repository.upsertTrack(file());
      expect(await place(), ('', 0, 0, 0));
    });

    test('gives its year to a title whose date came from the catalogue', () async {
      await insert(date: '2008-11-12');
      await repository.applyFilePlace('t1', releaseDate: '2009');
      expect(await place(), ('2008-11-12', 2009, 0, 0));
    });

    test('never replaces what is already known', () async {
      await insert(year: 2008, status: EnrichmentStatus.enrichedManualEdit);
      await repository.upsertTrack(file(date: '1999', number: 5));
      expect(await place(), ('', 2008, 5, 0));

      await repository.upsertTrack(file(date: '1999', number: 7, disc: 2));
      expect(await place(), ('', 2008, 5, 0));
    });
  });

  test('enrichment fills the release date, then only replaces it with an older one', () async {
    await insert();

    await repository.enrichFromOnlineMetadata('t1', _match('2009-01-20', year: 2009));
    expect((await track()).releaseDate, '2009-01-20');

    await repository.enrichFromOnlineMetadata('t1', _match('2008-11-12', year: 2008));
    await repository.enrichFromOnlineMetadata('t1', _match('2015-01-01', year: 2015));

    expect((await track()).releaseDate, '2008-11-12');
    // releaseYear garde son comportement : comblé seulement s'il était vide.
    expect((await track()).releaseYear, 2009);
  });

  test('enrichment respects the year typed by hand', () async {
    await insert(year: 2008, status: EnrichmentStatus.enrichedManualEdit);

    await repository.enrichFromOnlineMetadata('t1', _match('1999-01-01'));
    expect((await track()).releaseDate, '');

    await repository.enrichFromOnlineMetadata('t1', _match('2008-11-12'));
    expect((await track()).releaseDate, '2008-11-12');
  });

  test('overwrite mode takes the date of the result, and keeps the known one when it has none', () async {
    await insert(date: '1990-01-01', overwrite: true);

    await repository.enrichFromOnlineMetadata('t1', _match('2008-11-12'));
    expect((await track()).releaseDate, '2008-11-12');

    await repository.markForReenrichment(['t1']);
    await repository.enrichFromOnlineMetadata('t1', _match(null));
    expect((await track()).releaseDate, '2008-11-12');
  });

  test('a rescan takes the date of the result', () async {
    await insert(date: '1990-01-01');

    await repository.applyRescanResult('t1',
        title: 'Halo', artists: ['Beyoncé'], match: _match('2008-11-12'), swapped: false);

    expect((await track()).releaseDate, '2008-11-12');
  });

  test('a reversed title/artist correction writes the date too', () async {
    await insert(title: 'Beyoncé', artist: 'Halo');

    expect(await repository.correctReversedTitleArtist('t1', _match('2008-11-12')), isTrue);

    expect((await track()).releaseDate, '2008-11-12');
  });

  test('changing the year by hand drops a release date of another year, not of the same one', () async {
    await insert(date: '2008-11-12', year: 2008);
    Future<void> save(int? year) => repository.updateMetadata('t1',
        title: 'Halo', artist: 'Beyoncé', releaseYear: year, enrichmentStatus: EnrichmentStatus.enrichedManualEdit);

    await save(2008);
    await save(null);
    expect((await track()).releaseDate, '2008-11-12');

    await save(2009);
    expect((await track()).releaseDate, '');
  });
}
