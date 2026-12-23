import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/vibe_engine/neon/neon_analysis.dart';

import 'neon_test_scenes.dart';

void main() {
  final Map<String, dynamic> reference = loadNeonReference()['scenes'] as Map<String, dynamic>;
  NeonAnalysis analyze(String name) {
    final NeonScene scene = neonScenes[name]!;
    return analyzeNeon(scene.rgba, scene.width, scene.height)!;
  }

  group('matches the engine the user approved on video', () {
    for (final String name in neonScenes.keys) {
      test('scene $name', () {
        final Map<String, dynamic> expected = reference[name] as Map<String, dynamic>;
        final NeonAnalysis found = analyze(name);

        expect(found.exposure, closeTo(expected['exposure'] as num, 1e-5));
        expect(found.gain, closeTo(expected['gain'] as num, 1e-5));
        expect(found.pink.center, closeTo(expected['pink'] as num, 1e-5));
        expect(found.blue.center, closeTo(expected['blue'] as num, 1e-5));

        final List<List<num>> zones = [
          for (final Object? zone in expected['zones'] as List<dynamic>) (zone as List<dynamic>).cast<num>(),
        ];
        expect(found.zones.length, zones.length);
        for (int i = 0; i < zones.length; i++) {
          final NeonZone zone = found.zones[i];
          final List<num> values = [
            zone.x, zone.y, zone.halfWidth, zone.halfHeight, zone.isBlue ? 1 : 0, zone.flicker, //
            for (final (double x, double y) in zone.tubes) ...[x, y],
          ];
          expect(values.length, zones[i].length, reason: 'zone $i');
          for (int v = 0; v < values.length; v++) {
            expect(values[v], closeTo(zones[i][v], 1e-4), reason: 'zone $i, valeur $v');
          }
        }

        // Le moteur de référence range les tubes dans l'alpha de la lueur.
        final List<num> glow = (expected['glow'] as List<dynamic>).cast<num>();
        for (int s = 0; s < glow.length ~/ 4; s++) {
          final int texel = s * 97 * 4;
          for (int c = 0; c < 3; c++) {
            expect(found.glow[texel + c], closeTo(glow[s * 4 + c], 1), reason: 'texel $s');
          }
          expect(found.tubes[texel], closeTo(glow[s * 4 + 3], 1), reason: 'tube $s');
        }
      });
    }
  });

  test('a sky, and the strip of sky between two towers, never switch off', () {
    final NeonAnalysis sky = analyze('ciel');
    final List<NeonZone> pink = sky.zones.where((zone) => !zone.isBlue).toList();
    expect(pink, hasLength(4));
    expect(pink.map((zone) => zone.flicker), everyElement(closeTo(0.15, 1e-9)));
    // La bande a pourtant tout d'un tube : fine, entre deux bords sombres.
    expect(pink.where((zone) => zone.tubes.isNotEmpty), isNotEmpty);
    expect(sky.zones.singleWhere((zone) => zone.isBlue).flicker, 1);
  });

  test('a dull picture lights nothing', () {
    final NeonAnalysis dull = analyze('terne');
    expect(dull.zones, isEmpty);
    expect([for (int i = 0; i < dull.glow.length; i += 4) ...dull.glow.sublist(i, i + 3)].reduce(math.max), 0);
  });

  test('the two maps are opaque, so premultiplied alpha cannot alter them', () {
    final NeonAnalysis street = analyze('rue');
    for (final Uint8List map in [street.glow, street.tubes]) {
      expect(map.length, 96 * 64 * 4);
      expect([for (int i = 3; i < map.length; i += 4) map[i]], everyElement(255));
    }
  });

  test('bytes that do not fit the announced size give no analysis', () {
    expect(analyzeNeon(Uint8List(12), 2, 2), isNull);
    expect(analyzeNeon(Uint8List(0), 0, 0), isNull);
  });
}
