import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Enseigne rectangulaire : coins compris, couleur, et épaisseur du trait
/// (0 = pleine).
typedef _Sign = (int, int, int, int, int, int, int, int);

const List<_Sign> _street = [
  (8, 10, 22, 30, 255, 40, 170, 2),
  (40, 8, 43, 44, 40, 120, 255, 0),
  (60, 20, 84, 34, 30, 90, 230, 0),
  (62, 26, 82, 27, 220, 235, 255, 0),
  (58, 48, 90, 49, 250, 60, 190, 0),
];

/// Images calculées, identiques au pixel près à celles de
/// `tasks/behind-window/outils/reference.mjs` (entiers seulement), d'où viennent
/// les résultats attendus de `neon_reference.json`.
class NeonScene {
  const NeonScene(this.width, this.height, this._signs, {this.sky = false, this.dim = 1});

  final int width;
  final int height;
  final List<_Sign> _signs;
  final bool sky;
  final int dim;

  Uint8List get rgba {
    final Uint8List bytes = Uint8List(width * height * 4);
    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        int r = 10 + (x * 7 + y * 3) % 9, g = 12 + (x * 5 + y * 11) % 7, b = 22 + (x * 3 + y * 5) % 11;
        // Ciel rose, bande pâle à l'horizon, puis deux tours : le ciel vu entre
        // elles forme une bande étroite aux bords sombres.
        final bool tower = y >= 24 && ((x >= 30 && x < 45) || (x >= 53 && x < 68));
        if (sky && y < 50 && !tower) {
          final bool pale = y >= 20 && y < 24;
          (r, g, b) = (230, pale ? 154 : 80, pale ? 205 : 190);
        }
        for (final (int x0, int y0, int x1, int y1, int red, int green, int blue, int line) in _signs) {
          final bool inside = x >= x0 && x <= x1 && y >= y0 && y <= y1;
          final bool hollow = line > 0 && x >= x0 + line && x <= x1 - line && y >= y0 + line && y <= y1 - line;
          if (inside && !hollow) (r, g, b) = (red, green, blue);
        }
        bytes.setAll((y * width + x) * 4, [r ~/ dim, g ~/ dim, b ~/ dim, 255]);
      }
    }
    return bytes;
  }
}

const Map<String, NeonScene> neonScenes = {
  'rue': NeonScene(96, 64, _street),
  'penombre': NeonScene(96, 64, _street, dim: 2),
  'portrait': NeonScene(96, 150, [
    ..._street,
    (20, 90, 70, 93, 60, 90, 250, 0),
    (10, 120, 40, 140, 240, 50, 180, 3),
  ]),
  'ciel': NeonScene(96, 80, [(72, 60, 84, 64, 40, 110, 255, 0)], sky: true),
  'vert': NeonScene(96, 64, [
    (10, 12, 30, 15, 40, 230, 90, 0),
    (44, 20, 70, 40, 255, 140, 20, 2),
    (20, 44, 60, 46, 50, 240, 80, 0),
  ]),
  'terne': NeonScene(96, 64, [(20, 20, 70, 40, 150, 150, 146, 0)]),
};

/// Résultats de `neon.js`, le moteur réglé en vidéo avec l'utilisateur.
Map<String, dynamic> loadNeonReference() => jsonDecode(
      File('test/core/theme/vibe_engine/neon/neon_reference.json').readAsStringSync(),
    ) as Map<String, dynamic>;
