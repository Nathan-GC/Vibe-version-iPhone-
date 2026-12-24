import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';

List<Color> _surfaces(ColorScheme s) => [
      s.surface,
      s.surfaceDim,
      s.surfaceBright,
      s.surfaceContainerLowest,
      s.surfaceContainerLow,
      s.surfaceContainer,
      s.surfaceContainerHigh,
      s.surfaceContainerHighest,
    ];

double _contrast(Color a, Color b) {
  final double x = a.computeLuminance() + 0.05;
  final double y = b.computeLuminance() + 0.05;
  return math.max(x, y) / math.min(x, y);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final Brightness brightness in Brightness.values) {
    ThemeData themeOf(Color accent) => applyAccent(
          brightness == Brightness.light ? buildLightTheme(seedColor: accent) : buildDarkTheme(seedColor: accent),
          accent,
        );

    test('${brightness.name}: every neutral surface carries the same tint of the accent', () {
      for (final Color accent in kAccentColorChoices) {
        final ColorScheme plain = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
        expect(
          _surfaces(themeOf(accent).colorScheme),
          [for (final Color c in _surfaces(plain)) Color.alphaBlend(accent.withValues(alpha: 0.05), c)],
          reason: '$accent',
        );
      }
    });

    test('${brightness.name}: page and default ground are one colour', () {
      for (final Color accent in kAccentColorChoices) {
        final ThemeData theme = themeOf(accent);
        expect(theme.scaffoldBackgroundColor, theme.colorScheme.surface);
        expect(theme.canvasColor, theme.colorScheme.surface);
      }
    });

    test('${brightness.name}: text reads on every tinted surface', () {
      for (final Color accent in kAccentColorChoices) {
        final ColorScheme scheme = themeOf(accent).colorScheme;
        for (final Color surface in _surfaces(scheme)) {
          for (final Color text in [scheme.onSurface, scheme.onSurfaceVariant]) {
            expect(_contrast(text, surface), greaterThanOrEqualTo(4.5), reason: '$accent, $text sur $surface');
          }
        }
      }
    });

    testWidgets('${brightness.name}: the app bar is the page itself, one step up once the page scrolls',
        (tester) async {
      final ThemeData theme = themeOf(kAccentColorChoices.first);
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          appBar: AppBar(title: const Text('Page')),
          body: ListView(children: const [SizedBox(height: 3000)]),
        ),
      ));
      Material bar() => tester.widget(find.descendant(of: find.byType(AppBar), matching: find.byType(Material)).first);

      expect(bar().color, theme.scaffoldBackgroundColor);
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(bar().color, theme.colorScheme.surfaceContainer);
      // Material ajoute sinon l'accent par-dessus, bien plus fort que notre teinte.
      expect(bar().surfaceTintColor, Colors.transparent);
    });
  }
}
