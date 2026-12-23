import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';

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
