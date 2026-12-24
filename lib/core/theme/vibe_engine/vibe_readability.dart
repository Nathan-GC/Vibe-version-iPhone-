import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'vibe_engine.dart';

/// Opacité du sous-titre des lignes de titres (voir `TrackRow`).
const double _subtitleOpacity = 0.75;

/// Couleurs du Lecteur sous [vibe], posé sur [surface] : ses textes et ses
/// boutons, le voile à mettre derrière eux, et celui, plus fort, de la liste de
/// lecture. Le voile est juste suffisant : transparent quand la Vibe se lit déjà.
({Color text, Color veil, Color listVeil}) playerColors(VibeVisual vibe, Color surface) {
  final Color accent = vibe.accentColor.withValues(alpha: 1);
  // Une image ou une vidéo peut contenir n'importe quelle couleur : un voile
  // moyen, qui la laisse voir. L'image d'une Vibe personnalisée n'est qu'à 35 %.
  final (double page, double list) = switch (vibe) {
    VibeVisual(customBackgroundVideoPath: != null) => (0.5, 0.65),
    VibeVisual(preset: VibePreset.neon) => (0.4, 0.55),
    VibeVisual(backgroundImagePath: != null) => (0.2, 0.35),
    _ => (0, 0),
  };
  final bool colorsHidden = vibe.customBackgroundVideoPath != null || vibe.preset == VibePreset.neon;
  final List<Color> grounds =
      colorsHidden ? [_isLight(accent) ? Colors.black : Colors.white] : vibeGrounds(vibe, surface);

  final (:text, :behind, :shifts) = readableOn(grounds, accent);
  final double listShift = [
    for (final Color ground in grounds) _shift(ground, text, behind, _subtitleOpacity),
  ].reduce(math.max);
  return (
    text: text,
    veil: behind.withValues(alpha: math.max(page, shifts.reduce(math.max))),
    // Au-delà, le fond n'aurait plus sa teinte.
    listVeil: behind.withValues(alpha: math.max(list, math.min(listShift, _maxShift(behind)))),
  );
}

/// Dégradé de [vibe] en couleurs opaques : une couleur transparente laisse voir
/// la page.
List<Color> vibeGrounds(VibeVisual vibe, Color surface) =>
    [for (final Color color in vibe.gradientColors) Color.alphaBlend(color, surface)];

/// Rend un texte de couleur [accent], à l'opacité [opacity], lisible sur chacun
/// des [grounds] (4,5:1, WCAG AA). `shifts` : part de `behind`, noir ou blanc, à
/// ajouter à chaque fond. Au-delà d'une certaine part, le fond n'aurait plus sa
/// teinte : c'est alors l'accent qui s'éclaircit ou s'assombrit. Texte clair sur
/// fond sombre ou l'inverse : ce qui change le moins les couleurs choisies.
({Color text, Color behind, List<double> shifts}) readableOn(
  List<Color> grounds,
  Color accent, {
  double opacity = 1,
}) {
  final light = _fit(grounds, accent, Colors.black, opacity)!;
  final dark = _fit(grounds, accent, Colors.white, opacity);
  final best = dark != null && dark.change < light.change ? dark : light;
  return (text: best.text, behind: best.behind, shifts: best.shifts);
}

/// Nul si même un texte noir ne se lit pas sur le plus sombre des [grounds] ; un
/// texte blanc, lui, se lit toujours.
({Color text, Color behind, List<double> shifts, double change})? _fit(
  List<Color> grounds,
  Color accent,
  Color behind,
  double opacity,
) {
  final Color towards = behind == Colors.black ? Colors.white : Colors.black;
  for (int i = 0; i <= 10; i++) {
    final Color text = Color.lerp(accent, towards, i / 10)!;
    final List<double> shifts = [for (final Color ground in grounds) _shift(ground, text, behind, opacity)];
    final double strongest = shifts.reduce(math.max);
    if (strongest <= _maxShift(behind)) {
      return (text: text, behind: behind, shifts: shifts, change: i / 10 + strongest / _maxShift(behind));
    }
  }
  return null;
}

/// 0,18 : la luminance aussi lisible sur du noir que sur du blanc.
bool _isLight(Color color) => color.computeLuminance() > 0.18;

/// La teinte part plus vite en éclaircissant qu'en assombrissant.
double _maxShift(Color behind) => behind == Colors.black ? 0.75 : 0.3;

double _shift(Color ground, Color text, Color behind, double opacity) {
  for (int i = 0; i < 20; i++) {
    if (_reads(text.withValues(alpha: opacity), Color.lerp(ground, behind, i / 20)!, behind)) return i / 20;
  }
  return 1;
}

/// Un texte clair va avec du noir derrière lui, un texte sombre avec du blanc : un
/// voile de l'autre couleur l'effacerait.
bool _reads(Color text, Color ground, Color behind) {
  final double shown = Color.alphaBlend(text, ground).computeLuminance() + 0.05;
  final double under = ground.computeLuminance() + 0.05;
  return (behind == Colors.black ? shown / under : under / shown) >= 4.5;
}
