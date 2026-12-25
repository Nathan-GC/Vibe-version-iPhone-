import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';

void main() {
  test('ignoresCoverPalette is true for the presets with a fixed identity (Section 3)', () {
    for (final preset in [
      VibePreset.neon,
      VibePreset.retro,
      VibePreset.organic,
      VibePreset.custom,
      VibePreset.newOled,
    ]) {
      expect(preset.ignoresCoverPalette, isTrue, reason: '$preset should ignore the cover palette');
    }
  });

  test('ignoresCoverPalette is false for Space (oled)', () {
    expect(VibePreset.oled.ignoresCoverPalette, isFalse, reason: "Space's nebula is built from the cover palette");
  });

  test('Minimal and Glassmorphism are gone', () {
    expect(VibePreset.values.map((p) => p.name), ['neon', 'retro', 'organic', 'oled', 'custom', 'newOled']);
  });

  test('vibePresetFromName reads every current name, and OLED for a retired, unknown or missing one', () {
    for (final VibePreset preset in VibePreset.values) {
      expect(vibePresetFromName(preset.name), preset);
    }
    for (final String? name in ['minimal', 'glassmorphism', 'whatever', '', null]) {
      expect(vibePresetFromName(name), VibePreset.newOled, reason: '$name');
    }
  });

  test('the window animations carry their user labels', () {
    expect(WindowAnimation.values.map((a) => (a.name, a.label)), [
      ('discret', 'Discret'),
      ('neon', 'Néon'),
      ('intense', 'Intense'),
      ('nightCity', 'Night City'),
    ]);
  });

  test('Space (oled) keeps its stored name for backward compatibility despite the "Space" label', () {
    expect(VibePreset.oled.name, 'oled');
    expect(VibePreset.oled.label, 'Space');
  });

  test('"Behind the window" keeps the stored name neon for backward compatibility', () {
    expect(VibePreset.neon.name, 'neon');
    expect(VibePreset.neon.label, 'Behind the window');
  });

  test('newOled has a pure black/white identity and no particle shader', () {
    expect(VibePreset.newOled.gradientColors, [const Color(0xFF000000), const Color(0xFF000000)]);
    expect(VibePreset.newOled.accentColor, const Color(0xFFFFFFFF));
    expect(VibePreset.newOled.particleStyleIndex, isNull);
  });

  test('without its video, a Vibe keeps everything else', () {
    // Chaque réglage hors de sa valeur par défaut : un oubli se voit.
    VibeVisual vibe({String? video}) => VibeVisual(
          gradientColors: const [Color(0xFF112233), Color(0xFF445566)],
          accentColor: const Color(0xFF778899),
          backgroundImagePath: '/v/fond.jpg',
          preset: VibePreset.custom,
          effect: VibeCustomEffect.radiation,
          customBackgroundVideoPath: video,
          showCoverImage: false,
          windowImagePath: '/v/vitre.jpg',
          windowAnimation: WindowAnimation.values.last,
          windowRain: false,
        );

    expect(vibe(video: '/v/fond.mp4').withoutVideo(), vibe());
  });
}
