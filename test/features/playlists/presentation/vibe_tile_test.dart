import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/core/theme/vibe_engine/playlist_vibe_resolver.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_tile.dart';

import '../../../core/shared/widgets/track_fixture.dart';
import '../../../support/app_fonts.dart';

/// Contraste WCAG de deux couleurs opaques.
double _contrast(Color a, Color b) {
  final double x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return math.max(x, y) / math.min(x, y);
}

void main() {
  setUpAll(loadAppFonts);

  const Map<String, (List<String>, String)> vibes = {
    // Ce que la page propose au départ sous « Behind the window ».
    'cyan on cyan and red': (['FF00F3FF', 'FFFF3D68'], 'FF00F3FF'),
    'gold on white and gold': (['FFFFFFFF', 'FFFFD700'], 'FFFFD700'),
    'dark purple on black': (['FF000000', 'FF000000'], 'FF3A0050'),
  };
  for (final MapEntry(:key, value: (colors, accent)) in vibes.entries) {
    testWidgets('the name of a tile reads on its Vibe: $key', (tester) async {
      final VibeVisual vibe = fakePlaylist('p', VibePreset.custom, bgColors: colors, accent: accent).resolvedVibe;
      await tester.pumpWidget(MaterialApp(
        theme: buildLightTheme(),
        home: Center(
          child: SizedBox(
            width: 200,
            height: 150,
            child: VibeTile(label: 'Personnalisé', vibe: vibe, selected: false, live: null, onTap: () {}),
          ),
        ),
      ));
      final Finder name = find.text('Personnalisé');
      final Rect tile = tester.getRect(find.byType(VibeTile));
      final double top = (tester.getRect(name).top - tile.top) / tile.height;
      final LinearGradient veil = tester
          .widgetList<DecoratedBox>(find.descendant(of: find.byType(VibeTile), matching: find.byType(DecoratedBox)))
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .map((decoration) => decoration.gradient)
          .whereType<LinearGradient>()
          .last;
      final [double from, double to] = veil.stops!;
      final Color shade = Color.lerp(veil.colors.first, veil.colors.last, ((top - from) / (to - from)).clamp(0, 1))!;
      for (final Color ground in vibe.gradientColors) {
        expect(_contrast(tester.widget<Text>(name).style!.color!, Color.alphaBlend(shade, ground)),
            greaterThanOrEqualTo(4.5),
            reason: '$ground');
      }
    });
  }
}
