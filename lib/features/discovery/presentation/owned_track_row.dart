import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio_engine/player_controller.dart';
import '../../../core/shared/widgets/add_to_playlist_sheet.dart';
import '../../../core/shared/widgets/track_actions_sheet.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/database/app_database.dart';

/// Un titre de la bibliothèque, dans la recherche et sur la fiche artiste :
/// appui long pour les actions, bouton pour l'ajouter à une playlist, en
/// couleur quand il est en cours de lecture.
class OwnedTrackRow extends ConsumerWidget {
  const OwnedTrackRow({super.key, required this.track, required this.onTap, this.onChanged});

  final Track track;
  final VoidCallback onTap;

  /// Après une modification faite depuis les actions.
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TrackRow.track(
      track,
      isCurrent: ref.watch(playerControllerProvider.select((s) => s.currentTrack?.id == track.id)),
      onTap: onTap,
      onLongPress: () => TrackActionsSheet.show(context, track, onChanged: onChanged),
      trailing: IconButton(
        icon: const Icon(Icons.playlist_add),
        tooltip: 'Ajouter à une playlist',
        onPressed: () => AddToPlaylistSheet.show(context, track.id),
      ),
    );
  }
}
