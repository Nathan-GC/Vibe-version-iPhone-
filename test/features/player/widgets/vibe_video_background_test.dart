import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/features/player/widgets/vibe_video_background.dart';
import 'package:video_player/video_player.dart';

import '../../../support/fake_video_player.dart';

void main() {
  const VideoPlayerValue base = VideoPlayerValue(duration: Duration(seconds: 5), isInitialized: true);

  test('a completed, stopped video must be restarted to keep looping', () {
    expect(videoNeedsLoopRestart(base.copyWith(isCompleted: true, isPlaying: false)), isTrue);
  });

  test('a playing, paused-midway or uninitialised video is left alone', () {
    expect(videoNeedsLoopRestart(base.copyWith(isPlaying: true)), isFalse);
    expect(videoNeedsLoopRestart(base), isFalse);
    expect(videoNeedsLoopRestart(const VideoPlayerValue.uninitialized()), isFalse);
  });

  Widget background({required bool visible}) => MaterialApp(
        home: TickerMode(
          enabled: visible,
          child: const VibeVideoBackground(videoPath: '/v/fond.mp4', child: SizedBox.expand()),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('a video loaded while hidden waits to be shown before playing', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install()..holdInitialization = true;
    await tester.pumpWidget(background(visible: true));
    await tester.pumpWidget(background(visible: false));

    video.initialize();
    await settle(tester);
    expect(video.plays, 0);

    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    expect(video.playing, isTrue);
    await unmount(tester);
  });

  testWidgets('the loop restart does not start a hidden video again', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install();
    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    await tester.pumpWidget(background(visible: false));
    await settle(tester);

    video.complete();
    await settle(tester);

    expect(video.playing, isFalse);
    await unmount(tester);
  });
}
