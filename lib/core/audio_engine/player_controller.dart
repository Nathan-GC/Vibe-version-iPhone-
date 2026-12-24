import 'dart:async';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../diagnostics/error_journal.dart';
import '../shared/stored_setting.dart';
import '../storage/database/app_database.dart';
import '../storage/database/track_repository.dart';
import 'audio_interruption_policy.dart';
import 'player_state_storage.dart';
import 'queue_controller.dart';

/// `interrupted` : coupée par un appel ou l'assistant, la lecture repartira
/// seule (voir [AudioInterruptionPolicy.onHold]). À l'écran, comme une pause.
/// `idle` avec un titre : aucun fichier de la file n'a pu être lu.
enum PlaybackStatus { idle, playing, paused, interrupted }

/// 3 modes de lecture de la Queue (bouton dédié du Player) : `playlistOrder`
/// suit l'ordre affiché dans l'onglet Queue, `shuffle` le mélange (voir
/// QueueController.shuffle), `repeatOne` reboucle indéfiniment le morceau
/// courant à sa fin plutôt que d'avancer — un "suivant"/"précédent" manuel
/// reste toujours possible dans les 3 modes.
enum PlayerRepeatMode { playlistOrder, shuffle, repeatOne }

class PlayerSnapshot {
  const PlayerSnapshot({
    required this.status,
    this.currentTrack,
    this.currentPlaylistId,
    this.repeatMode = PlayerRepeatMode.playlistOrder,
  });

  final PlaybackStatus status;
  final Track? currentTrack;
  final String? currentPlaylistId;
  final PlayerRepeatMode repeatMode;

  PlayerSnapshot copyWith({
    PlaybackStatus? status,
    Track? currentTrack,
    String? currentPlaylistId,
    PlayerRepeatMode? repeatMode,
  }) {
    return PlayerSnapshot(
      status: status ?? this.status,
      currentTrack: currentTrack ?? this.currentTrack,
      currentPlaylistId: currentPlaylistId ?? this.currentPlaylistId,
      repeatMode: repeatMode ?? this.repeatMode,
    );
  }
}

/// Moteur audio natif unique de l'app, isolé dans son propre provider pour
/// pouvoir être remplacé par un faux lecteur dans les tests du
/// [PlayerController].
///
/// `handleInterruptions: false` (Lot 1.2) : le focus audio est géré par le
/// seul [PlayerController] (voir [AudioInterruptionPolicy]). Laissés actifs,
/// les deux écouteurs se marchaient dessus — selon leur ordre d'appel, la
/// pause de l'un effaçait la reprise automatique prévue par l'autre.
final Provider<AudioPlayer> audioPlayerProvider = Provider<AudioPlayer>((ref) {
  final AudioPlayer player = AudioPlayer(handleInterruptions: false);
  ref.onDispose(player.dispose);
  return player;
});

/// Passé ce nombre de secondes, « précédent » relance le titre en cours au lieu
/// de passer au titre d'avant. 0 : toujours le titre d'avant.
final previousRestartSecondsProvider =
    NotifierProvider<StoredSetting<int>, int>(() => StoredSetting('player.previous_restart_seconds', 3));

/// Où en est le moteur avec le titre affiché.
enum _Source { none, loading, ready }

final NotifierProvider<PlayerController, PlayerSnapshot> playerControllerProvider =
    NotifierProvider<PlayerController, PlayerSnapshot>(PlayerController.new);

/// Lecteur : joue la file en sautant les silences de début et de fin, avance
/// seul en fin de titre, et retient la session pour la retrouver au prochain
/// lancement. Vit aussi longtemps que l'app, avec ou sans service de
/// notification.
class PlayerController extends Notifier<PlayerSnapshot> {
  late final AudioPlayer _player = ref.read(audioPlayerProvider);
  final PlayerStateStorage _storage = PlayerStateStorage();
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;
  StreamSubscription<Track?>? _shownTrackSub;
  final AudioInterruptionPolicy _interruptionPolicy = AudioInterruptionPolicy();

