import 'dart:async';

import 'package:material_ui/material_ui.dart';
// Déjà tiré par video_player : importé pour le remplacer en test, sans dépendance de plus.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Lecteur vidéo sans plateforme : retient s'il joue, et laisse annoncer la fin
/// de la vidéo.
class FakeVideoPlayer extends VideoPlayerPlatform {
  bool playing = false;
  int plays = 0;

  /// Retient l'initialisation tant que le test ne l'a pas libérée.
  bool holdInitialization = false;

  final StreamController<VideoEvent> _events = StreamController<VideoEvent>();

  static FakeVideoPlayer install() {
    final FakeVideoPlayer fake = FakeVideoPlayer();
    VideoPlayerPlatform.instance = fake;
    return fake;
  }

  void initialize() => _events.add(VideoEvent(
        eventType: VideoEventType.initialized,
        duration: const Duration(seconds: 5),
        size: const Size(100, 100),
      ));

  void complete() => _events.add(VideoEvent(eventType: VideoEventType.completed));

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    if (!holdInitialization) initialize();
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events.stream;

  @override
  Future<void> play(int playerId) async {
    playing = true;
    plays++;
  }

  @override
  Future<void> pause(int playerId) async => playing = false;

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(int playerId, bool preventsDisplaySleep) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();
}
