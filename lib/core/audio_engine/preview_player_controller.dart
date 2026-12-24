import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../diagnostics/error_journal.dart';
import 'player_controller.dart';

/// Moteur des extraits, remplacé par un faux lecteur dans les tests.
final Provider<AudioPlayer> previewAudioPlayerProvider = Provider<AudioPlayer>((ref) {
  final AudioPlayer player = AudioPlayer();
  ref.onDispose(player.dispose);
  return player;
});

final NotifierProvider<PreviewPlayerController, String?> previewPlayerControllerProvider =
    NotifierProvider<PreviewPlayerController, String?>(PreviewPlayerController.new);

/// Extraits : 20 à 30 s en ligne (jamais téléchargés), ou le début d'un fichier
/// de la bibliothèque. Lecteur à part, la file de lecture n'en sait rien.
/// `state` : adresse ou chemin de l'extrait en cours, null sinon.
class PreviewPlayerController extends Notifier<String?> {
  static const Duration maxLength = Duration(seconds: 30);

  late final AudioPlayer _player = ref.read(previewAudioPlayerProvider);
  Timer? _autoStopTimer;

  /// L'extrait chargé joue : une pause ne peut plus venir que du système.
  bool _playing = false;
  int _request = 0;

  @override
  String? build() {
    final StreamSubscription<PlayerState> sub = _player.playerStateStream.listen((playerState) {
      if (!_playing) return;
      if (playerState.processingState == ProcessingState.completed) {
        unawaited(stop());
      } else if (!_player.playing) {
        // Casque débranché, appel : la musique ne repart pas d'ici, le lecteur
        // principal reçoit les mêmes événements et sait quoi faire.
        unawaited(_end(resumeMusic: false));
      }
    });
    // Musique relancée pendant l'extrait : jamais deux sons à la fois. `weak` :
    // l'écouter ne doit pas créer le lecteur principal.
    ref.listen(playerControllerProvider, weak: true, (_, music) {
      if (state != null && music.status == PlaybackStatus.playing) unawaited(_end(resumeMusic: false));
    });
    ref.onDispose(() {
      _autoStopTimer?.cancel();
      sub.cancel();
    });
    return null;
  }

  /// Lance l'extrait, ou l'arrête s'il est en cours. [startAt] : après le
  /// silence de tête d'un fichier local. Faux : il n'a pas pu être lu.
  Future<bool> togglePreview(String urlOrPath, {Duration startAt = Duration.zero}) async {
    if (state == urlOrPath) {
      await stop();
      return true;
    }
    final int request = ++_request;
    _autoStopTimer?.cancel();
    _playing = false;
    ref.read(playerControllerProvider.notifier).holdForPreview();
    // Avant le chargement : l'appui se voit aussitôt, un second l'annule.
    state = urlOrPath;
    try {
      await _player.stop();
      if (request != _request) return true;
      if (urlOrPath.startsWith('http')) {
        await _player.setUrl(urlOrPath);
      } else {
        await _player.setFilePath(urlOrPath, initialPosition: startAt);
      }
    } catch (error, stack) {
      // Remplacé ou annulé pendant le chargement : pas un échec.
      if (request != _request) return true;
      // En ligne, un échec est le plus souvent une connexion perdue.
      if (!urlOrPath.startsWith('http')) recordError('Extrait', error, stack);
      await stop();
      return false;
    }
    if (request != _request) return true;
    // Sans `await` : `play()` ne rend la main qu'à la fin de l'extrait.
    unawaited(_player.play());
    _playing = true;
    _autoStopTimer = Timer(maxLength, stop);
    return true;
  }

  /// Arrête l'extrait et rend la musique, si elle jouait avant lui.
  Future<void> stop() => _end(resumeMusic: true);

  Future<void> _end({required bool resumeMusic}) async {
    if (state == null) return;
    final int request = ++_request;
    _autoStopTimer?.cancel();
    _playing = false;
    state = null;
    await _player.stop();
    // Un autre extrait a pu être lancé entre-temps : la musique attend encore.
    if (resumeMusic && request == _request) ref.read(playerControllerProvider.notifier).endPreview();
  }
}
