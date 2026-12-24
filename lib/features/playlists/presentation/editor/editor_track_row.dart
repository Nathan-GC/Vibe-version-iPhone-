import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/track_cover.dart';
import '../../../../core/shared/widgets/track_row.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../player/widgets/waveform_indicator.dart';
import '../../domain/playlist_editor_entry.dart';

/// Une ligne de la page d'édition, titre présent ou introuvable : contour coloré
/// tant que sa place n'est pas enregistrée, égaliseur pendant sa lecture.
class EditorTrackRow extends StatelessWidget {
  const EditorTrackRow({
    super.key,
    required this.entry,
    required this.onLongPress,
    this.onTap,
    this.leading,
    this.trailing,
    this.isCurrent = false,
    this.isPlaying = false,
  });

  final PlaylistEditorEntry entry;
  final VoidCallback onLongPress;
  final VoidCallback? onTap;
  final Widget? leading;
  final Widget? trailing;
  final bool isCurrent;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    final Track? track = entry.track;
    final Widget row = track == null
        ? TrackRow(
            title: entry.title,
            subtitle: entry.artistLabel,
            cover: const TrackCover(path: ''),
            dimmed: true,
            note: 'introuvable',
            leading: leading,
            trailing: trailing,
            onTap: onTap,
            onLongPress: onLongPress,
          )
        : TrackRow.track(
            track,
            dimmed: entry.hidden,
            isCurrent: isCurrent,
            // En pause, rien à animer : la pochette reste dégagée.
            coverOverlay: isCurrent && isPlaying ? const WaveformIndicator(color: Colors.white) : null,
            leading: leading,
            trailing: trailing,
            onTap: onTap,
            onLongPress: onLongPress,
          );
    if (!entry.isPendingPlacement) return row;
    // Contour par-dessus : la ligne garde sa hauteur.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.tertiary, width: 2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: row,
    );
  }
}
