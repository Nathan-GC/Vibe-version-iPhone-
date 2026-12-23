import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/playlist_cover_image.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/theme/design_system/app_spacing.dart';

/// En-tête de la page d'édition : pochette, titre et actions. Il défile avec la
/// liste. Un bouton dont le geste est nul n'est pas affiché : c'est l'écran qui
/// sait ce que permet chaque sorte de playlist.
class PlaylistEditorHeader extends StatelessWidget {
  const PlaylistEditorHeader({
    super.key,
    required this.playlist,
    required this.countLabel,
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

  static Widget _action(IconData icon, String label, VoidCallback? onPressed) => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
        icon: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onPressed,
      );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.m, AppSpacing.m, AppSpacing.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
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
                    Text(playlist.title,
                        style: theme.textTheme.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: AppSpacing.xs),
                    Text(countLabel, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.xs,
            children: [
              _action(Icons.palette_outlined, 'Vibe', onVibe),
              _action(Icons.image_outlined, 'Changer l\'image', onChangeCover),
              if (onRename != null) _action(Icons.drive_file_rename_outline, 'Renommer', onRename),
              _action(Icons.ios_share, 'Exporter', onExport),
              if (onAddByArtist != null) _action(Icons.person_add_alt_outlined, 'Ajouter par artiste', onAddByArtist),
              _action(Icons.low_priority, 'Réorganiser', onReorganize),
              if (onQuickRename != null) _action(Icons.auto_fix_high, 'Renommage rapide', onQuickRename),
              if (onResetOrder != null) _action(Icons.history, 'Remettre l\'ordre chronologique', onResetOrder),
            ],
          ),
          if (onDelete != null)
            TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Supprimer'),
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}
