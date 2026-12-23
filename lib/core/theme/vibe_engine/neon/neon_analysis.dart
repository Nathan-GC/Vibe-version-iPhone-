import 'dart:math' as math;
import 'dart:typed_data';

/// Largeur de l'échantillon analysé. Les flous et les seuils ci-dessous sont
/// réglés pour elle : la changer change l'effet.
const int kNeonSampleWidth = 96;

/// Nombre d'emplacements d'enseignes du shader (`uZone[12]`).
const int kNeonMaxZones = 12;

/// Plage de teintes reconnue comme un néon, en tours de cercle (0 à 1).
class NeonHue {
  const NeonHue(this.center, this.halfWidth);

  final double center;
  final double halfWidth;

  /// 1 dans la plage, 0 en dehors, fondu entre les deux.
  double match(double hue) {
    final double distance = ((hue - center + 0.5) % 1 - 0.5).abs();
    return 1 - smoothstep(halfWidth, halfWidth + 0.045, distance);
  }
}

const NeonHue kNeonPink = NeonHue(318 / 360, 38 / 360);
const NeonHue kNeonBlue = NeonHue(222 / 360, 40 / 360);

/// Une enseigne : rectangle aux bords fondus, en coordonnées d'image (0 à 1).
/// Elle s'allume et s'éteint d'un seul bloc.
class NeonZone {
  const NeonZone({
    required this.x,
    required this.y,
    required this.halfWidth,
    required this.halfHeight,
    required this.isBlue,
    required this.flicker,
    required this.tubes,
  });

  final double x;
  final double y;
  final double halfWidth;
  final double halfHeight;

  /// Seconde famille de teintes (le bleu, ou la 2e teinte dominante).
  final bool isBlue;

  /// À quel point elle peut se couper : 1 pour une enseigne, 0,15 pour une
  /// surface lisse (ciel, mur), qui respire mais ne s'éteint jamais.
  final double flicker;

  /// Points posés sur ses tubes, là où un faux contact peut grésiller.
  final List<(double, double)> tubes;
}

/// Tout ce que l'effet doit savoir d'une image, calculé une seule fois.
class NeonAnalysis {
  const NeonAnalysis({
    required this.width,
    required this.height,
    required this.glow,
    required this.tubes,
    required this.zones,
    required this.exposure,
    required this.gain,
    required this.pink,
    required this.blue,
  });

  final int width;
  final int height;

  /// Lumière des enseignes, étalée (RGBA opaque).
  final Uint8List glow;

  /// Carte des tubes, en gris (RGBA opaque). Séparée de [glow] : rangée dans
  /// son canal alpha, elle fausserait les couleurs (Flutter attend des pixels
  /// prémultipliés).
  final Uint8List tubes;

  /// Au plus [kNeonMaxZones], de la plus forte à la plus faible.
  final List<NeonZone> zones;

  /// Luminosité des parties les plus vives : dans une photo sombre, un néon est
  /// vif par rapport au reste de l'image, pas dans l'absolu.
  final double exposure;

  /// Force du halo, réduite sur une image déjà très colorée, qui brûlerait.
  final double gain;

  final NeonHue pink;
  final NeonHue blue;

  /// Image sans aucun néon, ou analyse impossible : rien ne s'allume.
  static final NeonAnalysis dark = NeonAnalysis(
    width: 1,
    height: 1,
    glow: Uint8List.fromList(const [0, 0, 0, 255]),
    tubes: Uint8List.fromList(const [0, 0, 0, 255]),
    zones: const [],
    exposure: 1,
    gain: 1,
    pink: kNeonPink,
    blue: kNeonBlue,
  );
}