  /// Essais d'affilée avant de renoncer : au-delà, c'est tout le stockage qui
  /// manque, et chaque échec recrée un lecteur natif.
  static const int maxUnreadable = 10;

  /// Volume pendant qu'une autre app parle par-dessus (notification, GPS).
  static const double duckVolume = 0.3;

  /// Durée du fondu d'entrée à la reprise après une interruption.
  static const Duration resumeFadeIn = Duration(milliseconds: 600);

  /// Volume normal du moment : [duckVolume] pendant un duck, sinon plein.
  double _baseVolume = 1.0;

  /// Jeton du fondu en cours : tout autre réglage de volume l'annule.
  int _fadeToken = 0;

  _Source _source = _Source.none;

  /// Ce qu'il faudra faire du titre une fois chargé : suit les Lecture et les
  /// Pause demandées pendant le chargement, ou pendant le lancement de l'app.
  bool _playWhenLoaded = false;

  /// Rang du titre affiché : chargé, en train de charger, ou visé par un zap
  /// (chaque appui repart de lui, jamais d'un titre encore en chargement).
  int _index = -1;
  int _loadToken = 0;

  /// Titres d'affilée tombés en erreur dès leur début.
  int _brokenInARow = 0;

  /// File telle que déjà enregistrée, pour ne pas la réécrire à chaque titre.
  List<Track>? _savedQueue;

  /// Anti-rebond de Suivant/Précédent : un seul chargement audio une fois les
  /// appuis stabilisés.
  Timer? _skipDebounce;
  static const Duration skipDebounce = Duration(milliseconds: 200);

  bool get _zapping => _skipDebounce?.isActive ?? false;

  @override
  PlayerSnapshot build() {
    final StreamSubscription<PlayerState> stateSub = _player.playerStateStream.listen((playerState) {
      if (playerState.processingState == ProcessingState.completed) {
        _onTrackCompleted();
      } else {
        _syncStatus();
      }
    });
    final StreamSubscription<PlayerException> errorSub = _player.errorStream.listen(_onPlaybackError);
    ref.onDispose(() {
      stateSub.cancel();
      errorSub.cancel();
      _shownTrackSub?.cancel();
      _interruptionSub?.cancel();
      _becomingNoisySub?.cancel();
      _skipDebounce?.cancel();
    });

    // Chargé dès l'ouverture : [previous] le lit sans pouvoir attendre.
    ref.listen(previousRestartSecondsProvider, (_, __) {});

    Future.microtask(_restoreLastSession);
    unawaited(_configureAudioSession());
    return const PlayerSnapshot(status: PlaybackStatus.idle);
  }

  /// Audio Focus (Étape 5, Lot 1.2) : `music()` = focus `gain` + usage media
  /// (Android), catégorie `playback` (iOS). Baisse le volume sous une
  /// notification, met en pause pendant un appel puis reprend en fondu (voir
  /// [AudioInterruptionPolicy]) — la reprise automatique après une
  /// interruption transitoire EST le comportement officiel de Vibe Player
  /// (QA, batterie Robustesse Système, Section 1), contrairement à une pause
  /// manuelle qui reste silencieuse. Casque débranché : pause, sans reprise.
  ///
  /// iOS : AVFoundation ne reprend jamais seul, la reprise passe par la même
  /// règle (fin d'interruption avec `shouldResume`) ; lecture écran verrouillé
  /// et interrupteur silencieux via `UIBackgroundModes: audio` (Info.plist).
  ///
  /// `androidWillPauseWhenDucked` reste à `false` (défaut de `music()`,
  /// arbitrage v1.3.5) : Android 8+ baisse puis remonte lui-même le volume
  /// sous une notification, sans couper la lecture. À `true`, `audio_session`
  /// transforme ce signal en PAUSE : coupure à chaque notification.
  Future<void> _configureAudioSession() async {
    final AudioSession session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    _interruptionSub = session.interruptionEventStream.listen(onAudioInterruption);
    _becomingNoisySub = session.becomingNoisyEventStream.listen((_) => pause());
  }

