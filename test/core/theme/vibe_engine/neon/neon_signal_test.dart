import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/vibe_engine/neon/neon_analysis.dart';
import 'package:playlist_app/core/theme/vibe_engine/neon/neon_signal.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';

import 'neon_test_scenes.dart';

const double _beat = 60 / 110;

NeonZone _zone(double x, {double flicker = 1, List<(double, double)> tubes = const [(0.5, 0.5)]}) =>
    NeonZone(x: x, y: 0.5, halfWidth: 0.05, halfHeight: 0.05, isBlue: false, flicker: flicker, tubes: tubes);

/// Les huit enseignes de `reference.mjs` : la 7e est hors du cadre.
final List<NeonZone> _referenceZones = [
  for (final (int i, (double x, double flicker)) in const [
    (0.5, 1.0), (0.3, 1.0), (0.6, 0.15), (0.4, 1.0), (0.7, 0.6), (0.25, 1.0), (0.95, 0.15), (0.55, 0.95), //
  ].indexed)
    _zone(x, flicker: flicker, tubes: [(0.1 * i + 0.1, 0.5), (0.5, 0.1 * i + 0.1), (0.45, 0.55)]),
];

/// Basses simulées des vidéos : 110 BPM, coupure entre 6 et 8 s.
double _videoBass(double t) {
  final double cycle = t % 10;
  if (cycle > 6 && cycle < 8) return 0.05;
  final double phase = ((t * 110) / 60) % 1 * _beat;
  return math.min(1, smoothstep(0, 0.03, phase) * math.exp(-phase / 0.22) * 1.15);
}

double _videoEnergy(double t) {
  double sum = 0;
  for (int i = 0; i < 16; i++) {
    sum += _videoBass(math.max(0, t - i / 16 * 2 * _beat));
  }
  return math.min(1, sum / 16 / 0.42);
}

