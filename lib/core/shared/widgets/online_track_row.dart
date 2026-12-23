import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio_engine/preview_player_controller.dart';
import '../../networking/metadata_api_client/online_track_result.dart';
import 'track_cover.dart';
import 'track_row.dart';

/// Ligne d'un titre trouvé en ligne et non possédé : extrait de 20 à 30 s, et
/// ajout à une playlist si [onAdd] est donné.
class OnlineTrackRow extends ConsumerWidget {
  const OnlineTrackRow({super.key, required this.track, this.onTap, this.onAdd});

  final OnlineTrackResult track;
  final VoidCallback? onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final String? previewUrl = track.previewUrl;
    final bool isPlaying = previewUrl != null && ref.watch(previewPlayerControllerProvider) == previewUrl;
    return TrackRow(
      title: track.title,
      subtitle: [
        trackSubtitle([track.artist], track.album ?? ''),
        if (track.releaseYear != null) '${track.releaseYear}',
      ].join(' · '),
      cover: TrackCover.online(url: track.coverArtUrl),
      note: track.isExplicit ? 'explicite' : null,
      onTap: onTap,
      trailing: previewUrl == null && onAdd == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (previewUrl != null)
                  IconButton(
                    icon: Icon(isPlaying ? Icons.stop_circle_outlined : Icons.play_circle_outline),
                    tooltip: isPlaying ? 'Arrêter l\'extrait' : 'Écouter un extrait (20-30 s)',
                    onPressed: () => ref.read(previewPlayerControllerProvider.notifier).togglePreview(previewUrl),
                  ),
                if (onAdd != null)
                  IconButton(
                    icon: const Icon(Icons.playlist_add),
                    tooltip: 'Ajouter à une playlist',
                    onPressed: onAdd,
                  ),
              ],
            ),
    );
  }
}