/// Trouve les néons de [rgba] (octets RGBA, `width * height * 4`) : le rose et
/// le bleu, sinon les deux teintes vives dominantes de l'image.
///
/// Portage de `tasks/behind-window/outils/neon.js`, réglé en vidéo avec
/// l'utilisateur : mêmes seuils, mêmes résultats (voir neon_analysis_test).
/// Pure et sans I/O, à lancer hors du fil d'affichage. `null` si les octets ne
/// correspondent pas à la taille annoncée.
NeonAnalysis? analyzeNeon(Uint8List rgba, int width, int height) {
  if (width <= 0 || height <= 0 || rgba.length != width * height * 4) return null;
  final _Pixels pixels = _Pixels(rgba, width, height);
  final (NeonAnalysis found, double share) = _analyze(pixels, kNeonPink, kNeonBlue);
  if (share >= 0.02) return found;
  final (double, double)? hues = _dominantHues(pixels);
  if (hues == null) return found;
  return _analyze(pixels, NeonHue(hues.$1, kNeonPink.halfWidth), NeonHue(hues.$2, kNeonBlue.halfWidth)).$1;
}

double smoothstep(double from, double to, double x) {
  final double t = ((x - from) / (to - from)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

class _Pixels {
  _Pixels(this.rgba, this.width, this.height)
      : count = width * height,
        light = Float32List(width * height) {
    for (int i = 0; i < count; i++) {
      light[i] = math.max(rgba[i * 4], math.max(rgba[i * 4 + 1], rgba[i * 4 + 2])) / 255;
    }
  }

  final Uint8List rgba;
  final int width;
  final int height;
  final int count;

  /// Composante la plus forte de chaque pixel, de 0 à 1.
  final Float32List light;

  double channel(int pixel, int c) => rgba[pixel * 4 + c] / 255;

  (double, double, double) hsv(int pixel) {
    final double r = channel(pixel, 0), g = channel(pixel, 1), b = channel(pixel, 2);
    final double value = math.max(r, math.max(g, b));
    final double delta = value - math.min(r, math.min(g, b));
    if (delta < 1e-6) return (0, 0, value);
    final double sextant = value == r
        ? ((g - b) / delta) % 6
        : value == g
            ? (b - r) / delta + 2
            : (r - g) / delta + 4;
    return (sextant / 6, delta / value, value);
  }

  /// Flou gaussien séparable, bords prolongés.
  Float32List blur(Float32List source, double sigma) {
    final int radius = (sigma * 2.6).ceil();
    final Float64List kernel = Float64List(radius * 2 + 1);
    double sum = 0;
    for (int i = -radius; i <= radius; i++) {
      sum += kernel[i + radius] = math.exp(-i * i / (2 * sigma * sigma));
    }
    final Float32List rows = Float32List(count), result = Float32List(count);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        double total = 0;
        for (int i = -radius; i <= radius; i++) {
          total += source[y * width + (x + i).clamp(0, width - 1)] * kernel[i + radius];
        }
        rows[y * width + x] = total / sum;
      }
    }
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        double total = 0;
        for (int i = -radius; i <= radius; i++) {
          total += rows[(y + i).clamp(0, height - 1) * width + x] * kernel[i + radius];
        }
        result[y * width + x] = total / sum;
      }
    }
    return result;
  }
}

