import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Pages de l'onglet Lecteur (lecteur, puis liste de lecture). Le contrôleur vit
/// hors de l'écran pour que [openPlayer] ramène le lecteur depuis n'importe où.
final Provider<PageController> playerPageControllerProvider = Provider<PageController>((ref) {
  final PageController controller = PageController();
  ref.onDispose(controller.dispose);
  return controller;
});

/// Seul chemin vers le lecteur depuis le reste de l'app : il montre le lecteur
/// lui-même, jamais la liste de lecture restée ouverte. La barre d'onglets et le
/// bouton Retour, eux, gardent la page où l'on était.
void openPlayer(BuildContext context, WidgetRef ref) {
  final PageController pages = ref.read(playerPageControllerProvider);
  if (pages.hasClients) pages.jumpToPage(0);
  context.go('/player');
}

/// De la liste de lecture au lecteur, sans quitter l'onglet.
void closeQueue(PageController pages) =>
    pages.animateToPage(0, duration: const Duration(milliseconds: 250), curve: Curves.easeInOut);