  @visibleForTesting
  void onAudioInterruption(AudioInterruptionEvent event) {
    final InterruptionAction action = _interruptionPolicy.onEvent(event, isPlaying: _isPlaying);
    // Fin d'un duck, ou de l'appel qui l'a écourté : plus personne ne parle.
    if (!event.begin) _baseVolume = 1.0;
    switch (action) {
      case InterruptionAction.duck:
        _baseVolume = duckVolume;
        _restoreVolume();
      case InterruptionAction.unduck:
        _restoreVolume();
      case InterruptionAction.pause:
        _playWhenLoaded = false;
        unawaited(_player.pause());
        _restoreVolume();
      case InterruptionAction.resume:
        _playWhenLoaded = true;
        unawaited(_resumeWithFadeIn());
      case InterruptionAction.none:
        break;
    }
    // Une attente qui se termine sans reprise n'a aucun événement du moteur.
    _syncStatus();
  }

  /// La musique attend la fin d'un extrait comme celle d'un appel : annoncée
  /// « en attente », elle garde le service de premier plan sans lequel Android
  /// l'empêcherait de repartir écran éteint.
  void holdForPreview() => onAudioInterruption(AudioInterruptionEvent(true, AudioInterruptionType.pause));

  void endPreview() => onAudioInterruption(AudioInterruptionEvent(false, AudioInterruptionType.pause));

  /// Pendant un chargement, le moteur s'arrête et repart : seule compte
  /// l'intention. Sinon just_audio fait foi, à jour dès `play()` et `pause()`.
  bool get _isPlaying => _source == _Source.loading ? _playWhenLoaded : _player.playing;

  PlaybackStatus get _status => _isPlaying
      ? PlaybackStatus.playing
      : (_interruptionPolicy.onHold ? PlaybackStatus.interrupted : PlaybackStatus.paused);

  void _syncStatus() {
    // Rien de chargé : l'état affiché a été posé exprès.
    if (_source == _Source.none || _status == state.status) return;
    state = state.copyWith(status: _status);
  }

  /// Reprise "fluide" : repart du silence jusqu'à [_baseVolume] en
  /// [resumeFadeIn] plutôt que de revenir d'un coup à plein volume.
  Future<void> _resumeWithFadeIn() async {
    if (_source != _Source.ready || _player.playing) return;
    final int token = ++_fadeToken;
    // Aucun `await` avant `play()` : une nouvelle interruption arrivée entre
    // les deux trouverait le lecteur à l'arrêt, donc rien à couper, et la
    // musique repartirait par-dessus l'assistant.
    unawaited(_player.setVolume(0));
    unawaited(_player.play());
    const int steps = 10;
    for (int step = 1; step <= steps; step++) {
      await Future<void>.delayed(resumeFadeIn ~/ steps);
      if (token != _fadeToken || !ref.mounted) return;
      await _player.setVolume(_baseVolume * step / steps);
    }
  }

  /// Annule un fondu en cours et remet aussitôt le volume normal — sans quoi
  /// un Play/Pause pendant le fondu pourrait laisser le lecteur muet.
  void _restoreVolume() {
    _fadeToken++;
    if (_player.volume != _baseVolume) unawaited(_player.setVolume(_baseVolume));
  }

  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;

  /// Zéro tant que le titre affiché n'est pas celui du moteur.
  Duration get position => _zapping || _source == _Source.loading ? Duration.zero : _player.position;

  /// Déplacement manuel sur la barre de progression (Étape 3).
  Future<void> seek(Duration position) async {
    await _player.seek(position);
    // La même photo, mais neuve : la notification relit la position.
    if (ref.mounted) state = state.copyWith();
  }