/// Analyse pour deux familles de teintes, et part de l'image qu'elles occupent.
(NeonAnalysis, double) _analyze(_Pixels pixels, NeonHue pink, NeonHue blue) {
  final int width = pixels.width, height = pixels.height, count = pixels.count;
  final Float32List light = pixels.light;
  final Float32List sorted = Float32List.fromList(light)..sort();
  final double exposure = (sorted[(count * 0.97).floor()] / 0.9).clamp(0.5, 1.0);

  // Part rose et part bleue de chaque pixel, et sa couleur ainsi pondérée.
  final Float32List pinkMap = Float32List(count), blueMap = Float32List(count);
  final List<Float32List> color = [for (int c = 0; c < 3; c++) Float32List(count)];
  double share = 0;
  for (int i = 0; i < count; i++) {
    final (double hue, double saturation, double value) = pixels.hsv(i);
    final double strength = smoothstep(0.2, 0.5, saturation) * smoothstep(0.34, 0.74, value / exposure);
    pinkMap[i] = pink.match(hue) * strength;
    blueMap[i] = blue.match(hue) * strength;
    share += pinkMap[i] + blueMap[i];
    final double mask = math.max(pinkMap[i], blueMap[i]);
    for (int c = 0; c < 3; c++) {
      color[c][i] = pixels.channel(i, c) * mask;
    }
  }
  share /= count;

  // Halo : un flou serré (le tube) plus un flou large (la lumière dans la brume).
  final Uint8List glow = Uint8List(count * 4);
  for (int c = 0; c < 3; c++) {
    final Float32List near = pixels.blur(color[c], width * 0.018), far = pixels.blur(color[c], width * 0.06);
    for (int i = 0; i < count; i++) {
      glow[i * 4 + c] = (255 * math.min(1, near[i] * 0.55 + far[i] * 0.6)).round();
    }
  }

  final Float32List tubes = _tubes(pixels, exposure);
  final Uint8List tubeBytes = Uint8List(count * 4);
  for (int i = 0; i < count; i++) {
    glow[i * 4 + 3] = tubeBytes[i * 4 + 3] = 255;
    tubeBytes.fillRange(i * 4, i * 4 + 3, (255 * math.min(1, tubes[i] * 1.25)).round());
  }

  final Float32List around = pixels.blur(light, width * 0.03);
  final List<_Region> regions = [
    for (final (int family, Float32List map) in [pinkMap, blueMap].indexed)
      ..._regions(pixels, pixels.blur(map, width * 0.009), around, tubes, exposure, isBlue: family == 1),
  ]
    ..removeWhere((region) => region.weight <= count * 0.0012)
    ..sort((a, b) => b.weight.compareTo(a.weight));

  return (
    NeonAnalysis(
      width: width,
      height: height,
      glow: glow,
      tubes: tubeBytes,
      zones: [for (final _Region region in regions.take(kNeonMaxZones)) region.toZone(width, height)],
      exposure: exposure,
      gain: math.min(1, 0.3 / math.max(1e-6, share)),
      pink: pink,
      blue: blue,
    ),
    share,
  );
}

/// Un tube est une crête : plus clair que ses DEUX côtés. Un bord de ciel ou de
/// mur ne l'est que d'un seul, il ne doit donc jamais grésiller.
Float32List _tubes(_Pixels pixels, double exposure) {
  final int width = pixels.width, height = pixels.height;
  final Float32List soft = pixels.blur(pixels.light, width * 0.008);
  double at(int x, int y) => soft[y.clamp(0, height - 1) * width + x.clamp(0, width - 1)];

  final Float32List ridges = Float32List(pixels.count);
  final List<int> steps = [
    for (final double f in const [0.022, 0.04, 0.06]) math.max(2, (width * f).round())
  ];
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      final double center = at(x, y);
      double ridge = 0;
      for (final int d in steps) {
        ridge = math.max(ridge, center - math.max(at(x - d, y), at(x + d, y)));
        ridge = math.max(ridge, center - math.max(at(x, y - d), at(x, y + d)));
      }
      ridges[y * width + x] = smoothstep(0.06, 0.16, ridge / exposure);
    }
  }
  return pixels.blur(ridges, width * 0.006);
}

/// Bassin en cours de remplissage : son sommet et son cadre.
class _Basin {
  _Basin(this.peak, int x, int y)
      : left = x,
        right = x,
        top = y,
        bottom = y;

  final double peak;
  int left, right, top, bottom;

  int widthWith(_Basin other) => math.max(right, other.right) - math.min(left, other.left);
  int heightWith(_Basin other) => math.max(bottom, other.bottom) - math.min(top, other.top);

  void include(int x0, int x1, int y0, int y1) {
    left = math.min(left, x0);
    right = math.max(right, x1);
    top = math.min(top, y0);
    bottom = math.max(bottom, y1);
  }
}

/// Mesures d'une enseigne, cumulées pixel par pixel.
class _Region {
  _Region({required this.isBlue});

