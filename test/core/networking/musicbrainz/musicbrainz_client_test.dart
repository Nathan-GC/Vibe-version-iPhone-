import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/networking/musicbrainz/musicbrainz_client.dart';

/// Faux réseau : réponse de recherche MusicBrainz + HEAD Cover Art Archive
/// (307 pour `rg-with-cover`, 404 sinon), en mémorisant les requêtes reçues.
class _FakeMusicBrainz implements HttpClientAdapter {
  _FakeMusicBrainz({this.recordings, this.refusals = 0, this.refusal = 503});

  /// À la place de [searchResponse].
  final List<Map<String, Object>>? recordings;

  /// Recherches refusées avant la première réponse, avec ce statut.
  int refusals;
  final int refusal;

  final List<RequestOptions> requests = [];

  static final Map<String, dynamic> searchResponse = {
    'recordings': [
      {
        'id': 'rec-1',
        'score': 100,
        'title': 'One More Time',
        'artist-credit': [
          {'name': 'Daft Punk', 'joinphrase': ' feat. '},
          {'name': 'Romanthony', 'joinphrase': ''},
        ],
        'first-release-date': '2000-11-30',
        'releases': [
          {
            'id': 'rel-1',
            'title': 'Discovery',
            'release-group': {'id': 'rg-with-cover'},
          },
        ],
        'tags': [
          {'count': 1, 'name': 'french'},
          {'count': 5, 'name': 'house'},
        ],
      },
      {
        'id': 'rec-2',
        'title': 'One More Time (Live)',
        'artist-credit': [
          {'name': 'Daft Punk'},
        ],
        'releases': [
          {
            'id': 'rel-2',
            'title': 'Alive 2007',
            'release-group': {'id': 'rg-no-cover'},
          },
        ],
      },
    ],
  };

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (options.uri.host == 'coverartarchive.org') {
      return ResponseBody.fromString('', options.uri.path.contains('rg-with-cover') ? 307 : 404);
    }
    if (refusals-- > 0) return ResponseBody.fromString('{"error": "busy"}', refusal);
    return ResponseBody.fromString(
      jsonEncode(recordings == null ? searchResponse : {'recordings': recordings}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Map<String, Object> release(String title, {String? status, String? type, List<String>? also, String? date}) => {
      'title': title,
      if (status != null) 'status': status,
      if (date != null) 'date': date,
      'release-group': {
        'id': 'rg-$title',
        if (type != null) 'primary-type': type,
        if (also != null) 'secondary-types': also,
      },
    };

void main() {
  group('the album is the original release, not the first one listed', () {
    String? album(List<Map<String, Object>> releases) =>
        MusicBrainzClient.parseRecording({'title': 'Creep', 'releases': releases}).album;

    test('official, then neither live nor compilation, then album, then the oldest', () {
      final List<Map<String, Object>> releases = [
        release('Pirate', status: 'Bootleg', type: 'Album', date: '1992-01-01'),
        release('Best of', status: 'Official', type: 'Album', also: ['Compilation'], date: '1992-02-01'),
        release('Creep', status: 'Official', type: 'Single', date: '1992-09-21'),
        release('Pablo Honey (réédition)', status: 'Official', type: 'Album', date: '2009-03-24'),
        release('Pablo Honey', status: 'Official', type: 'Album', date: '1993-02-22'),
        release('Sans date', status: 'Official', type: 'Album'),
      ];
      expect(album(releases), 'Pablo Honey');
      expect(album(releases.reversed.toList()), 'Pablo Honey');
      expect(album(releases.take(3).toList()), 'Creep');
      expect(album(releases.take(2).toList()), 'Best of');
    });

    test('without that information the first one stays', () {
      expect(album([release('Un'), release('Deux')]), 'Un');
      expect(album([]), isNull);
    });
  });

  // Réponse réelle de décembre 2026, raccourcie : la version studio arrivait au 60e rang, après les concerts.
  test('the studio version comes before the concerts and compilations listed first', () async {
    Map<String, Object> creep(Map<String, Object> only, {String title = 'Creep'}) => {
          'title': title,
          'artist-credit': [
            {'name': 'Radiohead'},
          ],
          'releases': [only],
        };
    final client = MusicBrainzClient(
      dio: Dio()
        ..httpClientAdapter = _FakeMusicBrainz(recordings: [
          creep(release('1995-12-12: Warehouse, Toronto', status: 'Bootleg', type: 'Album', also: ['Live'])),
          creep(release('Pablo Honey', status: 'Official', type: 'Album', date: '1993'), title: 'Creep (acoustic)'),
          creep(release('Now That\'s What I Call Music', status: 'Official', type: 'Album', also: ['Compilation'])),
          creep(release('Pablo Honey', status: 'Official', type: 'Album', date: '2009-03-23')),
          {'title': 'Creep'},
          creep(release('Pablo Honey', status: 'Official', type: 'Album', date: '1993-02-22')),
          creep(release('Un single', status: 'Official', type: 'Single', date: '1992-09-21')),
        ]),
    );

    final results = await client.searchRecordings(artist: 'Radiohead', title: 'creep ', verifyCovers: false);

    expect(results.map((r) => r.album).toList(), [
      'Pablo Honey',
      'Pablo Honey',
      'Un single',
      'Now That\'s What I Call Music',
      '1995-12-12: Warehouse, Toronto',
      null,
      'Pablo Honey',
    ]);
    expect(results.last.title, 'Creep (acoustic)', reason: 'the title asked for goes first');
  });

  test('of two versions on the same album, the one released first is the original', () async {
    Map<String, Object> creep(String title, String first) => {
          'title': title,
          'first-release-date': first,
          'releases': [release('Pablo Honey', status: 'Official', type: 'Album', date: '1993')],
        };
    final client = MusicBrainzClient(
      dio: Dio()
        ..httpClientAdapter = _FakeMusicBrainz(recordings: [
          creep('Creep', ''),
          creep('Creep', '1993-04-20'),
          creep('Creep', '1992-09-21'),
        ]),
    );

    final results = await client.searchRecordings(artist: 'Radiohead', title: 'Creep', verifyCovers: false);

    expect(results.map((r) => r.releaseDate), ['1992-09-21', '1993-04-20', null]);
  });

  test('the title asked for is recognised with another apostrophe', () async {
    Map<String, Object> song(String title, String date) => {
          'title': title,
          'releases': [release(title, status: 'Official', type: 'Album', date: date)],
        };
    final client = MusicBrainzClient(
      dio: Dio()
        ..httpClientAdapter =
            _FakeMusicBrainz(recordings: [song('Don’t Stop Me Now (demo)', '1978'), song('Don’t Stop Me Now', '1979')]),
    );

    final results = await client.searchRecordings(artist: 'Queen', title: "Don't stop me now", verifyCovers: false);

    expect(results.first.title, 'Don’t Stop Me Now');
  });

  test('a list to show stops at five, so that few covers are checked', () async {
    final fake = _FakeMusicBrainz(recordings: [
      for (int i = 0; i < 12; i++)
        {
          'title': 'T',
          'releases': [release('$i')],
        },
    ]);
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = fake);

    expect(await client.searchRecordings(artist: 'A', title: 'T'), hasLength(5));
    expect(fake.requests.where((r) => r.method == 'HEAD'), hasLength(5));
    expect(await client.searchRecordings(artist: 'A', title: 'T', verifyCovers: false), hasLength(12));
  });

  group('MusicBrainz, overloaded, refuses searches at random', () {
    Future<List<OnlineTrackResult>> search(_FakeMusicBrainz fake) =>
        MusicBrainzClient(dio: Dio()..httpClientAdapter = fake)
            .searchRecordings(artist: 'Daft Punk', title: 'One More Time', verifyCovers: false);

    testWidgets('it is asked again, never more than once a second', (tester) async {
      final fake = _FakeMusicBrainz(refusals: 2);
      List<OnlineTrackResult>? results;
      unawaited(search(fake).then((value) => results = value));

      await tester.pump(const Duration(milliseconds: 1));
      expect(fake.requests, hasLength(1));
      await tester.pump(const Duration(milliseconds: 900));
      expect(fake.requests, hasLength(1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(fake.requests, hasLength(2));
      await tester.pump(const Duration(milliseconds: 1200));

      expect(fake.requests, hasLength(3));
      expect(results, hasLength(2));
    });

    for (final int status in [502, 503, 504]) {
      testWidgets('HTTP $status is one of these refusals', (tester) async {
        final fake = _FakeMusicBrainz(refusals: 1, refusal: status);
        List<OnlineTrackResult>? results;
        unawaited(search(fake).then((value) => results = value));

        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump(const Duration(milliseconds: 1200));

        expect(fake.requests, hasLength(2));
        expect(results, hasLength(2));
      });
    }

    testWidgets('after five refusals the failure reaches the screen', (tester) async {
      final fake = _FakeMusicBrainz(refusals: 99);
      Object? error;
      unawaited(search(fake).then((_) {}, onError: (Object e) => error = e));

      for (int i = 0; i < 9; i++) {
        await tester.pump(const Duration(milliseconds: 1200));
      }

      expect(fake.requests, hasLength(5));
      expect((error as DioException?)?.response?.statusCode, 503);
    });

    testWidgets('any other failure is not insisted on', (tester) async {
      final fake = _FakeMusicBrainz(refusals: 99, refusal: 400);
      Object? error;
      unawaited(search(fake).then((_) {}, onError: (Object e) => error = e));

      await tester.pump(const Duration(seconds: 3));

      expect(fake.requests, hasLength(1));
      expect(error, isA<DioException>());
    });
  });

  test('searches recordings with the documented query, User-Agent and JSON format', () async {
    final fake = _FakeMusicBrainz();
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = fake);

    await client.searchRecordings(artist: 'Daft Punk', title: 'One More Time');

    final RequestOptions search = fake.requests.firstWhere((r) => r.uri.host == 'musicbrainz.org');
    expect(search.uri.path, '/ws/2/recording');
    expect(search.uri.queryParameters['query'], '+recording:"One More Time" +artist:"Daft Punk" isrc:*');
    expect(search.uri.queryParameters['fmt'], 'json');
    expect(search.headers['User-Agent'], startsWith('Vibe/'));
    expect(search.headers['User-Agent'], contains('('), reason: 'MusicBrainz exige un contact dans le User-Agent');
  });

  test('maps credits, release, year and top-voted tag, and keeps only verified covers', () async {
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = _FakeMusicBrainz());

    final results = await client.searchRecordings(artist: 'Daft Punk', title: 'One More Time');

    expect(results, hasLength(2));
    final first = results.first;
    expect(first.title, 'One More Time');
    expect(first.artist, 'Daft Punk feat. Romanthony');
    expect(first.album, 'Discovery');
    expect(first.releaseYear, 2000);
    expect(first.genre, 'house');
    expect(first.coverArtUrl, 'https://coverartarchive.org/release-group/rg-with-cover/front-500');
    expect(results[1].coverArtUrl, isNull, reason: 'HEAD 404 : aucune pochette choisie sur le Cover Art Archive');
  });

  test('covers can be left unchecked, then verified one by one', () async {
    final fake = _FakeMusicBrainz();
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = fake);

    final results = await client.searchRecordings(artist: 'Daft Punk', title: 'One More Time', verifyCovers: false);

    expect(fake.requests, hasLength(1));
    expect(results[1].coverArtUrl, isNotNull);
    expect((await client.verifyCover(results[1])).coverArtUrl, isNull);
    expect(fake.requests, hasLength(2));
  });

  test('escapes quotes so a title cannot break the Lucene query', () async {
    final fake = _FakeMusicBrainz();
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = fake);

    await client.searchRecordings(artist: '', title: 'Say "Hello"');

    final String query = fake.requests.first.uri.queryParameters['query']!;
    expect(query, r'+recording:"Say \"Hello\"" isrc:*');
  });

  test('an empty query makes no request', () async {
    final fake = _FakeMusicBrainz();
    final client = MusicBrainzClient(dio: Dio()..httpClientAdapter = fake);

    expect(await client.searchRecordings(artist: 'Unknown', title: '  '), isEmpty);
    expect(fake.requests, isEmpty);
  });
}
