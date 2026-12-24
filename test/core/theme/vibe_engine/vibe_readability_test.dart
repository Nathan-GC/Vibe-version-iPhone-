import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/theme/vibe_engine/playlist_vibe_resolver.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_readability.dart';

import '../../shared/widgets/track_fixture.dart';

const Color _light = Color(0xFFF1F8F2);
const Color _dark = Color(0xFF101512);

/// Contraste WCAG de [text], à l'opacité [alpha], sur [ground] couvert de [veil].
double _contrast(Color text, Color ground, Color veil, {double alpha = 1}) {
  final Color shown = Color.alphaBlend(veil, ground);
  final double a = Color.alphaBlend(text.withValues(alpha: alpha), shown).computeLuminance() + 0.05;
  final double b = shown.computeLuminance() + 0.05;
  return math.max(a, b) / math.min(a, b);
}

VibeVisual _custom(List<String> grounds, String accent) =>
    fakePlaylist('p', VibePreset.custom, bgColors: grounds, accent: accent).resolvedVibe;

void main() {
  test('every built-in vibe keeps the colour of its buttons', () {
    for (final VibePreset preset in VibePreset.values) {
      expect(playerColors(fakePlaylist('p', preset).resolvedVibe, _light).text, preset.accentColor,
          reason: preset.name);
    }
  });

  test('a vibe that already reads gets no veil at all', () {
    for (final VibePreset preset in [VibePreset.newOled, VibePreset.oled, VibePreset.organic]) {
      final colors = playerColors(fakePlaylist('p', preset).resolvedVibe, _light);
      expect((colors.veil.a, colors.listVeil.a), (0, 0), reason: preset.name);
    }
  });

  test('Retro: gold reads on its magenta, under a light veil', () {
    final VibeVisual vibe = fakePlaylist('p', VibePreset.retro).resolvedVibe;
    final colors = playerColors(vibe, _light);
    expect(colors.veil.a, inInclusiveRange(0.1, 0.4));
    for (final Color ground in vibe.gradientColors) {
      expect(_contrast(colors.text, ground, colors.veil), greaterThanOrEqualTo(4.5));
      expect(_contrast(colors.text, ground, colors.listVeil, alpha: 0.75), greaterThanOrEqualTo(4.5));
    }
  });

  test('whatever the user picks, the title and the buttons can be read', () {
    const List<String> picks = [
      'FF000000', 'FFFFFFFF', 'FF808080', 'FFFF007F', 'FF00F3FF', 'FF2F80ED', //
      'FFFFE14D', 'FF3A0050', 'FFC62828', 'FF1DB954', 'FFFFD6E8', '00000000',
    ];
    for (final String accent in picks) {
      for (final String first in picks) {
        for (final String second in picks) {
          final VibeVisual vibe = _custom([first, second], accent);
          for (final Color surface in [_light, _dark]) {
            final colors = playerColors(vibe, surface);
            expect(colors.listVeil.a, greaterThanOrEqualTo(colors.veil.a), reason: 'accent $accent, $first → $second');
            for (final Color color in vibe.gradientColors) {
              expect(
                _contrast(colors.text, Color.alphaBlend(color, surface), colors.veil),
                greaterThanOrEqualTo(4.5),
                reason: 'accent $accent, fond $first → $second, sur $surface',
              );
            }
          }
        }
      }
    }
  });

  test('an accent that reads is never touched, even when small text over it would ask for more', () {
    // Rouge pur : 4,7:1 en titre, trop peu à 75 % d'opacité dans la liste.
    final colors = playerColors(_custom(['FF101020', 'FF202040'], 'FFFF0000'), _light);
    expect(colors.text, const Color(0xFFFF0000));
    expect(colors.listVeil.a, greaterThan(0));
  });

  test('a mid-tone accent on a light page darkens a little, instead of calling for a dark veil', () {
    // « Aucune couleur » en thème clair : un voile noir couvrait la moitié de l'écran.
    final colors = playerColors(_custom(['00000000'], 'FF2F80ED'), _light);
    expect(colors.veil.a, 0);
    expect(colors.text.computeLuminance(), lessThan(const Color(0xFF2F80ED).computeLuminance()));
    expect(HSLColor.fromColor(colors.text).hue, closeTo(HSLColor.fromColor(const Color(0xFF2F80ED)).hue, 2));
  });

  test('over an image or a video, which can hold any colour, there is always a veil', () {
    VibeVisual media({String? image, String? video, Color accent = Colors.white}) => VibeVisual(
          gradientColors: const [Colors.black, Colors.black],
          accentColor: accent,
          preset: VibePreset.custom,
          backgroundImagePath: image,
          customBackgroundVideoPath: video,
        );
    final window = playerColors(fakePlaylist('p', VibePreset.neon).resolvedVibe, _light);
    final image = playerColors(media(image: '/i.jpg'), _light);
    final video = playerColors(media(video: '/v.mp4'), _light);
    for (final colors in [window, image, video]) {
      expect(colors.veil.a, greaterThan(0));
      expect(colors.listVeil.a, greaterThan(colors.veil.a));
    }
    // L'image est posée à 35 % sur les couleurs, la vidéo couvre tout.
    expect(video.veil.a, greaterThan(image.veil.a));

    // Des boutons sombres demandent un voile clair, et gardent leur couleur.
    final dark = playerColors(media(video: '/v.mp4', accent: const Color(0xFF3A0050)), _light);
    expect(dark.veil.withValues(alpha: 1), Colors.white);
    expect(dark.text, const Color(0xFF3A0050));
  });
}
