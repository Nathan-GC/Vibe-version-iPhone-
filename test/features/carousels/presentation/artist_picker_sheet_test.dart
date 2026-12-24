import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/carousels/presentation/artist_picker_sheet.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/playlist_artist_candidate.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        artistsForPlaylistProvider.overrideWith((ref, id) async => [
              // Zéros : l'ordre alphabétique de la feuille suit alors les numéros.
              for (int i = 0; i < 60; i++)
                PlaylistArtistCandidate(
                    artistName: 'Artiste ${'$i'.padLeft(2, '0')}', totalTracks: 3, missingTracks: 3),
            ]),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showArtistPickerSheet(
                  context, const Carousel(id: 'c', kind: CarouselKind.artists, title: 'Rock', position: 0)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('dragging the scrollbar thumb reaches the last artist, checkbox clear of the thumb', (tester) async {
    await openSheet(tester);
    expect(find.text('Artiste 59'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.text('Artiste 59'), findsOneWidget);
    expectClearOfThumb(tester, find.byType(Checkbox).last);
    await teardownTree(tester);
  });

  testWidgets('each artist shows a cover instead of a silhouette', (tester) async {
    await openSheet(tester);
    expect(find.byType(TrackCover), findsWidgets);
    expect(find.byType(CircleAvatar), findsNothing);
    await teardownTree(tester);
  });

  testWidgets('text x2 on 360 x 640: no overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openSheet(tester);
    expect(tester.takeException(), isNull);
    await teardownTree(tester);
  });

  testWidgets('a new search starts again from the top of the list', (tester) async {
    await openSheet(tester);
    await dragThumbToBottom(tester);
    await tester.enterText(find.byType(TextField), 'artiste');
    await tester.pumpAndSettle();
    expect(find.text('Artiste 00'), findsOneWidget);
    await teardownTree(tester);
  });
}
