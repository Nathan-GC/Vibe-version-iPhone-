import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio_engine/player_controller.dart';
import '../../navigation/open_player.dart';
import 'track_row.dart';

/// Titre en cours sous les pages où l'on cherche de la musique. À poser en
/// `bottomNavigationBar` : il occupe la zone système même sans titre, car
/// `Scaffold` retire la marge basse du corps dès qu'une barre existe.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key, this.safeBottom = true, this.onOpen});

  /// Faux au-dessus de la barre d'onglets, qui gère déjà la zone système.
  final bool safeBottom;

  /// Remplace [openPlayer] pour une page qui doit d'abord poser une question.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rien d'autre : le lecteur change souvent d'état.
    final (:track, :playing) = ref.watch(
      playerControllerProvider.select((s) => (track: s.currentTrack, playing: s.status == PlaybackStatus.playing)),
    );
    if (track == null) {
      return SafeArea(top: false, bottom: safeBottom, child: const SizedBox(width: double.infinity));
    }

    final VoidCallback open = onOpen ?? () => openPlayer(context, ref);
    final String name = [track.title, track.artists.join(', ')].where((part) => part.isNotEmpty).join(', ');
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        bottom: safeBottom,
        child: Row(
          children: [
            Expanded(
              // La ligne seule ne dirait pas qu'elle ouvre le lecteur.
              child: Semantics(
                container: true,
                button: true,
                excludeSemantics: true,
                label: 'Titre en cours : $name. Ouvrir le lecteur',
                onTap: open,
                child: TrackRow.track(track, onTap: open),
              ),
            ),
            IconButton(
              icon: Icon(playing ? Icons.pause : Icons.play_arrow),
              tooltip: playing ? 'Pause' : 'Lecture',
              onPressed: () => ref.read(playerControllerProvider.notifier).togglePlayPause(),
            ),
            IconButton(
              icon: const Icon(Icons.skip_next),
              tooltip: 'Titre suivant',
              onPressed: () => ref.read(playerControllerProvider.notifier).next(),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