  /// Joue [tracks] à partir de [startIndex]. En mode Aléatoire, la file est
  /// mélangée tout de suite, le titre demandé en tête.
  Future<void> playPlaylist(String playlistId, List<Track> tracks, {int startIndex = 0}) async {
    if (tracks.isEmpty) return;
    final QueueController queue = ref.read(queueControllerProvider.notifier)..restore(tracks);
    int index = startIndex.clamp(0, tracks.length - 1);
    if (state.repeatMode == PlayerRepeatMode.shuffle) {
      queue.shuffle(keepFirst: tracks[index].id);
      index = 0;
    }
    await playTrackAt(index, playlistId: playlistId);
  }

  /// Fait avancer cycliquement le mode de lecture : ordre de la playlist ->
  /// aléatoire -> répétition du titre -> ordre de la playlist. La file change
  /// d'ordre aussitôt : celle qu'on affiche est toujours celle qu'on joue.
  Future<void> cycleRepeatMode() async {
    final PlayerRepeatMode next = switch (state.repeatMode) {
      PlayerRepeatMode.playlistOrder => PlayerRepeatMode.shuffle,
      PlayerRepeatMode.shuffle => PlayerRepeatMode.repeatOne,
      PlayerRepeatMode.repeatOne => PlayerRepeatMode.playlistOrder,
    };
    final QueueController queue = ref.read(queueControllerProvider.notifier);
    if (next == PlayerRepeatMode.shuffle) queue.shuffle(keepFirst: state.currentTrack?.id);
    if (state.repeatMode == PlayerRepeatMode.shuffle) queue.unshuffle();
    _index = _rankOf(state.currentTrack?.id);
    state = state.copyWith(repeatMode: next);
    _save();
  }

  int _rankOf(String? trackId) => ref.read(queueControllerProvider).indexWhere((t) => t.id == trackId);

  Future<void> playTrackAt(int startIndex, {String? playlistId}) =>
      _load(startIndex, playlistId: playlistId, autoplay: true);

  /// Affiche le titre de rang [index], le charge, et le lance si [autoplay]. Un
  /// fichier illisible (effacé, déplacé, abîmé hors de l'app) laisse la place à
  /// son voisin, dans le sens de [step].
  Future<void> _load(
    int index, {
    required bool autoplay,
    int step = 1,
    String? playlistId,
    Duration? from,
  }) async {
    final List<Track> queue = ref.read(queueControllerProvider);
    if (index < 0 || index >= queue.length) return;
    // Jeton pris avant tout `await` : un appel plus récent (titre touché, autre
    // playlist, zap) rend celui-ci périmé, où qu'il en soit.
    final int token = ++_loadToken;
    bool outdated() => token != _loadToken || !ref.mounted;
    _skipDebounce?.cancel();
    // Une lecture demandée ne doit plus rien à l'appel ou à l'extrait en cours.
    if (autoplay) _interruptionPolicy.cancelResume();
    final Track wanted = queue[index];
    final String? leaving = state.currentPlaylistId;
    _source = _Source.loading;
    _playWhenLoaded = autoplay;
    _index = index;
    state = state.copyWith(status: _status, currentTrack: wanted, currentPlaylistId: playlistId);

    // Lot 1.1 : `stop()` détruit le lecteur natif et les sources qu'il garde en
    // mémoire depuis sa création. Recréé au chargement suivant, en ~100 ms.
    if (playlistId != null && leaving != null && leaving != playlistId) {
      await _player.stop();
      if (outdated()) return;
    }

    Track track = wanted;
    for (int attempt = 0; attempt < maxUnreadable; attempt++) {
      try {
        // Relu en base : son nom ou son fichier a pu changer depuis le lancement.
        track = _latest(track, await ref.read(trackRepositoryProvider).findById(track.id));
        if (outdated()) return;
        await _player.setAudioSource(_sourceOf(track), initialPosition: from);
      } catch (error, stack) {
        // Interrompu par un chargement plus récent : pas un fichier illisible.
        if (outdated()) return;
        recordError('Lecture', error, stack);
        from = null;
        // File relue : mélangée ou réduite, peut-être, pendant l'essai.
        final List<Track> now = ref.read(queueControllerProvider);
        if (now.isEmpty) break;
        track = now[(_rankOf(track.id) + step) % now.length];
        if (track.id == wanted.id) break;
        continue;
      }
      if (outdated()) return;

      _source = _Source.ready;
      _index = _rankOf(track.id);
      if (_playWhenLoaded) {
        // Sans `await` : `play()` ne rend la main qu'à la fin du titre.
        unawaited(_player.play());
        unawaited(ref.read(trackRepositoryProvider).recordPlay(track.id));
      }
      state = state.copyWith(status: _status, currentTrack: track);
      _follow(track.id);
      _save();
      return;
    }
    await _giveUp(wanted);
  }

