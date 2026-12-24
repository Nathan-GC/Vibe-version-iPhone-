import 'dart:io' show Directory, File;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/theme/vibe_engine/neon/neon_analysis.dart';
import 'package:playlist_app/features/player/widgets/window_backdrop.dart';

void main() {
  group('windowDecodeSize', () {
    test('couvre l\'écran en gardant les proportions', () {
      // Portrait 3:4 sur un écran 720×1280 : la hauteur impose l'échelle (0,32).
      expect(windowDecodeSize(3000, 4000, const Size(720, 1280)), (960, 1280));
    });

    test('borne le plus grand côté à 2048', () {
      // Cover exigerait 1800×2400 : ramené à 2048 de haut, proportions gardées.
      expect(windowDecodeSize(3000, 4000, const Size(1080, 2400)), (1536, 2048));
      // Paysage 4:3 sur un écran portrait : cover exigerait 3200×2400.
      expect(windowDecodeSize(4000, 3000, const Size(1080, 2400)), (2048, 1536));
    });

    test('n\'agrandit jamais une image plus petite que l\'écran', () {
      expect(windowDecodeSize(800, 600, const Size(1080, 2400)), (800, 600));
    });

    test('la rotation de l\'écran donne la même taille pour une grande photo', () {
      expect(
        windowDecodeSize(4000, 3000, const Size(2400, 1080)),
        windowDecodeSize(4000, 3000, const Size(1080, 2400)),
      );
    });

    test('écran vide : image bornée seule, jamais zéro', () {
      expect(windowDecodeSize(4096, 2048, Size.zero), (2048, 1024));
      expect(windowDecodeSize(1, 5000, const Size(1080, 2400)), (1, 2048));
    });
  });

  group('windowDecodeSizeChanged', () {
    test('ignore les petits écarts', () {
      expect(windowDecodeSizeChanged((2048, 1536), (2048, 1536)), isFalse);
      expect(windowDecodeSizeChanged((1536, 2048), (1300, 1734)), isFalse);
    });

    test('signale un changement net, dans les deux sens', () {
      expect(windowDecodeSizeChanged((960, 1280), (1536, 2048)), isTrue);
      expect(windowDecodeSizeChanged((1536, 2048), (960, 1280)), isTrue);
    });
  });

  group('loadWindowBackdrop', () {
    testWidgets('décode l\'image écran, la miniature et ses néons', (tester) async {
      final File photo =
          File('${Directory.systemTemp.path}/vibe_window_load_${DateTime.now().microsecondsSinceEpoch}.png');
      final WindowBackdrop? backdrop = await tester.runAsync<WindowBackdrop?>(() async {
        // 400×200, nuit sombre et une "enseigne" magenta à gauche.
        final PictureRecorder recorder = PictureRecorder();
        Canvas(recorder)
          ..drawRect(const Rect.fromLTWH(0, 0, 400, 200), Paint()..color = const Color(0xFF0A0A14))
          ..drawCircle(const Offset(100, 100), 40, Paint()..color = const Color(0xFFFF20C0));
        final Image image = await recorder.endRecording().toImage(400, 200);
        final ByteData? png = await image.toByteData(format: ImageByteFormat.png);
        image.dispose();
        await photo.writeAsBytes(png!.buffer.asUint8List());
        try {
          return await loadWindowBackdrop(photo.path, const Size(200, 100));
        } finally {
          await photo.delete();
        }
      });

      expect(backdrop, isNotNull);
      expect(backdrop!.decodeSize, (200, 100));
      expect((backdrop.sourceWidth, backdrop.sourceHeight), (400, 200));
      expect((backdrop.blur.width, backdrop.blur.height), (48, 24));
      expect((backdrop.glow.width, backdrop.glow.height), (kNeonSampleWidth, 48));
      expect((backdrop.tubes.width, backdrop.tubes.height), (kNeonSampleWidth, 48));
      final NeonZone sign = backdrop.analysis.zones.single;
      expect(sign.isBlue, isFalse);
      expect(sign.x, closeTo(0.25, 0.02));
      expect(sign.y, closeTo(0.5, 0.02));
      // Les textures portent bien l'analyse : la lumière est sur l'enseigne.
      final Uint8List glow = (await tester.runAsync(() => backdrop.glow.toByteData()))!.buffer.asUint8List();
      int redAt(int x, int y) => glow[(y * kNeonSampleWidth + x) * 4];
      expect(redAt(24, 24), greaterThan(200));
      expect(redAt(80, 24), 0);
      backdrop.dispose();
    });

    testWidgets('fichier absent ou illisible : null, sans exception', (tester) async {
      final String base = '${Directory.systemTemp.path}/vibe_window_bad_${DateTime.now().microsecondsSinceEpoch}';
      final (WindowBackdrop?, WindowBackdrop?) results = (await tester.runAsync(() async {
        final File garbage = File('$base.jpg');
        await garbage.writeAsBytes(List<int>.generate(256, (i) => i));
        try {
          return (
            await loadWindowBackdrop('$base.missing.png', const Size(1080, 2400)),
            await loadWindowBackdrop(garbage.path, const Size(1080, 2400)),
          );
        } finally {
          await garbage.delete();
        }
      }))!;
      expect(results.$1, isNull);
      expect(results.$2, isNull);
    });
  });
}
