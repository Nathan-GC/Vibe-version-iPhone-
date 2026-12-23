import 'dart:math' as math;

import '../vibe_engine.dart';
import 'neon_analysis.dart';

/// Réglages d'une animation « Behind the window », validés en vidéo avec
/// l'utilisateur : ne pas les retoucher sans les lui remontrer.
class NeonPreset {
  const NeonPreset._({
    required this.up,
    required this.down,
    required this.bloom,
    required this.restingGlow,
    required this.burstEvery,
    required this.strike,
    required this.spark,
    required this.sparkEvery,
    this.backlitRain = 0,
    this.hologram = 0,
  });

  /// Éclat ajouté par la respiration des enseignes.
  final double up;

  /// Profondeur d'une coupure (1 = extinction complète).
  final double down;

  /// Halo quand l'enseigne pousse, et halo permanent.
  final double bloom, restingGlow;

  /// Secondes entre deux crépitements, et sursaut au rallumage.
  final double burstEvery, strike;

  /// Faux contact d'un morceau de tube : force, et secondes entre deux.
  final double spark, sparkEvery;

  /// Night City : averse éclairée par les enseignes, lignes d'hologramme.
  final double backlitRain, hologram;
}

extension NeonPresetOf on WindowAnimation {
  NeonPreset get preset => switch (this) {
        WindowAnimation.discret => const NeonPreset._(
            up: 0.2,
            down: 0.42,
            bloom: 0.55,
            restingGlow: 0.04,
            burstEvery: 2.6,
            strike: 0.12,
            spark: 0.35,
            sparkEvery: 2.8),
        WindowAnimation.neon => const NeonPreset._(
            up: 0.38,
            down: 0.72,
            bloom: 1,
            restingGlow: 0.08,
            burstEvery: 1.7,
            strike: 0.3,
            spark: 0.65,
            sparkEvery: 1.9),
        WindowAnimation.intense => const NeonPreset._(
            up: 0.6,
            down: 0.9,
            bloom: 1.5,
            restingGlow: 0.12,
            burstEvery: 1.12,
            strike: 0.5,
            spark: 0.95,
            sparkEvery: 1.3),
        WindowAnimation.nightCity => const NeonPreset._(
            up: 0.42,
            down: 0.75,
            bloom: 1.15,
            restingGlow: 0.1,
            burstEvery: 1.6,
            strike: 0.35,
            spark: 0.7,
            sparkEvery: 1.8,
            backlitRain: 0.8,
            hologram: 0.7),
      };
}

/// Ce que les enseignes retiennent de la musique : l'intensité du passage et ses
/// coups de basse.
class NeonMusic {
  /// 0 à 1. Moyenne sur deux temps environ : une enseigne qui suivrait chaque
  /// coup de grosse caisse frôlerait, à 175 BPM, la limite de 3 flashs par
  /// seconde.
  double energy = _unknownEnergy;

  /// Vrai à l'image où une basse frappe.
  bool kick = false;

  static const double _unknownEnergy = 0.6;

  double _average = 0;
  double _trough = 0;
  double _lastPulse = 0;

  /// [bass] : niveau des basses (0 à 1), ou `null` tant que le morceau n'est pas
  /// analysé ; [pulse] (0 à 1, remis à zéro à chaque temps) le remplace alors.
  void advance(double dt, {required double? bass, required double pulse, required double beat}) {
    if (bass == null) {
      energy = _unknownEnergy;
      kick = pulse < _lastPulse;
    } else {
      _average += (bass - _average) * (1 - math.exp(-math.max(0, dt) / beat));
      energy = math.min(1, _average / 0.42);
      // Une remontée nette depuis le dernier creux, quel que soit le niveau : un
      // morceau à la basse continue frappe aussi.
      kick = bass - _trough > 0.2;
      _trough = kick ? bass : math.min(_trough, bass);
    }
    _lastPulse = pulse;
  }
}

/// Crépitement en cours : une enseigne, une ou deux coupures, un rallumage.
class _Burst {
  _Burst(this.index, this.start, this.zone)
      : _kind = (_hash(index * 5.1 + 1) * 3).floor(),
        _length = _hash(index * 3.3 + 7);

