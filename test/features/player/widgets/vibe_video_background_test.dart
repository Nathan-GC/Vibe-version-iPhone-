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

  int givenUp = 0;
  setUp(() => givenUp = 0);

  Widget background({required bool visible}) => MaterialApp(
        home: TickerMode(
          enabled: visible,
          child: VibeVideoBackground(
            videoPath: '/v/fond.mp4',
            onUnreadable: () => givenUp++,
            child: const SizedBox.expand(),
          ),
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

  testWidgets('a video behind the buttons does not keep the screen on', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install();
    await tester.pumpWidget(background(visible: true));
    await settle(tester);

    expect(video.keepsScreenOn, isFalse);
    await unmount(tester);
  });

  testWidgets('a lost decoder is asked for again', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install();
    await tester.pumpWidget(background(visible: true));
    await settle(tester);

    video.fail();
    await settle(tester);

    expect(video.opened, hasLength(2));
    expect(video.disposed, 1);
    expect(video.playing, isTrue);
    expect(givenUp, 0);
    await unmount(tester);
  });

  testWidgets('a video that cannot be read is given up after three tries', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install()..unreadable = true;
    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    await settle(tester);

    expect(video.opened, hasLength(3));
    expect(video.disposed, 3);
    expect(givenUp, 1);
    await unmount(tester);
  });

  testWidgets('a decoder lost on a hidden tab is asked for again when coming back', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install();
    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    await tester.pumpWidget(background(visible: false));

    video.fail();
    await settle(tester);
    expect(video.opened, hasLength(1));

    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    expect(video.opened, hasLength(2));
    expect(video.playing, isTrue);
    await unmount(tester);
  });

  testWidgets('a decoder taken by another app is asked for again when Vibe is back, not before', (tester) async {
    final FakeVideoPlayer video = FakeVideoPlayer.install();
    await tester.pumpWidget(background(visible: true));
    await settle(tester);
    for (final AppLifecycleState state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }

    video.fail();
    await settle(tester);
    expect(video.opened, hasLength(1));

    for (final AppLifecycleState state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
    expect(video.opened, hasLength(2));
    expect(video.playing, isTrue);
    await unmount(tester);
  });
}
