import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/playlists/data/playlist_providers.dart';
import '../platform/app_platform.dart';
import '../shared/widgets/local_cover_image.dart';
import '../storage/database/app_database.dart';
import 'player_controller.dart';

/// Pont entre PlayerController (moteur `just_audio`, queue, trim de silence,
/// State Retention — logique inchangée) et `audio_service` (notification
/// média, écran verrouillé, boutons casque/Bluetooth). Ne réimplémente aucune
/// logique de lecture : traduit l'état de PlayerController vers
/// `audio_service`, et relaie les commandes entrantes vers PlayerController.
///
/// Construit avec le même [ProviderContainer] que le reste de l'app (voir
/// main.dart — `UncontrolledProviderScope`) pour partager le même
/// PlayerController plutôt que d'en instancier un second moteur audio.
class PlaylistAudioHandler extends BaseAudioHandler with SeekHandler {
  PlaylistAudioHandler(this._container) {
    _container.listen<PlayerSnapshot>(
      playerControllerProvider,
      (previous, next) => _syncState(next),
      fireImmediately: true,
    );
  }

  final ProviderContainer _container;

  void _syncState(PlayerSnapshot snapshot) {
    final track = snapshot.currentTrack;
    mediaItem.add(track == null ? null : _mediaItemFor(track, snapshot.currentPlaylistId));

    // Pendant un appel ou l'assistant, la lecture est annoncée « en attente »,
    // jamais en pause : à la première pause, `audio_service` quitte le service
    // de premier plan, et Android 12+ interdit de le relancer en arrière-plan.
    // La musique repartait donc sans lui, puis Android gelait l'app : « en
    // lecture » dans la notification, mais plus aucun son.
    final bool interrupted = snapshot.status == PlaybackStatus.interrupted;
    final bool isPlaying = interrupted || snapshot.status == PlaybackStatus.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          isPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        playing: isPlaying,
        processingState: switch (snapshot.status) {
          // Rien à jouer : la notification s'en va, son bouton serait sans effet.
          PlaybackStatus.idle => AudioProcessingState.idle,
          PlaybackStatus.interrupted => AudioProcessingState.buffering,
          _ => AudioProcessingState.ready,
        },
        // Android fait avancer la barre lui-même : la position n'est envoyée qu'aux
        // changements (titre, pause, déplacement), plus cinq fois par seconde.
        updatePosition: _container.read(playerControllerProvider.notifier).position,
      ),
    );
  }

  MediaItem _mediaItemFor(Track track, String? playlistId) {
    // Section 3.2 : repli sur la pochette de la playlist en cours (notification
    // média/écran verrouillé, l'équivalent "mini player" hors de l'app) quand
    // le morceau n'a pas de pochette dédiée — même logique que MasterPlayerScreen.
    String coverArtPath = track.coverArtPath;
    if (coverArtPath.isEmpty && playlistId != null) {
      final String? playlistCover = _container.read(playlistByIdProvider(playlistId)).value?.coverImagePath;
      if (playlistCover != null && playlistCover.isNotEmpty) coverArtPath = playlistCover;
    }

    return MediaItem(
      id: track.filePath,
      title: track.title,
      artist: track.artists.join(', '),
      album: track.album.isEmpty ? null : track.album,
      duration: track.effectivePlaybackDuration,
      artUri: artUriFor(coverArtPath),
    );
  }

  /// URL http(s) → `null` : la notification média ne doit pas télécharger de
  /// pochette en ligne (local-first, RGPD) ; seul un fichier local est exposé.
  @visibleForTesting
  static Uri? artUriFor(String path) {
    if (path.isEmpty || isRemoteCoverPath(path)) return null;
    return Uri.file(path);
  }

  /// Fenêtre de détection des appuis multiples (= double-tap Android).
  static const Duration multiPressWindow = Duration(milliseconds: 300);
  Timer? _multiPressTimer;
  int _pressCount = 0;

  /// Boutons physiques casque/Bluetooth (Lot 1.3) : suivant/précédent reliés
  /// directement au PlayerController. Bouton unique (casque filaire,
  /// HEADSETHOOK) sur Android : 1 appui = lecture/pause, 2 = suivant, 3 =
  /// précédent — détection qu'Android ne fait plus quand `audio_service`
  /// reçoit lui-même les MEDIA_BUTTON, d'où ces commandes jusqu'ici
  /// inaccessibles. iOS traduit nativement ces appuis multiples en
  /// suivant/précédent : bascule immédiate, sans attente.
  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    final PlayerController player = _container.read(playerControllerProvider.notifier);
    switch (button) {
      case MediaButton.next:
        return player.next();
      case MediaButton.previous:
        return player.previous();
      case MediaButton.media:
        if (AppPlatform.isIOS) return player.togglePlayPause();
        _pressCount++;
        _multiPressTimer?.cancel();
        _multiPressTimer = Timer(multiPressWindow, () {
          final int presses = _pressCount;
          _pressCount = 0;
          switch (presses) {
            case 1:
              player.togglePlayPause();
            case 2:
              player.next();
            default:
              player.previous();
          }
        });
    }
  }

  @override
  Future<void> play() => _container.read(playerControllerProvider.notifier).play();

  @override
  Future<void> pause() => _container.read(playerControllerProvider.notifier).pause();

  @override
  Future<void> skipToNext() => _container.read(playerControllerProvider.notifier).next();

  @override
  Future<void> skipToPrevious() => _container.read(playerControllerProvider.notifier).previous();

  @override
  Future<void> seek(Duration position) => _container.read(playerControllerProvider.notifier).seek(position);

  @override
  Future<void> stop() async {
    await _container.read(playerControllerProvider.notifier).pause();
    await super.stop();
  }
}