  final bool isBlue;
  int pixels = 0;
  double weight = 0, sumX = 0, sumY = 0, sumXX = 0, sumYY = 0;
  final List<double> contrasts = [], lights = [];
  final List<(double, double)> tubes = [];
  final Map<_Region, int> contacts = {};
  late double flicker, medianLight;

  NeonZone toZone(int width, int height) {
    final double x = sumX / weight, y = sumY / weight;
    // Demi-côté d'un rectangle plein = √3 × écart-type.
    double halfSide(double squares, double mean) => math.sqrt(3 * math.max(0, squares / weight - mean * mean));
    return NeonZone(
      x: x / width,
      y: y / height,
      halfWidth: math.max(0.016, halfSide(sumXX, x) / width),
      halfHeight: math.max(0.016, halfSide(sumYY, y) / height),
      isBlue: isBlue,
      flicker: flicker,
      tubes: [for (final (double tx, double ty) in tubes) (tx / width, ty / height)],
    );
  }
}

/// Découpe [map] en enseignes : on « inonde » la carte des pixels les plus vifs
/// aux plus ternes. Deux sommets séparés par un creux peu marqué sont la même
/// enseigne, un creux net les sépare. Au-delà d'une taille maximale on ne
/// fusionne plus : une rue entière ne doit jamais clignoter d'un bloc.
List<_Region> _regions(
  _Pixels pixels,
  Float32List map,
  Float32List around,
  Float32List tubes,
  double exposure, {
  required bool isBlue,
}) {
  final int width = pixels.width, height = pixels.height, count = pixels.count;
  final double maxSide = 0.62 * math.min(width, height);
  final Int32List label = Int32List(count)..fillRange(0, count, -1);
  final List<int> parent = [];
  final List<_Basin> basins = [];
  int root(int a) {
    while (parent[a] != a) {
      a = parent[a];
    }
    return a;
  }

  final List<int> order = [
    for (int i = 0; i < count; i++)
      if (map[i] > 0.2) i,
  ]..sort((a, b) {
      final int byValue = map[b].compareTo(map[a]);
      return byValue != 0 ? byValue : a - b;
    });

  for (final int i in order) {
    final int x = i % width, y = i ~/ width;
    final List<int> near = {
      if (x > 0 && label[i - 1] >= 0) root(label[i - 1]),
      if (x + 1 < width && label[i + 1] >= 0) root(label[i + 1]),
      if (y > 0 && label[i - width] >= 0) root(label[i - width]),
      if (y + 1 < height && label[i + width] >= 0) root(label[i + width]),
    }.toList()
      ..sort((a, b) {
        final int byPeak = basins[b].peak.compareTo(basins[a].peak);
        return byPeak != 0 ? byPeak : a - b;
      });
    if (near.isEmpty) {
      label[i] = parent.length;
      parent.add(parent.length);
      basins.add(_Basin(map[i], x, y));
      continue;
    }
    final int main = near.first;
    final _Basin basin = basins[main];
    for (final int other in near.skip(1)) {
      final _Basin candidate = basins[other];
      if (map[i] > 0.62 * candidate.peak &&
          basin.widthWith(candidate) <= maxSide &&
          basin.heightWith(candidate) <= maxSide) {
        parent[other] = main;
        basin.include(candidate.left, candidate.right, candidate.top, candidate.bottom);
      }
    }
    basin.include(x, x, y, y);
    label[i] = main;
  }

  final Map<int, _Region> regions = {};
  final double tubeSpacing = 0.07 * math.min(width, height);
  for (final int i in order) {
    final _Region region = regions.putIfAbsent(root(label[i]), () => _Region(isBlue: isBlue));
    final double w = map[i], x = i % width + 0.5, y = i ~/ width + 0.5;
    region
      ..pixels += 1
      ..weight += w
      ..sumX += w * x
      ..sumY += w * y
      ..sumXX += w * x * x
      ..sumYY += w * y * y
      ..contrasts.add((pixels.light[i] - around[i]) / exposure)
      ..lights.add(pixels.light[i]);
    if (tubes[i] > 0.5 &&
        region.tubes.length < 6 &&
        region.tubes.every((p) => math.sqrt(math.pow(p.$1 - x, 2) + math.pow(p.$2 - y, 2)) > tubeSpacing)) {
      region.tubes.add((x, y));
    }
  }
  _spotSmoothSurfaces(regions.values.toList(), count);
  _joinToSmoothNeighbours(order, regions, (i) => label[i] < 0 ? null : regions[root(label[i])], width, count);
  return regions.values.toList();
}

