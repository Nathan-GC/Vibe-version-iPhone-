import 'dart:async';

import 'package:just_audio/just_audio.dart';

/// Faux moteur audio : un chargement prend [loadDelay] et, comme just_audio,
/// un nouveau `setAudioSource` interrompt celui en cours
/// (PlayerInterruptedException). [loaded] = piste réellement dans le lecteur,
/// donc celle qu'on entend.
class FakeAudioPlayer implements AudioPlayer {
  static const Duration loadDelay = Duration(milliseconds: 30);

  /// Chemins demandés, dans l'ordre.
  final List<String> requested = [];

  /// Chemins ou adresses dont le chargement échoue.
  final Set<String> unreadable = {};

  /// Tout échoue : carte mémoire retirée, autorisation reprise.
  bool nothingReadable = false;

  String? loaded;
  ClippingAudioSource? source;
  int _generation = 0;
  final StreamController<PlayerState> _states = StreamController<PlayerState>.broadcast();
  final StreamController<PlayerException> _errors = StreamController<PlayerException>.broadcast();

  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) {
    final ClippingAudioSource clip = audioSource as ClippingAudioSource;
    return _open(clip.child.uri.path, initialPosition, clip);
  }

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) =>
      _open(url, initialPosition, null);

  @override
  Future<Duration?> setFilePath(String filePath, {Duration? initialPosition, bool preload = true, dynamic tag}) =>
      _open(filePath, initialPosition, null);

  Future<Duration?> _open(String path, Duration? initialPosition, ClippingAudioSource? clip) async {
    final int generation = ++_generation;
    requested.add(path);
    await Future<void>.delayed(loadDelay);
    if (generation != _generation) throw PlayerInterruptedException('Loading interrupted');
    if (nothingReadable || unreadable.contains(path)) throw PlayerException(0, 'Source error', 0);
    loaded = path;
    source = clip;
    position = initialPosition ?? Duration.zero;
    _states.add(PlayerState(playing, ProcessingState.ready));
    return null;
  }

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;

  @override
  Stream<PlayerException> get errorStream => _errors.stream;

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  bool playing = false;

  /// Comme just_audio : `playing` change aussitôt, l'événement suit.
  void _setPlaying(bool value) {
    playing = value;
    _states.add(PlayerState(value, ProcessingState.ready));
  }

  /// Comme just_audio, ne rend la main qu'à la pause ou à la fin du titre.
  Completer<void>? _playing;

  @override
  Future<void> play() async {
    if (playing) return;
    _setPlaying(true);
    await (_playing = Completer<void>()).future;
  }

  void _releasePlay() {
    _playing?.complete();
    _playing = null;
  }

  @override
  Future<void> pause() async {
    _setPlaying(false);
    _releasePlay();
  }

  /// Nombre de libérations explicites du lecteur natif.
  int stops = 0;

  @override
  Future<void> stop() async {
    stops++;
    _generation++;
    playing = false;
    _states.add(PlayerState(false, ProcessingState.idle));
    _releasePlay();
  }

  /// Fin du titre. `playing` reste ce qu'il était.
  void complete() => _states.add(PlayerState(playing, ProcessingState.completed));

  /// Erreur en cours de titre : just_audio libère le lecteur natif mais garde
  /// `playing`.
  void failWhilePlaying() {
    loaded = null;
    _states.add(PlayerState(playing, ProcessingState.idle));
    _errors.add(PlayerException(1, 'MediaCodecAudioRenderer error', 0));
  }

  @override
  Duration position = Duration.zero;

  Duration? seekedTo;

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekedTo = position;
    this.position = position ?? Duration.zero;
  }

  @override
  double volume = 1.0;

  @override
  Future<void> setVolume(double volume) async => this.volume = volume;

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
