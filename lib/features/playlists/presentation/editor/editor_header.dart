import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/playlist_cover_image.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/theme/design_system/app_spacing.dart';

/// En-tête de la page d'édition : pochette, nom et actions. Il défile avec la
/// liste. Un bouton dont le geste est nul n'est pas affiché : c'est l'écran qui
/// sait ce que permet chaque sorte de playlist.
class PlaylistEditorHeader extends StatelessWidget {
  const PlaylistEditorHeader({
    super.key,
    required this.playlist,
    required this.countLabel,
    this.nameKey,
    required this.onVibe,
    required this.onChangeCover,
    required this.onExport,
    required this.onReorganize,
    this.onRename,
    this.onAddByArtist,
    this.onQuickRename,
    this.onResetOrder,
    this.onDelete,
  });

  final Playlist playlist;
  final String countLabel;

  /// Posée sur le nom : l'écran sait ainsi quand il a défilé hors de vue.
  final Key? nameKey;
  final VoidCallback onVibe;
  final VoidCallback onChangeCover;
  final VoidCallback onExport;

  /// Toujours affiché ; nul : rien à réorganiser.
  final VoidCallback? onReorganize;
  final VoidCallback? onRename;
  final VoidCallback? onAddByArtist;
  final VoidCallback? onQuickRename;
  final VoidCallback? onResetOrder;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color danger = theme.colorScheme.error;
    final bool largeText = MediaQuery.textScalerOf(context).scale(10) > 13;
    // Une seule ligne : le premier titre reste haut sur la page.
    final List<Widget> actions = [
      _action(Icons.palette_outlined, 'Vibe', onVibe),
      _action(Icons.low_priority, 'Réorganiser', onReorganize),
      if (onAddByArtist != null) _action(Icons.person_add_alt_outlined, 'Ajouter par artiste', onAddByArtist),
      if (onRename != null) _action(Icons.drive_file_rename_outline, 'Renommer', onRename),
      _action(Icons.image_outlined, 'Changer l\'image', onChangeCover),
      _action(Icons.ios_share, 'Exporter', onExport),
      if (onQuickRename != null) _action(Icons.auto_fix_high, 'Renommage rapide', onQuickRename),
      if (onResetOrder != null) _action(Icons.history, 'Remettre l\'ordre chronologique', onResetOrder),
      if (onDelete != null) _action(Icons.delete_outline, 'Supprimer', onDelete, color: danger),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.s, AppSpacing.m, AppSpacing.s),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 112,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PlaylistCoverImage(playlist: playlist),
                      // Par-dessus l'image, sinon l'encre du toucher est cachée.
                      Semantics(
                        button: true,
                        label: 'Choisir une pochette',
                        child: Material(type: MaterialType.transparency, child: InkWell(onTap: onChangeCover)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        key: nameKey,
                        header: true,
                        child: Text(
                          playlist.title,
                          style: theme.textTheme.headlineSmall,
                          maxLines: largeText ? 3 : 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(countLabel, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
            child: Row(
              children: [
                for (final (int i, Widget action) in actions.indexed) ...[
                  if (i > 0) const SizedBox(width: AppSpacing.xs),
                  action,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _action(IconData icon, String label, VoidCallback? onPressed, {Color? color}) => ActionChip(
        materialTapTargetSize: MaterialTapTargetSize.padded,
        // Serrées : à 360, 412 et 448 dp, le bord de l'écran coupe ainsi toujours
        // une puce, et l'on voit que la ligne continue.
        labelPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
        avatar: Icon(icon, size: 18, color: color),
        label: Text(label, style: color == null ? null : TextStyle(color: color)),
        onPressed: onPressed,
      );
}
