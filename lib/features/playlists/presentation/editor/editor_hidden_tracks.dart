import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/design_system/app_spacing.dart';
import '../../domain/playlist_editor_entry.dart';
import 'editor_track_row.dart';

/// Section « Titres masqués », sous la liste : grisés, hors de la zone
/// déplaçable, et sautés à la lecture (d'où l'absence d'appui simple).
class EditorHiddenTracksSliver extends StatelessWidget {
  const EditorHiddenTracksSliver({
    super.key,
    required this.entries,
    required this.onShow,
    required this.onLongPress,
  });

  final List<PlaylistEditorEntry> entries;
  final ValueChanged<PlaylistEditorEntry> onShow;
  final ValueChanged<PlaylistEditorEntry> onLongPress;

  @override
  Widget build(BuildContext context) {
    return SliverList.builder(
      itemCount: entries.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.l, AppSpacing.m, AppSpacing.s),
            child: Semantics(
              header: true,
              child: Text('Titres masqués (${entries.length})', style: Theme.of(context).textTheme.titleMedium),
            ),
          );
        }
        final PlaylistEditorEntry entry = entries[index - 1];
        return EditorTrackRow(
          key: ValueKey(entry.key),
          entry: entry,
          onLongPress: () => onLongPress(entry),
          trailing: IconButton(
            icon: const Icon(Icons.visibility_outlined),
            tooltip: 'Réafficher',
            onPressed: () => onShow(entry),
          ),
        );
      },
    );
  }
}