  AudioSource _sourceOf(Track track) => ClippingAudioSource(
        child: AudioSource.uri(Uri.file(track.filePath)),
        start: Duration(milliseconds: track.trimStartMs),
        end: track.playbackEnd,
      );

  /// Rien de lisible : vraie pause. Restée « en lecture », l'app garderait le
  /// téléphone éveillé sans un son. Lecture réessaie à partir de [shown].
  Future<void> _giveUp(Track shown) async {
    _source = _Source.none;
    _brokenInARow = 0;
    _index = _rankOf(shown.id);
    state = state.copyWith(status: PlaybackStatus.idle, currentTrack: shown);
    await _player.stop();
    await _player.seek(Duration.zero);
  }

  /// Erreur en cours de titre (fichier abîmé au milieu, effacé, sortie audio en
  /// échec) : just_audio libère son lecteur mais se dit toujours « en lecture ».
  void _onPlaybackError(PlayerException error) {
    // Un chargement raté est l'affaire de [_load], et un zap a déjà choisi la suite.
    if (_source != _Source.ready || _zapping) return;
    recordError('Lecture', error);
    _brokenInARow = _player.position < const Duration(seconds: 1) ? _brokenInARow + 1 : 0;
    _brokenInARow < maxUnreadable ? _advance() : unawaited(_giveUp(state.currentTrack!));
  }

  void _onTrackCompleted() {
    // Chargement ou zap en cours : c'est lui qui décide du titre suivant, et le
    // moteur peut encore annoncer la fin de la source qu'on remplace.
    if (_source != _Source.ready || _zapping) return;
    _brokenInARow = 0;
    if (state.repeatMode == PlayerRepeatMode.repeatOne) {
      unawaited(_load(_index, autoplay: _player.playing));
    } else {
      _advance();
    }
  }

  /// Titre suivant, le premier après le dernier (Section 3.1). En pause (barre
  /// tirée jusqu'au bout), il attend lui aussi.
  void _advance() {
    final int length = ref.read(queueControllerProvider).length;
    if (length > 0) unawaited(_load((_index + 1) % length, autoplay: _player.playing));
  }

  /// [now], sauf s'il n'a de neuf que son nombre d'écoutes : [shown], le même
  /// objet, ne fait rien redessiner. Comparés par le texte, `==` regarde si les
  /// listes d'artistes sont le même objet.
  static Track _latest(Track shown, Track? now) {
    if (now == null) return shown;
    final Track played = shown.copyWith(playCount: now.playCount, lastPlayedAt: Value(now.lastPlayedAt));
    return '$now' == '$played' ? shown : now;
  }

  /// Nom, artiste ou pochette corrigés pendant l'écoute : l'écran et la
  /// notification suivent.
  void _follow(String trackId) {
    _shownTrackSub?.cancel();
    _shownTrackSub = ref.read(trackRepositoryProvider).watchById(trackId).listen((now) {
      final Track? shown = state.currentTrack;
      if (shown?.id != trackId) return;
      final Track latest = _latest(shown!, now);
      if (!identical(latest, shown)) state = state.copyWith(currentTrack: latest);
    });
  }

