import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/shared/widgets/online_track_row.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';

void main() {
  /// [preview] : l'extrait en cours de lecture.
  Future<void> pump(WidgetTester tester, OnlineTrackResult track, {VoidCallback? onAdd, String? preview}) =>
      tester.pumpWidget(ProviderScope(
        overrides: [previewPlayerControllerProvider.overrideWithBuild((_, __) => preview)],
        child: MaterialApp(home: Scaffold(body: OnlineTrackRow(track: track, onAdd: onAdd))),
      ));

  testWidgets('is the common row: artist, album and year underneath', (tester) async {
    await pump(
      tester,
      const OnlineTrackResult(
          title: 'Flash', artist: 'Queen', album: 'Flash Gordon', releaseYear: 1980, isExplicit: true),
    );
    final TrackRow row = tester.widget(find.byType(TrackRow));
    expect((row.title, row.subtitle, row.note), ('Flash', 'Queen · Flash Gordon · 1980', 'explicite'));
    expect(row.trailing, isNull);
  });

  testWidgets('has an excerpt button and an add button only when they can work', (tester) async {
    const OnlineTrackResult track = OnlineTrackResult(title: 'Flash', artist: 'Queen', previewUrl: 'https://e/x.m4a');
    int added = 0;
    await pump(tester, track, onAdd: () => added++);
    expect(find.byTooltip('Écouter un extrait (20-30 s)'), findsOneWidget);
    await tester.tap(find.byTooltip('Ajouter à une playlist'));
    expect(added, 1);

    await pump(tester, track, preview: track.previewUrl);
    await tester.pump();
    expect(find.byTooltip('Ajouter à une playlist'), findsNothing);
  });

  testWidgets('can be tapped when something is to be done with it', (tester) async {
    int taps = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: OnlineTrackRow(track: const OnlineTrackResult(title: 'Flash', artist: 'Queen'), onTap: () => taps++),
        ),
      ),
    ));
    await tester.tap(find.text('Flash'));
    expect(taps, 1);
  });

  testWidgets('the excerpt being played can be stopped', (tester) async {
    const OnlineTrackResult track = OnlineTrackResult(title: 'Flash', artist: 'Queen', previewUrl: 'https://e/x.m4a');
    await pump(tester, track, preview: track.previewUrl);
    expect(find.byTooltip('Arrêter l\'extrait'), findsOneWidget);
  });
}
