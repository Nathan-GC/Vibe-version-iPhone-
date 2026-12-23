import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_providers.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_repository.dart';
import 'package:playlist_app/features/discovery/data/search_providers.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/presentation/discovery_screen.dart';

import '../carousels/presentation/carousel_harness.dart';
import 'data/fake_itunes.dart';

/// La page Découverte montée comme un onglet, sans aucune requête réseau.
class DiscoveryHarness extends SpaceHarness {
  final FakeItunes itunes = FakeItunes();

  Future<void> pumpDiscovery(
    WidgetTester tester, {
    Size size = const Size(412, 1600),
    double textScale = 1,
    List<Override> overrides = const [],
  }) =>
      pump(
        tester,
        size: size,
        textScale: textScale,
        screen: const DiscoveryScreen(),
        overrides: [
          artistMetadataApiProvider.overrideWithValue(itunes.api()),
          searchRepositoryProvider.overrideWith((ref) => SearchRepository(db, MetadataApiClient(dio: itunes.dio))),
          autocompleteRepositoryProvider.overrideWith(
            (ref) => AutocompleteRepository(ref.watch(searchRepositoryProvider), MetadataApiClient(dio: itunes.dio)),
          ),
          ...overrides,
        ],
      );

  Future<void> track(String id, List<String> artists, {String? title, String releaseDate = ''}) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
          id: id,
          title: title ?? id,
          album: '',
          artists: artists,
          durationSeconds: 100,
          filePath: '/m/$id.mp3',
          releaseDate: Value(releaseDate),
        ));
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: id, artistName: artists[i], position: i));
    }
  }

  Future<void> artistTracks(String artist, int count) async {
    for (int i = 0; i < count; i++) {
      await track('$artist-$i', [artist]);
    }
  }

  Future<void> entry(String playlistId, String trackId, int position, {bool hidden = false}) =>
      db.into(db.playlistTracks).insert(PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            trackId: trackId,
            position: position,
            hidden: Value(hidden),
            isPendingPlacement: const Value(false),
          ));

  Future<void> artistCarousel(String id, String title, {int position = 0}) => db
      .into(db.carousels)
      .insert(CarouselsCompanion.insert(id: id, kind: CarouselKind.artists, title: title, position: position));
}
