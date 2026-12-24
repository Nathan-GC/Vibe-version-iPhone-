import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Barres du système posées sur l'app : heure et batterie sur [top], gestes ou
/// boutons sur [bottom]. Elles laissent voir la page, leurs icônes s'y lisent.
///
/// [scrim] : sous les trois boutons d'Android, un voile du système, utile quand
/// une liste défile dessous.
SystemUiOverlayStyle systemBars(BuildContext context, {required Color top, required Color bottom, bool scrim = true}) {
  final Brightness above = ThemeData.estimateBrightnessForColor(top);
  final Brightness below = ThemeData.estimateBrightnessForColor(bottom);
  Brightness icons(Brightness ground) => ground == Brightness.dark ? Brightness.light : Brightness.dark;
  // Avant Android 10, l'app s'arrête au-dessus de la barre du bas : transparente,
  // elle montrerait le fond de la fenêtre. Lu sur la vue : une barre d'onglets remet
  // à zéro la valeur de `MediaQuery`, suivie ici pour ses changements.
  MediaQuery.paddingOf(context);
  final bool drawnBelow = View.of(context).viewPadding.bottom > 0;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: icons(above),
    statusBarBrightness: above, // iPhone : la clarté du fond, pas des icônes
    systemNavigationBarColor: drawnBelow ? Colors.transparent : bottom.withValues(alpha: 1),
    systemNavigationBarIconBrightness: icons(below),
    systemNavigationBarContrastEnforced: scrim,
  );
}
