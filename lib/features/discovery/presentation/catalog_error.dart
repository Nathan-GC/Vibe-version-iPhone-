import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/state_message.dart';

/// Le catalogue en ligne n'a pas répondu.
class CatalogError extends StatelessWidget {
  const CatalogError({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => StateMessage.error('Pas de réponse du catalogue en ligne.', onRetry: onRetry);
}