  /// Au-delà, le sursaut du rallumage est retombé.
  static const double lifetime = 1.6;

  final int index;
  final double start;
  final int zone;
  final int _kind;
  final double _length;

  double get _end => switch (_kind) {
        0 => 0.32 + 0.24 * _length,
        1 => 0.44 + 0.2 * _length,
        _ => 0.36 + 0.26 * _length,
      };

  /// 0 = allumée, 1 = coupée.
  double cutAt(double now) {
    final double local = now - start;
    double cut(double from, double to) =>
        smoothstep(from, from + 0.012, local) * (1 - smoothstep(to, to + 0.02, local));
    return switch (_kind) {
      0 => math.max(cut(0, 0.05), cut(0.14, _end)),
      1 => math.max(cut(0, 0.17 + 0.08 * _length), cut(0.29 + 0.08 * _length, _end)),
      _ => cut(0, _end) * (0.85 + 0.15 * _noise(now * 30, index)),
    };
  }

  double strikeAt(double now) {
    final double sinceEnd = now - start - _end;
    return sinceEnd > 0 ? math.exp(-sinceEnd / 0.16) : 0;
  }
}

/// Morceau de tube qui grésille : son centre sur l'image et son niveau.
typedef NeonSpark = ({double x, double y, double level});

/// Signal électrique des enseignes : elles respirent, crépitent l'une après
/// l'autre, et un petit morceau de tube a parfois un faux contact.
///
/// Sécurité (épilepsie photosensible, WCAG 2.3.1 : 3 flashs par seconde au
/// plus). Un crépitement compte au plus deux coupures et deux crépitements sont
/// espacés d'au moins une seconde, quel que soit le morceau : jamais plus de
/// 3 coupures dans la même seconde. Le faux contact, plus rapide, ne touche
/// qu'un morceau de tube de quelques millimètres.
class NeonSignal {
  NeonSignal(this.zones, this.preset) : levels = List<double>.filled(zones.length, 1);

  final List<NeonZone> zones;
  final NeonPreset preset;

  /// Niveau de chaque enseigne : 1 = comme sur la photo, 0 = éteinte.
  final List<double> levels;
  NeonSpark? spark;

  static const double _minGap = 1;

  final List<_Burst> _bursts = [];
  int _burstCount = 0;
  double? _nextBurst;
  double _lastBurst = double.negativeInfinity;

  double _shownWidth = 0, _shownHeight = 0;
  List<int> _crackling = const [], _sparking = const [];
  int? _sparkIndex;
  int _sparkZone = 0;

  /// Part de l'image visible à l'écran sur chaque axe (0 à 1) : une enseigne
  /// hors du cadre ne doit pas prendre le tour d'une autre.
  void show(double width, double height) {
    if (width == _shownWidth && height == _shownHeight) return;
    _shownWidth = width;
    _shownHeight = height;
    final List<int> visible = [
      for (final (int i, NeonZone zone) in zones.indexed)
        if ((zone.x - 0.5).abs() < width / 2 + zone.halfWidth * 0.3 &&
            (zone.y - 0.5).abs() < height / 2 + zone.halfHeight * 0.3)
          i,
    ];
    final List<int> shown = visible.isEmpty ? List<int>.generate(zones.length, (i) => i) : visible;
    final List<int> sharp = shown.where((i) => zones[i].flicker > 0.5).toList();
    // Que des surfaces lisses : elles frémissent à leur tour, à peine.
    _crackling = sharp.isEmpty ? shown : sharp;
    _sparking = visible.where((i) => zones[i].tubes.isNotEmpty && zones[i].flicker > 0.9).toList();
    _sparkIndex = null;
  }

