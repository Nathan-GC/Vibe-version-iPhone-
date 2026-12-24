import 'package:material_ui/material_ui.dart';

import '../../networking/metadata_api_client/online_track_result.dart';
import 'preview_button.dart';
import 'track_cover.dart';
import 'track_row.dart';

/// Ligne d'un titre trouvé en ligne et non possédé : extrait de 20 à 30 s, et
/// ajout à une playlist si [onAdd] est donné.
class OnlineTrackRow extends StatelessWidget {
  const OnlineTrackRow({super.key, required this.track, this.onTap, this.onAdd});

  final OnlineTrackResult track;
  final VoidCallback? onTap;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final String? previewUrl = track.previewUrl;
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
                if (previewUrl != null) PreviewButton(url: previewUrl),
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
