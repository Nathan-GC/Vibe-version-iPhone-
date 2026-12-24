import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/release_date.dart';

Track _track(
  String id, {
  String title = '',
  String album = '',
  String date = '',
  int year = 0,
  int disc = 0,
  int number = 0,
}) {
  return Track(
    id: id,
    title: title.isEmpty ? id : title,
    album: album,
    releaseYear: year,
    artists: const ['A'],
    durationSeconds: 180,
    bpm: 120,
    trimStartMs: 0,
    trimEndMs: 0,
    filePath: '/music/$id.mp3',
    coverArtPath: '',
    tags: const [],
    createdAt: DateTime(2026),
    requiresUserReview: false,
    playCount: 0,
    lastModifiedEpochMs: 0,
    trackNumber: number,
    discNumber: disc,
    trackCount: 0,
    enrichmentAttempts: 0,
    enrichmentStatus: EnrichmentStatus.pending,
    identityLocked: false,
    overwriteOnEnrich: false,
    releaseDate: date,
  );
}

List<String> _sorted(List<Track> tracks) => [for (final Track t in sortChronologically(tracks)) t.id];

void main() {
  test('parseReleaseDate keeps the day, keeps partial dates and ignores anything else', () {
    expect(parseReleaseDate('1975-10-31T12:00:00Z'), '1975-10-31');
    expect(parseReleaseDate('1975-10'), '1975-10');
    expect(parseReleaseDate('1975'), '1975');
    expect(parseReleaseDate('19751031'), '1975');
    expect(parseReleaseDate('1975/10/31'), '1975');
    expect(parseReleaseDate('197'), isNull);
    expect(parseReleaseDate('31/10/1975'), isNull);
    expect(parseReleaseDate(''), isNull);
    expect(parseReleaseDate(null), isNull);
  });

  test('mergeReleaseDate: empty, more precise and older win, anything else is kept', () {
    expect(mergeReleaseDate('', '1975'), '1975');
    expect(mergeReleaseDate('1975', '1975-10-31'), '1975-10-31');
    expect(mergeReleaseDate('1975-10-31', '1975'), '1975-10-31');
    expect(mergeReleaseDate('1981-02-01', '1975-10-31'), '1975-10-31');
    expect(mergeReleaseDate('1981-02-01', '1975'), '1975');
    expect(mergeReleaseDate('1975-10-31', '2011-01-01'), '1975-10-31');
    expect(mergeReleaseDate('1975-10-31', null), '1975-10-31');
    expect(mergeReleaseDate('', 'unknown'), '');
  });

  test('mergeReleaseDate with a year typed by hand only accepts a date of that year', () {
    expect(mergeReleaseDate('', '1975-10-31', onlyYear: 1981), '');
    expect(mergeReleaseDate('', '1981-10-26', onlyYear: 1981), '1981-10-26');
    expect(mergeReleaseDate('1981-10-26', '1975-10-31', onlyYear: 1981), '1981-10-26');
    expect(mergeReleaseDate('1975-10-31', '1981-10-26', onlyYear: 1981), '1981-10-26');
  });

  test('in one album: by disc then number, a missing disc is the first, a title without a number is last', () {
    expect(
      _sorted([
        _track('a-unknown', album: 'A', date: '1973-03-01'),
        _track('b-disc2', album: 'A', date: '1973-03-01', disc: 2, number: 1),
        _track('c-noDisc', album: 'A', date: '1973-03-01', number: 3),
        _track('d-first', album: 'A', date: '1973-03-01', disc: 1, number: 2),
      ]),
      ['d-first', 'c-noDisc', 'b-disc2', 'a-unknown'],
    );
  });

  test('sorts from the oldest to the newest, a partial date before the full dates of its year', () {
    expect(
      _sorted([
        _track('new', date: '1991-02-04'),
        _track('full', date: '1975-10-31'),
        _track('partial', date: '1975'),
        _track('unknown'),
        _track('yearOnly', year: 1980),
      ]),
      ['partial', 'full', 'yearOnly', 'new', 'unknown'],
    );
  });

  test('an undated track takes the date of its album, before falling back to its year', () {
    expect(
      _sorted([
        _track('undated', album: 'Opera', year: 2011, number: 2),
        _track('dated', album: 'Opera', date: '1975-10-31', number: 1),
        _track('later', date: '1980-06-30'),
        _track('noAlbum', year: 1978),
      ]),
      ['dated', 'undated', 'noAlbum', 'later'],
    );
  });

  test('same date: album, then disc, track number and title; the result never depends on the input order', () {
    final List<Track> tracks = [
      _track('b-album', album: 'B', date: '1975'),
      _track('a-disc2', album: 'A', date: '1975', disc: 2, number: 1),
      _track('a-2', album: 'A', date: '1975', disc: 1, number: 2),
      _track('a-1z', album: 'A', date: '1975', disc: 1, number: 1, title: 'Zulu'),
      _track('a-1a', album: 'A', date: '1975', disc: 1, number: 1, title: 'Alpha'),
      _track('twin2', title: 'Same'),
      _track('twin1', title: 'Same'),
    ];
    const List<String> expected = ['a-1a', 'a-1z', 'a-2', 'a-disc2', 'b-album', 'twin1', 'twin2'];

    expect(_sorted(tracks), expected);
    expect(_sorted(tracks.reversed.toList()), expected);
  });
}
