import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/networking/musicbrainz/musicbrainz_client.dart';

import '../../../features/discovery/data/fake_itunes.dart';

void main() {
  late FakeItunes itunes;
  late MetadataApiClient client;

  setUp(() {
    itunes = FakeItunes();
    client = MetadataApiClient(dio: itunes.dio);
  });

  test('keeps the release date cut to the day and the artist id', () async {
    itunes.search = itunesFixture('itunes_queen_search.json');

    final OnlineTrackResult first = (await client.searchByArtist('Queen', limit: 200)).first;

    expect(first.releaseDate, '1975-10-31');
    expect(first.releaseYear, 1975);
    expect(first.artistId, 3296287);
  });

  test('asks 200 songs of the artist term, and only keeps the artist credited first', () async {
    itunes.search = itunesFixture('itunes_queen_search.json');

    final List<OnlineTrackResult> results = await client.searchByArtist('Queen', limit: 200);

    expect(itunes.requests.single.queryParameters,
        {'term': 'Queen', 'entity': 'song', 'attribute': 'artistTerm', 'limit': '200'});
    expect(results.map((r) => r.artist).toSet(), {'Queen'});
    expect(results, hasLength(8));
  });

  test('looks up the songs of an artist id, without the artist row', () async {
    itunes.lookup = itunesFixture('itunes_daft_punk_lookup.json');

    final List<OnlineTrackResult> results = await client.lookupArtistSongs(5468295);

    expect(itunes.requests.single.path, '/lookup');
    expect(itunes.requests.single.queryParameters, {'id': '5468295', 'entity': 'song', 'limit': '200'});
    expect(results.map((r) => r.title), ['Around the World', 'Instant Crush', 'Starboy (feat. Daft Punk)']);
    expect(results.first.releaseDate, '1997-01-20');
  });

  test('retryOnFailure: false makes a single attempt for both requests', () async {
    itunes
      ..failSearch = true
      ..failLookup = true;

    await expectLater(client.searchByArtist('Queen', retryOnFailure: false), throwsA(isA<DioException>()));
    await expectLater(client.lookupArtistSongs(1, retryOnFailure: false), throwsA(isA<DioException>()));

    expect(itunes.requests, hasLength(2));
  });

  test('recognizes the artist when equal or credited first, never on a mere prefix', () {
    expect(isCreditedArtist('Queen', 'queen'), isTrue);
    expect(isCreditedArtist('Queen & Adam Lambert', 'Queen'), isTrue);
    expect(isCreditedArtist('Daft Punk, Pharrell Williams & Nile Rodgers', 'Daft Punk'), isTrue);
    expect(isCreditedArtist('AC/DC', 'Ac/dc'), isTrue);
    expect(isCreditedArtist('AC/DC', 'ACDC'), isTrue);
    expect(isCreditedArtist('Beyoncé feat. Jay-Z', 'Beyonce'), isTrue);
    expect(isCreditedArtist('Earth, Wind & Fire', 'Earth, Wind & Fire'), isTrue);
    expect(isCreditedArtist('Earth, Wind & Fire & The Emotions', 'Earth, Wind & Fire'), isTrue);
    // Indiscernable d'un crédit à plusieurs : c'est le titre identique qui tranche.
    expect(isCreditedArtist('Earth, Wind & Fire', 'Earth'), isTrue);

    expect(isCreditedArtist('Queen Naija', 'Queen'), isFalse);
    expect(isCreditedArtist('David Bowie & Queen', 'Queen'), isFalse);
    expect(isCreditedArtist('AC/DC', 'AC'), isFalse);
    expect(isCreditedArtist('The Weeknd', 'Daft Punk'), isFalse);
  });

  test('a title key ignores the edition, in brackets or after a dash as Spotify writes it', () {
    for (final String title in [
      'Bohemian Rhapsody (Remastered 2011)',
      'Bohemian Rhapsody - Remastered 2011',
      'Bohemian Rhapsody - 2011 Mix',
      'Bohemian Rhapsody - Live At Wembley Stadium / July 1986',
      'Bohemian Rhapsody - Radio Edit',
    ]) {
      expect(songTitleKey(title), songTitleKey('Bohemian Rhapsody'), reason: title);
    }
    expect(songTitleKey('Shine On - Part 1 - Remastered'), songTitleKey('Shine On - Part 1'));
    // Sans mot d'édition, ce qui suit le tiret fait partie du titre.
    expect(songTitleKey('Shine On - Part 1'), isNot(songTitleKey('Shine On')));
    expect(songTitleKey('Mix-Up'), isNot(songTitleKey('Mix')));
  });

  test('MusicBrainz keeps first-release-date as given, even partial, and ignores junk', () {
    OnlineTrackResult parse(String? date) =>
        MusicBrainzClient.parseRecording({'title': 'T', 'first-release-date': date});

    expect(parse('1975-10-31').releaseDate, '1975-10-31');
    expect(parse('1975').releaseDate, '1975');
    expect(parse('').releaseDate, isNull);
    expect(parse(null).releaseDate, isNull);
  });

  test('MusicBrainz keeps the release date when the cover does not exist', () async {
    final Dio dio = Dio()..httpClientAdapter = _NoCoverAdapter();

    final List<OnlineTrackResult> results = await MusicBrainzClient(dio: dio).searchRecordings(artist: 'A', title: 'T');

    expect(results.single.coverArtUrl, isNull);
    expect(results.single.releaseDate, '1975-10-31');
  });
}

class _NoCoverAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    if (options.method == 'HEAD') return ResponseBody.fromString('', 404);
    return ResponseBody.fromString(
      '{"recordings":[{"title":"T","first-release-date":"1975-10-31",'
      '"releases":[{"release-group":{"id":"rg"}}]}]}',
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
