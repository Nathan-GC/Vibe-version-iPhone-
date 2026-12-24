import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../audio_engine/preview_player_controller.dart';

/// Lance l'extrait, ou l'arrête s'il est en cours. Illisible (hors ligne,
/// fichier disparu) : un message le dit, et la réponse est `false`.
Future<bool> togglePreview(
  BuildContext context,
  WidgetRef ref,
  String urlOrPath, {
  Duration startAt = Duration.zero,
}) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final bool ok = await ref.read(previewPlayerControllerProvider.notifier).togglePreview(urlOrPath, startAt: startAt);
  if (!ok) {
    final bool online = urlOrPath.startsWith('http');
    messenger.showSnackBar(
      SnackBar(content: Text(online ? 'Extrait indisponible.' : 'Ce fichier est introuvable ou illisible.')),
    );
  }
  return ok;
}

/// Extrait en ligne de 20 à 30 s, jamais téléchargé.
class PreviewButton extends ConsumerWidget {
  const PreviewButton({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isPlaying = ref.watch(previewPlayerControllerProvider.select((current) => current == url));
    return IconButton(
      icon: Icon(isPlaying ? Icons.stop_circle_outlined : Icons.play_circle_outline),
      tooltip: isPlaying ? 'Arrêter l\'extrait' : 'Écouter un extrait (20-30 s)',
      onPressed: () => togglePreview(context, ref, url),
    );
  }
}
