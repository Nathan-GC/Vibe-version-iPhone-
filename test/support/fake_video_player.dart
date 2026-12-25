import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:material_ui/material_ui.dart';
// Déjà tiré par video_player : importé pour le remplacer en test, sans dépendance de plus.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

/// Lecteur vidéo sans plateforme : retient s'il joue et où il va, laisse annoncer
/// la fin de la vidéo ou une panne.
class FakeVideoPlayer extends VideoPlayerPlatform {
  bool playing = false;
  int plays = 0;

  /// Retient l'initialisation tant que le test ne l'a pas libérée.
  bool holdInitialization = false;

  /// Vidéo illisible : chaque lecteur échoue à s'initialiser.
  bool unreadable = false;

  Size size = const Size(100, 100);
  Duration duration = const Duration(seconds: 5);
  Duration position = Duration.zero;
  final List<Duration> seeks = [];

  /// Vidéos ouvertes, dans l'ordre, et combien ont été libérées.
  final List<String?> opened = [];
  int disposed = 0;

  /// Demandé par la dernière vidéo ouverte.
  bool? keepsScreenOn;

  /// Un flux par lecteur : le dernier créé est celui dont parlent [initialize],
  /// [complete] et [fail].
  final List<StreamController<VideoEvent>> _events = [];

  static FakeVideoPlayer install() {
    final FakeVideoPlayer fake = FakeVideoPlayer();
    VideoPlayerPlatform.instance = fake;
    return fake;
  }

  void initialize() =>
      _events.last.add(VideoEvent(eventType: VideoEventType.initialized, duration: duration, size: size));

  void complete() => _events.last.add(VideoEvent(eventType: VideoEventType.completed));

  /// Le décodeur lâche, ou le fichier ne se lit pas.
  void fail() => _events.last.addError(PlatformException(code: 'VideoError', message: 'decoder lost'));

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    opened.add(options.dataSource.uri);
    // `onCancel` : sans lui, l'attente de `cancel()` ne finit jamais sous `pump`.
    _events.add(StreamController<VideoEvent>(onCancel: () async {}));
    if (unreadable) {
      fail();
    } else if (!holdInitialization) {
      initialize();
    }
    return _events.length - 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId].stream;

  @override
  Future<void> play(int playerId) async {
    playing = true;
    plays++;
  }

  @override
  Future<void> pause(int playerId) async => playing = false;

  @override
  Future<void> dispose(int playerId) async {
    disposed++;
    playing = false;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    seeks.add(position);
    this.position = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => position;

  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(int playerId, bool preventsDisplaySleep) async {
    keepsScreenOn = preventsDisplaySleep;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) => const SizedBox.expand();
}
