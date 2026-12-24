import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/features/discovery/data/artist_metadata_api.dart';

/// Réponse réelle d'iTunes réduite à quelques lignes (voir `fixtures/`).
String itunesFixture(String name) => File('test/features/discovery/data/fixtures/$name').readAsStringSync();

/// Réponse inventée : une ligne par (artiste, titre, date).
String itunesBody(List<(String, String, String?)> songs, {int artistId = 1}) => jsonEncode({
      'results': [
        for (final (String artist, String title, String? date) in songs)
          {
            'wrapperType': 'track',
            'artistId': artistId,
            'artistName': artist,
            'trackName': title,
            if (date != null) 'releaseDate': date,
          },
      ],
    });

/// iTunes simulé : aucune requête ne sort. [search] répond à la recherche par
/// artiste, [lookup] à la requête par `artistId` ; une réponse absente est vide.
class FakeItunes implements HttpClientAdapter {
  String search = '{"results":[]}';
  String lookup = '{"results":[]}';
  bool failSearch = false;
  bool failLookup = false;
  final List<Uri> requests = [];

  late final Dio dio = Dio()..httpClientAdapter = this;

  /// Sans espacement entre requêtes : un test n'attend jamais le débit d'iTunes.
  MetadataApiClient client() => MetadataApiClient(dio: dio, wait: (_) async {});

  ArtistMetadataApi api() => ArtistMetadataApi(metadataApiClient: client());

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options.uri);
    final bool isLookup = options.uri.path == '/lookup';
    if (isLookup ? failLookup : failSearch) {
      throw DioException(requestOptions: options, type: DioExceptionType.connectionError);
    }
    return ResponseBody.fromString(isLookup ? lookup : search, 200);
  }

  @override
  void close({bool force = false}) {}
}
