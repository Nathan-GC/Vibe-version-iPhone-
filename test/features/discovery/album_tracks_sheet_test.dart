import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/features/discovery/data/artist_metadata_api.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/album_group.dart';
import 'package:playlist_app/features/discovery/presentation/album_tracks_sheet.dart';
import 'package:playlist_app/features/discovery/presentation/online_track_actions.dart';

import '../../core/shared/widgets/scrollbar_drag.dart';
import 'data/fake_itunes.dart';

void main() {
  Future<void> openSheet(WidgetTester tester, int count, {ArtistMetadataApi? api}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        if (api != null)
          artistMetadataApiProvider.overrideWithValue(api)
        else
          albumTracksProvider.overrideWith((ref, id) async =>
              [for (int i = 0; i < count; i++) OnlineTrackResult(title: 'Piste $i', artist: 'Artiste')]),
        localTrackMatchProvider.overrideWith((ref, query) async => null),
        previewPlayerControllerProvider.overrideWithBuild((_, __) => null),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => AlbumTracksSheet.show(
                  context, const AlbumGroup(album: 'Album', releaseYear: 2001, tracks: [], collectionId: 7)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('fixed-height rows, and the scrollbar thumb reaches the last track', (tester) async {
    await openSheet(tester, 100);
    expect(tester.widget<ListView>(find.byType(ListView)).itemExtent,
        TrackRow.extentOf(tester.element(find.byType(TrackRow).first)));
    expect(find.text('Piste 99'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.text('Piste 99'), findsOneWidget);
  });

  testWidgets('dragging the list up makes the sheet grow', (tester) async {
    await openSheet(tester, 100);
    final double before = tester.getSize(find.byType(AlbumTracksSheet)).height;

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(AlbumTracksSheet)).height, greaterThan(before));
  });

  testWidgets('no answer online: a plain message, and « Réessayer » asks again', (tester) async {
    final FakeItunes itunes = FakeItunes()..failLookup = true;
    await openSheet(tester, 0, api: itunes.api());

    expect(find.text('Pas de réponse du catalogue en ligne.'), findsOneWidget);
    expect(find.textContaining('DioException'), findsNothing);
    expect(itunes.requests, hasLength(1));

    itunes
      ..failLookup = false
      ..lookup = '{"results":[{"wrapperType":"track","trackName":"Retrouvé","artistName":"Artiste"}]}';
    await tester.tap(find.text('Réessayer'));
    await tester.pumpAndSettle();

    expect(find.text('Retrouvé'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no track: the message, no scrollbar', (tester) async {
    await openSheet(tester, 0);
    expect(find.text('Aucun titre trouvé pour cet album.'), findsOneWidget);
    expect(find.byType(RawScrollbar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
