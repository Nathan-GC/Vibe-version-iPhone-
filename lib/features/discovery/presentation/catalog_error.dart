import 'package:material_ui/material_ui.dart';

/// Le catalogue en ligne n'a pas répondu : le détail technique n'aiderait
/// personne.
class CatalogError extends StatelessWidget {
  const CatalogError({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    // Défile : en grand texte, clavier ouvert, la place peut manquer.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Text('Pas de réponse du catalogue en ligne.', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Réessayer')),
        ],
      ),
    );
  }
}
