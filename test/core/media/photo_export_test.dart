import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/media/photo_export.dart';

import 'test_images.dart';

/// Ce que l'export a remis à l'écriture JPEG.
class _Written {
  late Uint8List rgba;
  late int width;
  late int height;

  Future<void> call(Uint8List bytes, int w, int h, String path) async {
    rgba = bytes;
    width = w;
    height = h;
  }

  ui.Color at(double x, double y) {
    final int i = ((y * (height - 1)).round() * width + (x * (width - 1)).round()) * 4;
    return ui.Color.fromARGB(rgba[i + 3], rgba[i], rgba[i + 1], rgba[i + 2]);
  }

  /// Toute la sortie est de cette couleur, à un cheveu près (JPEG, lissage).
  void expectAll(ui.Color color) {
    for (final (double x, double y) in const [(0, 0), (1, 0), (0, 1), (1, 1), (0.5, 0.5)]) {
      final ui.Color actual = at(x, y);
      expect(actual.r, closeTo(color.r, 0.04), reason: 'rouge en $x,$y');
      expect(actual.g, closeTo(color.g, 0.04), reason: 'vert en $x,$y');
      expect(actual.b, closeTo(color.b, 0.04), reason: 'bleu en $x,$y');
      expect(actual.a, 1, reason: 'opacité en $x,$y');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('photo_export_test'));
  tearDown(() => folder.deleteSync(recursive: true));

  Future<_Written> export(File file, ui.Rect crop, ui.Size target) async {
    final OpenedPhoto photo = await openPhoto(file.path);
    final _Written written = _Written();
    await exportPhoto(photo, crop: crop, target: target, output: '${folder.path}/out.jpg', write: written.call);
    photo.dispose();
    return written;
  }

  test('openPhoto gives the original size and a preview of 2048 px at most', () async {
    final OpenedPhoto photo = await openPhoto((await writePng(folder, 'a.png', 3000, 100)).path);

    expect(photo.size, const ui.Size(3000, 100));
    expect(photo.preview.width, 2048);
    photo.dispose();
  });

  test('a small photo is previewed as it is', () async {
    final OpenedPhoto photo = await openPhoto((await writePng(folder, 'a.png', 40, 20)).path);

    expect((photo.preview.width, photo.preview.height), (40, 20));
    photo.dispose();
  });

  test('the kept area is the one asked for', () async {
    final File file = await writePng(folder, 'a.png', 400, 200);
    for (int i = 0; i < 4; i++) {
      // Un peu à l'intérieur du quart : la frontière se lisse avec le voisin.
      final ui.Rect crop = ui.Rect.fromLTWH((i % 2) * 0.5 + 0.05, (i ~/ 2) * 0.5 + 0.05, 0.4, 0.4);

      final _Written written = await export(file, crop, const ui.Size(160, 80));

      expect((written.width, written.height, written.rgba.length), (160, 80, 160 * 80 * 4));
      written.expectAll(kQuarters[i]);
    }
  });

  test('the output has exactly the target size when the photo is large enough', () async {
    final _Written written = await export(
      await writePng(folder, 'a.png', 400, 200),
      const ui.Rect.fromLTWH(0.25, 0, 0.5, 1),
      const ui.Size.square(100),
    );

    expect((written.width, written.height), (100, 100));
  });

  test('a small photo is not enlarged', () async {
    final _Written written = await export(
      await writePng(folder, 'a.png', 40, 20),
      const ui.Rect.fromLTWH(0.25, 0, 0.5, 1),
      const ui.Size.square(1200),
    );

    expect((written.width, written.height, written.rgba.length), (20, 20, 20 * 20 * 4));
  });

  test('beyond the decoding limit the output shrinks instead of being stretched', () async {
    final _Written written = await export(
      await writePng(folder, 'a.png', 5000, 100),
      const ui.Rect.fromLTWH(0, 0, 1, 1),
      const ui.Size(5000, 100),
    );

    // 5 000 px de large ramenés à 4 096 au décodage : la sortie suit.
    expect((written.width, written.height), (4096, 80));
  });

  test('a transparent photo lands on white', () async {
    final _Written written = await export(
      await writePng(folder, 'a.png', 20, 20, fill: null),
      const ui.Rect.fromLTWH(0, 0, 1, 1),
      const ui.Size.square(20),
    );

    written.expectAll(const ui.Color(0xFFFFFFFF));
  });

  test('the orientation of the photo is applied to its size and its pixels', () async {
    final File file = File('${folder.path}/r.jpg')..writeAsBytesSync(kRotatedJpeg);
    final OpenedPhoto photo = await openPhoto(file.path);
    expect(photo.size, const ui.Size(16, 32));
    expect((photo.preview.width, photo.preview.height), (16, 32));
    photo.dispose();

    final _Written top = await export(file, const ui.Rect.fromLTWH(0.1, 0.05, 0.8, 0.35), const ui.Size(12, 10));

    top.expectAll(const ui.Color(0xFFFF0000));
  });

  test('a missing or unreadable file throws', () async {
    final File broken = File('${folder.path}/broken.jpg')..writeAsStringSync('pas une image');

    await expectLater(openPhoto(broken.path), throwsA(anything));
    await expectLater(openPhoto('${folder.path}/absent.jpg'), throwsA(anything));
  });

  test('a failed JPEG write leaves neither the output nor the raw bytes', () async {
    // FFmpeg n'existe pas en test : l'appel échoue, comme un encodage raté.
    final String output = '${folder.path}/out.jpg';
    File(output).writeAsStringSync('reste');

    await expectLater(writeJpeg(Uint8List(16), 2, 2, output), throwsA(anything));

    expect(folder.listSync(), isEmpty);
  });
}
