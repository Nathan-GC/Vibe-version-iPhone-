import 'package:material_ui/material_ui.dart';

/// Barre de défilement rapide des longues listes : visible dès que la liste
/// dépasse, saisissable, poignée d'au moins 48 dp (cible tactile accessible ;
/// la Scrollbar Material la réduit à 18 dp sur 2 000 titres).
///
/// [child] doit être la liste pilotée par [controller] ; sans lui, la seule
/// liste de la page ou de la feuille, qui se partage déjà avec la barre le
/// `PrimaryScrollController` de sa route.
class FastScrollbar extends StatelessWidget {
  const FastScrollbar({super.key, this.controller, required this.child, this.color});

  /// Marge à laisser à droite d'un contrôle de ligne : la zone tactile de la
  /// poignée va jusqu'à 24 dp autour de son centre, lui-même à 4 dp du bord.
  static const double gutter = 28;

  final ScrollController? controller;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return RawScrollbar(
      controller: controller,
      thumbVisibility: true,
      interactive: true,
      thickness: 8,
      minThumbLength: 48,
      radius: const Radius.circular(4),
      thumbColor: color ?? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
      child: child,
    );
  }
}