double _quantile(List<double> values, double q) => (values..sort())[(values.length * q).floor()];

/// Surface lisse (ciel, mur) ou d'un quart de l'image : ce n'est pas une
/// enseigne. Elle respire, elle ne s'éteint jamais. Dès un huitième, elle
/// s'éteint de moins en moins : une enseigne et tout le mur qu'elle éclaire
/// laisseraient un trou noir.
void _spotSmoothSurfaces(List<_Region> regions, int count) {
  for (final _Region region in regions) {
    final double contrasted = smoothstep(0.095, 0.13, _quantile(region.contrasts, 0.95));
    region
      ..flicker = 0.15 + 0.85 * math.min(contrasted, 1 - smoothstep(0.12, 0.26, region.pixels / count))
      ..medianLight = _quantile(region.lights, 0.5);
  }
}

/// Une bande de ciel entre deux immeubles a deux bords sombres, comme un tube.
/// Si elle touche largement une grande surface lisse de même couleur sans être
/// plus claire qu'elle, elle en fait partie.
void _joinToSmoothNeighbours(
  List<int> order,
  Map<int, _Region> regions,
  _Region? Function(int pixel) regionAt,
  int width,
  int count,
) {
  for (final int i in order) {
    for (final int j in [if (i % width + 1 < width) i + 1, if (i + width < count) i + width]) {
      final _Region a = regionAt(i)!;
      final _Region? b = regionAt(j);
      if (b == null || identical(a, b)) continue;
      a.contacts.update(b, (n) => n + 1, ifAbsent: () => 1);
      b.contacts.update(a, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  final List<(_Region, double)> smooth = [
    for (final _Region region in regions.values)
      if (region.flicker < 0.5 && region.pixels > 0.02 * count) (region, region.flicker),
  ];
  for (final _Region region in regions.values) {
    for (final (_Region surface, double flicker) in smooth) {
      if ((region.contacts[surface] ?? 0) >= 0.5 * math.sqrt(region.pixels) &&
          region.medianLight <= 1.15 * surface.medianLight) {
        region.flicker = math.min(region.flicker, flicker);
      }
    }
  }
}

/// Les deux teintes vives les plus présentes, ou `null` pour une image terne :
/// rien ne doit alors s'allumer. Une image d'une seule teinte reçoit sa
/// complémentaire en second.
(double, double)? _dominantHues(_Pixels pixels) {
  const int slices = 36;
  final Float32List bins = Float32List(slices);
  for (int i = 0; i < pixels.count; i++) {
    final (double hue, double saturation, double value) = pixels.hsv(i);
    bins[(hue * slices).floor() % slices] += smoothstep(0.35, 0.7, saturation) * smoothstep(0.4, 0.8, value);
  }
  final List<double> soft = [
    for (int i = 0; i < slices; i++) bins[(i - 1) % slices] * 0.5 + bins[i] + bins[(i + 1) % slices] * 0.5,
  ];
  int strongest(double Function(int slice) weight) {
    int best = 0;
    for (int i = 1; i < slices; i++) {
      if (weight(i) > weight(best)) best = i;
    }
    return best;
  }

  final int first = strongest((i) => soft[i]);
  if (soft[first] < pixels.count * 0.004) return null;
  double farFromFirst(int i) {
    final int gap = (i - first).abs();
    return math.min(gap, slices - gap) >= 7 ? soft[i] : 0;
  }

  int second = strongest(farFromFirst);
  if (farFromFirst(second) <= soft[first] * 0.12) second = (first + slices ~/ 2) % slices;
  return ((first + 0.5) / slices, (second + 0.5) / slices);
}
