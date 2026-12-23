import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/duplicate_track_group.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/library/presentation/duplicate_tracks_screen.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';

void main() {
  Track track(String id, String path, int seconds) => Track(
        id: id,
        title: 'Nightcall',
        album: '',
        artists: const ['Kavinsky'],
        durationSeconds: seconds,
        filePath: path,
        coverArtPath: '',
        releaseYear: 0,
        tags: const [],
        bpm: 120,
        playCount: 0,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
        createdAt: DateTime(2026),
        trackNumber: 0,
        discNumber: 0,
        trackCount: 0,
        enrichmentAttempts: 0,
        enrichmentStatus: EnrichmentStatus.pending,
        lastModifiedEpochMs: 0,
        identityLocked: false,
        overwriteOnEnrich: false,
        releaseDate: '',
      );

  testWidgets('each version shows its duration (mm:ss) next to its file path', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        previewPlayerControllerProvider.overrideWithValue(null),
        duplicateTrackGroupsProvider.overrideWith((ref) => Stream.value([
              DuplicateTrackGroup(
                title: 'Nightcall',
                artist: 'Kavinsky',
                tracks: [
                  track('n', '/music/Nightcall (Drive OST).mp3', 257),
                  track('n~2', '/music/Nightcall.mp3', 179)
                ],
              ),
            ])),
      ],
      child: const MaterialApp(home: DuplicateTracksScreen()),
    ));
    await tester.pump();

    expect(find.textContaining('4:17 · /music/Nightcall (Drive OST).mp3', findRichText: true), findsOneWidget);
    expect(find.textContaining('2:59 · /music/Nightcall.mp3', findRichText: true), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Durée 2 minutes 59 secondes, fichier /music/Nightcall.mp3')), findsOneWidget);
    semantics.dispose();
  });

  Future<void> pumpGroups(WidgetTester tester, List<DuplicateTrackGroup> groups, {String? previewing}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        previewPlayerControllerProvider.overrideWithValue(previewing),
        duplicateTrackGroupsProvider.overrideWith((ref) => Stream.value(groups)),
      ],
      child: const MaterialApp(home: DuplicateTracksScreen()),
    ));
    await tester.pumpAndSettle();
  }

  DuplicateTrackGroup group(int i) => DuplicateTrackGroup(
        title: 'Titre $i',
        artist: 'Artiste',
        tracks: [track('a$i', '/music/a$i.mp3', 100), track('b$i', '/music/b$i.mp3', 101)],
      );

  testWidgets('dragging the scrollbar thumb reaches the last duplicate group', (tester) async {
    await pumpGroups(tester, [for (int i = 0; i < 30; i++) group(i)]);
    expect(find.text('Titre 29 — Artiste'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.textContaining('/music/b29.mp3', findRichText: true), findsOneWidget);
  });

  testWidgets('each version shows its cover, with the listening icon over it while previewing', (tester) async {
    await pumpGroups(tester, [group(0)], previewing: '/music/a0.mp3');
    expect(find.byType(TrackCover), findsNWidgets(2));
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
    final Rect icon = tester.getRect(find.byIcon(Icons.graphic_eq));
    expect(tester.getRect(find.byType(TrackCover).first).contains(icon.center), isTrue);
  });

  testWidgets('no duplicate: the message, no scrollbar', (tester) async {
    await pumpGroups(tester, const []);
    expect(find.text('Aucun doublon — chaque morceau est unique.'), findsOneWidget);
    expect(find.byType(RawScrollbar), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('200 % text on a 360 dp screen: no overflow, buttons clear of the thumb', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpGroups(tester, [group(0)]);
    expect(tester.takeException(), isNull);
    expectClearOfThumb(tester, find.byType(Wrap).first);
  });
}
