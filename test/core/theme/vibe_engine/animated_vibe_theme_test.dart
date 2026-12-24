import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/vibe_engine/animated_vibe_theme.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';

VibeVisual _vibe(VibePreset preset, Color color) =>
    VibeVisual(gradientColors: [color, color], accentColor: color, preset: preset);

void main() {
  late List<VibeVisual> built;

  Widget themed(VibeVisual vibe) => MaterialApp(
        home: AnimatedVibeTheme(
          vibe: vibe,
          builder: (context, animated, child) {
            built.add(animated);
            return const SizedBox();
          },
        ),
      );

  setUp(() => built = []);

  testWidgets('a change applied at once does not keep the screen rebuilding', (tester) async {
    await tester.pumpWidget(themed(_vibe(VibePreset.newOled, Colors.black)));
    final VibeVisual retro = _vibe(VibePreset.retro, Colors.pink);

    await tester.pumpWidget(themed(retro));
    // L'image déjà demandée par le contrôleur avant son arrêt passe encore.
    await tester.pump(const Duration(milliseconds: 16));

    expect(built.last, retro);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('colors of the same Vibe still fade over 800 ms, also after an instant change', (tester) async {
    await tester.pumpWidget(themed(_vibe(VibePreset.newOled, Colors.black)));
    await tester.pumpWidget(themed(_vibe(VibePreset.custom, const Color(0xFF000000))));

    await tester.pumpWidget(themed(_vibe(VibePreset.custom, const Color(0xFFFFFFFF))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(built.last.accentColor, isNot(const Color(0xFF000000)));
    expect(built.last.accentColor, isNot(const Color(0xFFFFFFFF)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(built.last.accentColor, const Color(0xFFFFFFFF));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