  void _save() {
    final List<Track> queue = ref.read(queueControllerProvider);
    List<String> ids(List<Track>? tracks) => [for (final Track track in tracks ?? const []) track.id];
    final bool changed = !identical(queue, _savedQueue);
    _savedQueue = queue;
    unawaited(_storage.save(
      queueTrackIds: changed ? ids(queue) : null,
      orderedTrackIds: changed ? ids(ref.read(queueControllerProvider.notifier).ordered) : const [],
      currentTrackId: state.currentTrack?.id,
      currentPlaylistId: state.currentPlaylistId,
      repeatMode: state.repeatMode.name,
    ));
  }

  /// Morceaux sortis de la bibliothèque (fichier supprimé, liste noire) : le
  /// moteur ne doit plus jamais les lire. Retirés de la file ; si le morceau
  /// en cours en fait partie, la lecture passe au morceau suivant restant
  /// (le premier après la fin de la file), en gardant l'état lecture/pause,
  /// ou s'arrête si la file est vide.
  Future<void> removeTracks(Set<String> trackIds) async {
    final List<Track> before = ref.read(queueControllerProvider);
    if (!before.any((t) => trackIds.contains(t.id))) return;
    // Morceaux conservés avant la position courante = index, dans la file
    // réduite, du morceau qui suivait.
    final int next = before.take(math.max(0, _index)).where((t) => !trackIds.contains(t.id)).length;
    ref.read(queueControllerProvider.notifier).removeIds(trackIds);
    final int left = ref.read(queueControllerProvider).length;

    final String? currentId = state.currentTrack?.id;
    if (!trackIds.contains(currentId)) {
      _index = _rankOf(currentId);
      _save();
    } else if (left > 0) {
      await _load(next < left ? next : 0, autoplay: state.status == PlaybackStatus.playing);
    } else {
      _skipDebounce?.cancel();
      ++_loadToken;
      _source = _Source.none;
      _index = -1;
      _shownTrackSub?.cancel();
      state = PlayerSnapshot(status: PlaybackStatus.idle, repeatMode: state.repeatMode);
      _save();
      await _player.stop();
    }
  }

  /// Séparés de [togglePlayPause] pour la notification média (Étape 5) :
  /// `audio_service` appelle `play`/`pause` distinctement selon le bouton
  /// pressé, jamais un simple bascule.
  ///
  /// Commandes de l'utilisateur : annulent toute reprise automatique après
  /// interruption, et tout fondu en cours (voir [onAudioInterruption]).
  Future<void> play() async {
    _interruptionPolicy.cancelResume();
    _restoreVolume();
    _playWhenLoaded = true;
    // Session retrouvée, ou fichiers illisibles tout à l'heure.
    if (_source == _Source.none) return _load(_index, autoplay: true, from: _player.position);
    if (_source == _Source.ready && !_player.playing) unawaited(_player.play());
    _syncStatus();
  }

  Future<void> pause() async {
    _interruptionPolicy.cancelResume();
    _restoreVolume();
    _playWhenLoaded = false;
    // Déjà à l'arrêt pendant un appel : l'attente devient une vraie pause.
    if (!_player.playing) return _syncStatus();
    await _player.pause();
  }

  /// L'état affiché, pas celui du moteur : pendant un chargement, le bouton
  /// montre déjà « Pause ».
  Future<void> togglePlayPause() => state.status == PlaybackStatus.playing ? pause() : play();

  Future<void> next() async => _skip(1);

  /// Lot 2.1 : lecture entamée depuis plus de [previousRestartSecondsProvider]
  /// → relance le titre au début ; sinon titre précédent, et du premier titre on boucle
  /// sur le dernier de la file. Pendant un zap (piste visée pas encore
  /// démarrée), chaque appui recule d'un titre.
  Future<void> previous() async {
    final int seconds = ref.read(previousRestartSecondsProvider);
    if (seconds > 0 && position > Duration(seconds: seconds)) return seek(Duration.zero);
    _skip(-1);
  }