  /// Calcule [levels] et [spark] à l'instant [now] (secondes, toujours
  /// croissantes). [beat] : durée d'un temps du morceau.
  void advance(double now, {required NeonMusic music, required double beat}) {
    for (int i = 0; i < zones.length; i++) {
      final double breath = 0.65 * _noise(now * 0.35, i + 1) + 0.35 * _noise(now * 0.9, i + 31);
      levels[i] = 1 + preset.up * zones[i].flicker * (0.25 + 0.75 * breath) * (0.5 + 0.5 * music.energy);
    }
    if (_crackling.isNotEmpty) _scheduleBurst(now, beat, music.kick);
    _bursts.removeWhere((burst) => now - burst.start > _Burst.lifetime);
    for (final _Burst burst in _bursts) {
      final double flicker = zones[burst.zone].flicker;
      levels[burst.zone] = levels[burst.zone] * (1 - preset.down * flicker * burst.cutAt(now)) +
          preset.strike * flicker * burst.strikeAt(now);
    }
    spark = _sparkAt(now);
  }

  /// Réduction des animations demandée au système : enseignes allumées, fixes.
  void hold() {
    for (int i = 0; i < zones.length; i++) {
      levels[i] = 1 + preset.up * zones[i].flicker * 0.5;
    }
    _bursts.clear();
    spark = null;
  }

  /// Le crépitement part sur le coup de basse le plus proche de son heure ; sans
  /// basse, un demi-temps plus tard.
  void _scheduleBurst(double now, double beat, bool kick) {
    final double due = _nextBurst ??= now;
    if (now < due - beat / 2 || now - _lastBurst < _minGap) return;
    if (!kick && now < due + beat / 2) return;
    _bursts.add(_Burst(_burstCount, now, _turn(_burstCount, _crackling)));
    _burstCount++;
    _lastBurst = now;
    // Écran resté masqué : on repart de maintenant, sans rattraper le retard.
    _nextBurst = math.max(due, now - beat) + preset.burstEvery;
  }

  NeonSpark? _sparkAt(double now) {
    if (_sparking.isEmpty) return null;
    final int index = ((now + 0.5) / preset.sparkEvery).floor();
    final double local = now + 0.5 - index * preset.sparkEvery;
    final double duration = math.min(preset.sparkEvery * 0.72, 0.7 + 0.7 * _hash(index * 9.7 + 2));
    if (local > duration) return null;
    if (index != _sparkIndex) {
      _sparkIndex = index;
      _sparkZone = _turn(index + 1000, _sparking);
    }
    final List<(double, double)> points = [
      for (final (double x, double y) in zones[_sparkZone].tubes)
        if ((x - 0.5).abs() < _shownWidth / 2 && (y - 0.5).abs() < _shownHeight / 2) (x, y),
    ];
    if (points.isEmpty) return null;
    final (double x, double y) = points[(_hash(index * 4.3 + 11) * points.length).floor()];
    final double envelope = smoothstep(0, 0.03, local) * (1 - smoothstep(duration - 0.08, duration, local));
    final double crackle = _noise(now * 15, index + 5) * 1.9 - 1.25;
    return (x: x, y: y, level: math.max(0.04, 1 + envelope * preset.spark * crackle));
  }

  /// Tirage sans remise : toutes les enseignes passent avant qu'une revienne, et
  /// jamais deux fois de suite la même.
  static int _turn(int index, List<int> candidates) {
    List<int> round(int number) {
      final List<(double, int)> drawn = [
        for (final (int j, int candidate) in candidates.indexed) (_hash(number * 31.7 + j * 3.1 + 5), candidate),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final (_, int candidate) in drawn) candidate];
    }

    final int number = index ~/ candidates.length;
    final List<int> order = round(number);
    if (number > 0 && candidates.length > 1 && round(number - 1).last == order.first) {
      order.insert(1, order.removeAt(0));
    }
    return order[index % candidates.length];
  }
}

/// Hasard reproductible : une image donnée à un instant donné rend toujours les
/// mêmes pixels, ce qui permet de tester et de comparer.
double _hash(double n) => (math.sin(n * 127.1 + 311.7) * 43758.5453) % 1;

double _noise(double x, int seed) {
  final int cell = x.floor();
  final double t = x - cell, blend = t * t * (3 - 2 * t);
  return _hash(cell + seed * 57.3) * (1 - blend) + _hash(cell + 1 + seed * 57.3) * blend;
}