void main() {
  group('matches the engine the user approved on video', () {
    final Map<String, dynamic> reference = loadNeonReference();

    test('energy of the music', () {
      final List<num> expected = (reference['energy'] as List<dynamic>).cast<num>();
      for (int i = 0; i < expected.length; i++) {
        expect(_videoEnergy(i / 5), closeTo(expected[i], 1e-5));
      }
    });

    for (final WindowAnimation animation in WindowAnimation.values) {
      test(animation.label, () {
        final Map<String, dynamic> expected =
            (reference['signal'] as Map<String, dynamic>)[animation.name] as Map<String, dynamic>;
        final List<dynamic> levels = expected['levels'] as List<dynamic>, sparks = expected['sparks'] as List<dynamic>;
        final NeonSignal signal = NeonSignal(_referenceZones, animation.preset)..show(0.7, 1);
        final NeonMusic music = NeonMusic();
        for (int n = 0; n < 1200; n++) {
          final double now = n * _beat / 32;
          music
            ..energy = _videoEnergy(now)
            ..kick = n % 32 == 0;
          signal.advance(now, music: music, beat: _beat);
          if (n % 3 != 0) continue;
          final List<num> level = (levels[n ~/ 3] as List<dynamic>).cast<num>();
          for (int i = 0; i < level.length; i++) {
            expect(signal.levels[i], closeTo(level[i], 2e-4), reason: 'image $n, enseigne $i');
          }
          final Object? spark = sparks[n ~/ 3];
          final NeonSpark? found = signal.spark;
          expect(found == null, spark == 0, reason: 'image $n');
          if (found == null) continue;
          final List<num> values = (spark! as List<dynamic>).cast<num>();
          expect(found.x, closeTo(values[0], 1e-5));
          expect(found.y, closeTo(values[1], 1e-5));
          expect(found.level, closeTo(values[2], 2e-4));
        }
      });
    }
  });

  group('photosensitive safety', () {
    // Pire cas des basses : une frappe à chaque image, aucune, ou une par temps.
    final Map<String, bool Function(double now, double beat)> kicks = {
      'on every frame': (now, beat) => true,
      'never': (now, beat) => false,
      'on the beat': (now, beat) => now % beat < 1 / 60,
    };
    for (final WindowAnimation animation in WindowAnimation.values) {
      for (final MapEntry(key: name, value: kick) in kicks.entries) {
        test('${animation.label}, kick $name: never more than 3 cuts in a second, one sign at a time', () {
          final List<NeonZone> zones = [_zone(0.4), _zone(0.5), _zone(0.6)];
          final double cutLevel = 1 - animation.preset.down * 0.5;
          for (final double bpm in const [60, 97, 128, 200]) {
            final NeonSignal signal = NeonSignal(zones, animation.preset)..show(1, 1);
            final NeonMusic music = NeonMusic()..energy = 1;
            final List<double> cuts = [];
            List<double> previous = List.of(signal.levels);
            for (int frame = 0; frame < 10 * 60 * 60; frame++) {
              final double now = frame / 60;
              music.kick = kick(now, 60 / bpm);
              signal.advance(now, music: music, beat: 60 / bpm);
              int off = 0;
              for (int i = 0; i < zones.length; i++) {
                if (signal.levels[i] > cutLevel) continue;
                off++;
                if (previous[i] > cutLevel) cuts.add(now);
              }
              if (off > 1) fail('$off enseignes coupées à $now s');
              previous = List.of(signal.levels);
            }
            expect(cuts.length, greaterThan(100), reason: 'le test doit voir des coupures');
            for (int i = 0; i + 3 < cuts.length; i++) {
              expect(cuts[i + 3] - cuts[i], greaterThanOrEqualTo(1), reason: '$bpm BPM, ${cuts[i]} s');
            }
          }
        });
      }
    }

    test('changing track every second does not bring bursts closer together', () {
      final NeonSignal signal = NeonSignal([_zone(0.5)], WindowAnimation.intense.preset)..show(1, 1);
      final NeonMusic music = NeonMusic();
      final math.Random random = math.Random(7);
      double beat = 0.5, previous = 1;
      final List<double> cuts = [];
      for (int frame = 0; frame < 120 * 60; frame++) {
        if (frame % 60 == 0) beat = 60 / (60 + random.nextInt(140));
        music.kick = random.nextInt(8) == 0;
        signal.advance(frame / 60, music: music, beat: beat);
        if (previous > 0.55 && signal.levels.single <= 0.55) cuts.add(frame / 60);
        previous = signal.levels.single;
      }
      for (int i = 0; i + 3 < cuts.length; i++) {
        expect(cuts[i + 3] - cuts[i], greaterThanOrEqualTo(1));
      }
    });
  });

  test('a sky only breathes, even in Intense and with nothing else to flicker', () {
    final NeonSignal signal = NeonSignal([_zone(0.5, flicker: 0.15)], WindowAnimation.intense.preset)..show(1, 1);
    final NeonMusic music = NeonMusic()..kick = true;
    for (int frame = 0; frame < 60 * 60; frame++) {
      signal.advance(frame / 60, music: music, beat: 0.5);
      expect(signal.levels.single, inInclusiveRange(0.85, 1.2));
      expect(signal.spark, isNull);
    }
  });

  test('every visible sign takes its turn, a hidden one never does', () {
    final NeonSignal signal = NeonSignal([
      for (final double x in const [0.3, 0.4, 0.5, 0.6, 0.98]) _zone(x)
    ], WindowAnimation.intense.preset)
      ..show(0.5, 1);
    final NeonMusic music = NeonMusic()..kick = true;
    final List<int> turns = [];
    for (int frame = 0; frame < 60 * 60; frame++) {
      signal.advance(frame / 60, music: music, beat: 0.5);
      final int off = signal.levels.indexWhere((level) => level < 0.55);
      if (off >= 0 && (turns.isEmpty || turns.last != off)) turns.add(off);
    }
    expect(turns.length, greaterThan(30));
    expect(turns.toSet(), {0, 1, 2, 3});
    for (int i = 0; i + 4 <= turns.length; i += 4) {
      expect(turns.sublist(i, i + 4).toSet(), hasLength(4), reason: 'tour ${i ~/ 4}');
    }
  });

  test('coming back after the screen was hidden does not replay the missed bursts', () {
    final NeonSignal signal = NeonSignal([_zone(0.5)], WindowAnimation.neon.preset)..show(1, 1);
    final NeonMusic music = NeonMusic()..kick = true;
    signal.advance(0, music: music, beat: 0.5);
    int cuts = 0;
    double previous = 1;
    for (int frame = 0; frame < 5 * 60; frame++) {
      signal.advance(600 + frame / 60, music: music, beat: 0.5);
      if (previous > 0.64 && signal.levels.single <= 0.64) cuts++;
      previous = signal.levels.single;
    }
    expect(cuts, inInclusiveRange(2, 8));
  });

  test('reduced motion leaves the signs lit and still', () {
    final NeonSignal signal = NeonSignal([_zone(0.5), _zone(0.6, flicker: 0.15)], WindowAnimation.neon.preset)
      ..show(1, 1)
      ..advance(0.02, music: NeonMusic()..kick = true, beat: 0.5)
      ..hold();
    expect(signal.levels, everyElement(greaterThanOrEqualTo(1)));
    expect(signal.spark, isNull);
    final List<double> still = List.of(signal.levels);
    signal.hold();
    expect(signal.levels, still);
  });

  test('a picture without any sign is harmless', () {
    final NeonSignal signal = NeonSignal(const [], WindowAnimation.neon.preset)..show(1, 1);
    signal.advance(3, music: NeonMusic(), beat: 0.5);
    expect(signal.levels, isEmpty);
    expect(signal.spark, isNull);
  });

  group('music', () {
    List<double> kicksOf(double Function(double now) bass) {
      final NeonMusic music = NeonMusic();
      return [
        for (int frame = 0; frame < 10 * 60; frame++)
          if ((music..advance(1 / 60, bass: bass(frame / 60), pulse: 0, beat: 0.5)).kick) frame / 60,
      ];
    }

    test('a kick is a rise of the bass, on a quiet track as on a loud one', () {
      double beat(double now) => math.exp(-(now % 0.5) / 0.2);
      for (final double Function(double) bass in [
        beat,
        (now) => 0.4 * beat(now),
        (now) => 0.55 + 0.4 * beat(now),
      ]) {
        final Set<int> beats = kicksOf(bass).map((now) => (now / 0.5).floor()).toSet();
        expect(beats.length, inInclusiveRange(19, 20));
      }
    });

    test('steady bass gives no kick after the first, silence none', () {
      expect(kicksOf((now) => 0.8), hasLength(1));
      expect(kicksOf((now) => 0), isEmpty);
    });

    test('energy follows the passage, not each kick', () {
      final NeonMusic music = NeonMusic();
      double low = 1, high = 0;
      for (int frame = 0; frame < 10 * 60; frame++) {
        music.advance(1 / 60, bass: _videoBass(frame / 60), pulse: 0, beat: _beat);
        if (frame > 3 * 60 && frame < 6 * 60) {
          low = math.min(low, music.energy);
          high = math.max(high, music.energy);
        }
        if (frame == 8 * 60) expect(music.energy, lessThan(0.25), reason: 'la coupure se voit');
      }
      expect(high - low, lessThan(0.4));
      expect(high, greaterThan(0.7));
    });

    test('before the track is analysed, the tempo stands in for the bass', () {
      final NeonMusic music = NeonMusic();
      int kicks = 0;
      for (int frame = 0; frame < 5 * 60; frame++) {
        music.advance(1 / 60, bass: null, pulse: (frame / 60 * 2) % 1, beat: 0.5);
        if (music.kick) kicks++;
      }
      expect(kicks, 9);
      expect(music.energy, inInclusiveRange(0.4, 0.8));
    });
  });
}
