import 'package:material_ui/material_ui.dart';

import '../../theme/design_system/app_spacing.dart';

/// Une page ou une liste sans rien à montrer : ce qu'il y aura ici, et par où
/// commencer. Ou, avec [StateMessage.error], ce qui n'a pas marché : la cause
/// technique n'aiderait personne, elle est dans le journal des erreurs.
class StateMessage extends StatelessWidget {
  const StateMessage({
    super.key,
    this.icon,
    this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.color,
  });

  const StateMessage.error(this.message, {super.key, VoidCallback? onRetry, this.color})
      : icon = Icons.error_outline,
        title = null,
        actionLabel = 'Réessayer',
        onAction = onRetry;

  final IconData? icon;
  final String? title;
  final String message;

  /// Bouton, seulement si [onAction] existe.
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Sur un fond où les couleurs du thème sont illisibles (le Lecteur).
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color quiet = color ?? theme.colorScheme.onSurfaceVariant;
    // Défile : en grand texte, clavier ouvert, la place peut manquer. Aussi haut que
    // son texte, pour tenir dans une feuille : dans une page, l'appelant le centre.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.l),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 40, color: quiet),
                const SizedBox(height: AppSpacing.m),
              ],
              if (title != null) ...[
                Text(title!, textAlign: TextAlign.center, style: theme.textTheme.titleMedium?.copyWith(color: color)),
                const SizedBox(height: AppSpacing.xs),
              ],
              Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: quiet)),
              if (onAction != null) ...[
                const SizedBox(height: AppSpacing.m),
                FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
