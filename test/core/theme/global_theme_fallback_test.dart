import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every text style uses Outfit, with a font fallback (Outfit has no Greek/Cyrillic)', () {
    for (final Brightness b in Brightness.values) {
      final TextTheme theme = buildTextThemeForTest(b);
      for (final TextStyle? style in [
        theme.displayLarge,
        theme.titleLarge,
        theme.titleSmall,
        theme.bodyMedium,
        theme.bodySmall,
        theme.labelLarge,
        theme.labelSmall,
        theme.headlineSmall
      ]) {
        expect(style?.fontFamily, 'Outfit');
        expect(style?.fontFamilyFallback, contains('Roboto'));
      }
    }
  });
}
