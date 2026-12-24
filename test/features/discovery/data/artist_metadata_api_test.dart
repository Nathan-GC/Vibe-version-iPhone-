import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/features/discovery/data/artist_metadata_api.dart';
import 'package:playlist_app/features/discovery/domain/album_group.dart';
import 'package:playlist_app/features/discovery/domain/artist_metadata.dart';

import 'fake_itunes.dart';

void main() {
  late FakeItunes itunes;
  late ArtistMetadataApi api;

  setUp(() {
    itunes = FakeItunes()
      ..search = itunesFixture('itunes_queen_search.json')
      ..lookup = itunesFixture('itunes_queen_lookup.json');
    api = itunes.api();
  });

  test('top tracks are the first 5 different titles, a duplicate title counting once', () async {
    final List<OnlineTrackResult> top = await api.fetchTopTracks('Queen');

    expect(top.map((r) => r.title), [
      'Bohemian Rhapsody',
      "Don't Stop Me Now",
      'We Will Rock You',
      'Another One Bites The Dust',
      'Somebody To Love',
    ]);
  });

  test('top tracks and songs share one search request per artist and per session', () async {
    await api.fetchTopTracks('Queen');
    await api.fetchArtistSongs('QUEEN');
    await api.fetchTopTracks('Queen');

    expect(itunes.requests, hasLength(1));
    expect(itunes.requests.single.queryParameters['limit'], '200');
  });

  test('the catalog looks up the artist id of the first exact result, once', () async {
    itunes.search = itunesFixture('itunes_daft_punk_search.json');
    itunes.lookup = itunesFixture('itunes_daft_punk_lookup.json');

    final List<OnlineTrackResult> catalog = await api.fetchArtistCatalog('Daft Punk');
    await api.fetchArtistCatalog('Daft Punk');

    expect(itunes.requests.map((u) => u.path), ['/search', '/lookup']);
    expect(itunes.requests.last.queryParameters['id'], '5468295');
    // « Starboy » est de The Weeknd : Daft Punk n'y est qu'invité.
    expect(catalog.map((r) => (r.artist, r.title)), contains(('The Weeknd', 'Starboy (feat. Daft Punk)')));
  });

  test('no exact result: no lookup at all', () async {
    itunes.search = itunesBody([('Queen & Adam Lambert', 'Live', '2020-10-01')]);

    expect(await api.fetchArtistCatalog('Queen'), isEmpty);
    expect(itunes.requests, hasLength(1));
  });

  group('artist header', () {
    String album(String artist, {String genre = 'Rock'}) => jsonEncode({
          'results': [
            {
              'artistName': artist,
              'primaryGenreName': genre,
              'collectionName': 'A Night at the Opera',
              'collectionId': 1,
              'artworkUrl100': 'https://e/100x100bb.jpg',
              'copyright': '℗ 1975 Queen Productions',
            },
          ],
        });

    test('takes its picture from the discography: no request of its own', () async {
      itunes.search = album('Queen');

      final ArtistMetadata header = (await api.fetchArtistMetadata('Queen'))!;
      final List<AlbumGroup> albums = await api.fetchAlbums('Queen');

      expect(header.genre, 'Rock');
      expect(header.artworkUrl, contains('1000x1000'));
      expect(header.label, isNotNull);
      expect(albums.single.album, 'A Night at the Opera');
      expect(itunes.requests.map((u) => u.queryParameters['entity']), ['album', 'musicArtist']);
    });

    test('a result with another name gives no header at all', () async {
      itunes.search = album('Queen Latifah', genre: 'Hip-Hop');

      expect(await api.fetchArtistMetadata('Queen'), isNull);
    });
  });

  test('a failure is tried once and never cached', () async {
    itunes.failSearch = true;
    await expectLater(api.fetchTopTracks('Queen'), throwsA(isA<DioException>()));
    expect(itunes.requests, hasLength(1));

    itunes.failSearch = false;
    expect(await api.fetchTopTracks('Queen'), hasLength(5));
    expect(itunes.requests, hasLength(2));
  });
}
