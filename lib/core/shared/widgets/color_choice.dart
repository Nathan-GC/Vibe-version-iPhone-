import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

const Map<int, String> _names = {
  0xFF1DB954: 'Vert vif',
  0xFF6FCF97: 'Vert clair',
  0xFF9B51E0: 'Violet',
  0xFF2F80ED: 'Bleu',
  0xFF00F0FF: 'Cyan',
  0xFFFF3D68: 'Rose',
  0xFFFF8A00: 'Orange',
  0xFFFFE14D: 'Jaune',
  0xFFFFFFFF: 'Blanc',
  0xFF000000: 'Noir',
};

/// Nom d'une couleur proposée par l'app, pour les lecteurs d'écran ; son code pour
/// une couleur saisie par l'utilisateur.
String colorName(Color color) {
  final int argb = color.toARGB32();
  return _names[argb] ?? 'Couleur #${argb.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';
}

/// Pastille d'une couleur à choisir : un disque de 40 dp dans une cible de 48.
class ColorChoice extends StatelessWidget {
  const ColorChoice({super.key, required this.color, required this.selected, required this.onTap});

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double light = color.computeLuminance() + 0.05;
    final double ground = scheme.surface.computeLuminance() + 0.05;
    // Presque la couleur de la page (blanc en clair, noir en sombre) : sans
    // contour, la pastille ne se verrait pas.
    final bool blends = math.max(light, ground) / math.min(light, ground) < 1.4;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: colorName(color),
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: SizedBox.square(
              dimension: 40,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: selected
                      ? Border.all(color: scheme.onSurface, width: 3)
                      : blends
                          ? Border.all(color: scheme.outline)
                          : null,
                ),
                child: selected ? Icon(Icons.check, size: 20, color: light > 0.55 ? Colors.black : Colors.white) : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