  /// Suivant/Précédent — boutons du Lecteur ET notification/écran verrouillé
  /// (PlaylistAudioHandler appelle ces mêmes méthodes). Chaque appui décale
  /// la cible aussitôt, l'affiche, et un seul chargement audio part une fois
  /// les appuis stabilisés ([skipDebounce]). "Précédent" depuis le premier titre
  /// boucle sur le dernier (Lot 2.1) et "Suivant" depuis le dernier revient au
  /// premier, dans les trois modes (comme la fin de piste, Section 3.1).
  void _skip(int step) {
    final List<Track> queue = ref.read(queueControllerProvider);
    if (queue.isEmpty) return;
    // `%` de Dart reste positif : bouclage aux deux bouts, y compris depuis -1.
    _index = (_index + step) % queue.length;
    state = state.copyWith(currentTrack: queue[_index]);
    _skipDebounce?.cancel();
    // [_index] lu au déclenchement : la file a pu être mélangée entre-temps.
    _skipDebounce = Timer(skipDebounce, () => _load(_index, autoplay: true, step: step));
  }

  /// Affiche la dernière session, en pause au début de son titre. Son fichier
  /// n'est ouvert qu'à la lecture : rien à attendre, rien à perdre s'il manque.
  Future<void> _restoreLastSession() async {
    final PersistedPlayerState? saved = await _storage.load();
    if (saved == null || !ref.mounted) return;
    final Map<String, Track> known = await ref.read(trackRepositoryProvider).findByIds(saved.queueTrackIds);
    // Une lecture lancée entre-temps passe avant.
    if (!ref.mounted || state.currentTrack != null) return;
    List<Track> resolve(List<String> ids) => [
          for (final String id in ids)
            if (known[id] case final Track track) track,
        ];
    final List<Track> queue = resolve(saved.queueTrackIds);
    if (queue.isEmpty) return;
    final PlayerRepeatMode mode =
        PlayerRepeatMode.values.asNameMap()[saved.repeatMode] ?? PlayerRepeatMode.playlistOrder;
    final List<Track> ordered = resolve(saved.orderedTrackIds);
    ref.read(queueControllerProvider.notifier).restore(
          queue,
          // Écrite à part : désaccordée de la file, elle la remplacerait par une autre.
          ordered: ordered.length == queue.length ? ordered : null,
        );
    _savedQueue = ref.read(queueControllerProvider);
    _index = math.max(0, _rankOf(saved.currentTrackId));
    state = PlayerSnapshot(
      status: PlaybackStatus.paused,
      currentTrack: queue[_index],
      currentPlaylistId: saved.currentPlaylistId,
      repeatMode: mode,
    );
    _follow(queue[_index].id);
    // Bouton du casque appuyé pendant ce temps.
    if (_playWhenLoaded) await play();
  }
}

/// Partie du fichier réellement jouée, silences de début et de fin exclus.
extension TrackPlaybackDuration on Track {
  /// Null : jusqu'au bout du fichier. La base ne garde que des secondes
  /// entières, arrondies en dessous ; compter la seconde suivante laisse au pire
  /// une seconde de silence, au lieu de couper jusqu'à 999 ms de musique.
  Duration? get playbackEnd => trimEndMs > 0 ? Duration(milliseconds: (durationSeconds + 1) * 1000 - trimEndMs) : null;

  /// Partagée par la barre de progression et la notification.
  Duration get effectivePlaybackDuration {
    final Duration length = (playbackEnd ?? Duration(seconds: durationSeconds)) - Duration(milliseconds: trimStartMs);
    return length.isNegative ? Duration.zero : length;
  }
}

/// Position courante pour la barre de progression (Étape 3) — `autoDispose`
/// car inutile hors de l'écran Player affiché.
final positionStreamProvider = StreamProvider.autoDispose<Duration>((ref) {
  return ref.watch(playerControllerProvider.notifier).positionStream;
});

final durationStreamProvider = StreamProvider.autoDispose<Duration?>((ref) {
  return ref.watch(playerControllerProvider.notifier).durationStream;
});
