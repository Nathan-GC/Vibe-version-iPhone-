import 'package:material_ui/material_ui.dart';

import '../../theme/design_system/vibe_design_system.dart';

/// Un choix parmi deux ou trois, côte à côte. Quand le texte du téléphone est très
/// agrandi, les mots y seraient coupés en deux : les choix passent l'un sous l'autre.
class ChoiceSegments<T> extends StatelessWidget {
  const ChoiceSegments({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.showSelectedIcon = false,
  });

  final List<ButtonSegment<T>> segments;
  final T selected;

  /// `null` : choix grisé.
  final ValueChanged<T>? onChanged;

  /// Une coche remplace l'icône du choix retenu.
  final bool showSelectedIcon;

  @override
  Widget build(BuildContext context) {
    final bool stacked = MediaQuery.textScalerOf(context).scale(14) > 20;
    return SegmentedButton<T>(
      segments: segments,
      selected: {selected},
      onSelectionChanged: onChanged == null ? null : (selection) => onChanged!(selection.single),
      showSelectedIcon: showSelectedIcon,
      direction: stacked ? Axis.vertical : Axis.horizontal,
      // L'arrondi habituel, étiré en hauteur, deviendrait un ovale qui serre les mots.
      style: stacked ? SegmentedButton.styleFrom(shape: AppShapes.card) : null,
    );
  }
}
