import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/animation/tempo_sync/tempo_sync_controller.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/player/widgets/behind_window_background.dart';

/// Rendu réel : le shader est exécuté et ses pixels relus.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const int width = 60;
  const int height = 90;
  late Directory dir;
  late String pinkSign;
  late String blueSign;
  late String greyWall;

  /// Image aux proportions de l'écran.
  Future<String> savePhoto(String name, void Function(Canvas) paint) async {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final ui.Image image = await recorder.endRecording().toImage(240, 360);
    final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
    final File file = File('${dir.path}/$name.png');
    await file.writeAsBytes(png!.buffer.asUint8List());
    return file.path;
  }

  /// Nuit sombre et une enseigne de [color] au centre.
  Future<String> paintSign(String name, Color color) => savePhoto(
        name,
        (canvas) => canvas
          ..drawRect(const Rect.fromLTWH(0, 0, 240, 360), Paint()..color = const Color(0xFF0A0A14))
          ..drawRect(const Rect.fromLTWH(105, 120, 30, 120), Paint()..color = color),
      );

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('vibe_window');
    pinkSign = await paintSign('rose', const Color(0xFFFF20C0));
    blueSign = await paintSign('bleu', const Color(0xFF20A0FF));
    // Aucune enseigne, mais des contrastes que les gouttes déforment.
    greyWall = await savePhoto('gris', (canvas) {
      for (int i = 0; i < 12; i++) {
        final Color color = i.isEven ? const Color(0xFF101010) : const Color(0xFF909090);
        canvas.drawRect(Rect.fromLTWH(i * 20, 0, 20, 360), Paint()..color = color);
      }
    });
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  Future<TempoSyncController> show(
    WidgetTester tester,
    String? path, {
    WindowAnimation animation = WindowAnimation.neon,
    bool rain = false,
    bool reduceMotion = false,
    TempoSyncController? tempo,
  }) async {
    TempoSyncController controller;
    if (tempo == null) {
      // Pas `vsync: tester` : il exige que l'horloge soit arrêtée avant la fin
      // du test, donc avant `addTearDown`.
      controller = TempoSyncController(vsync: const TestVSync())..start();
      addTearDown(controller.dispose);
    } else {
      controller = tempo;
    }
    await tester.pumpWidget(MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Center(
        child: SizedBox(
          width: width.toDouble(),
          height: height.toDouble(),
          child: RepaintBoundary(
            child: BehindWindowBackground(tempo: controller, imagePath: path, animation: animation, rain: rain),
          ),
        ),
      ),
    ));
    return controller;
  }

  /// Laisse avancer les vrais chargements : shader, fichier, décodages, isolate.
  Future<void> load(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  }

  Future<Uint8List> pixels(WidgetTester tester, {Finder? of}) async {
    final RenderRepaintBoundary boundary = tester.renderObject(of ?? find.byType(RepaintBoundary).last);
    return (await tester.runAsync(() async {
      final ui.Image image = await boundary.toImage();
      final ByteData? data = await image.toByteData();
      image.dispose();
      return data!.buffer.asUint8List();
    }))!;
  }

  Color at(Uint8List rgba, int x, int y) {
    final int i = (y * width + x) * 4;
    return Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]);
  }

  /// Attend que le milieu de l'écran, donc l'enseigne, remplisse [condition].
  Future<Color> waitForCentre(WidgetTester tester, bool Function(Color) condition, {Finder? of}) async {
    for (int i = 0; i < 120; i++) {
      await load(tester);
      final Color centre = at(await pixels(tester, of: of), width ~/ 2, height ~/ 2);
      if (condition(centre)) return centre;
    }
    fail('image jamais affichée');
  }

  testWidgets('without a readable picture, a plain night', (tester) async {
    final File garbage = File('${dir.path}/illisible.png')..writeAsBytesSync(List<int>.generate(256, (i) => i));
    for (final String? path in [null, '', '${dir.path}/absent.png', garbage.path]) {
      await show(tester, path);
      for (int i = 0; i < 8; i++) {
        await load(tester);
      }
      expect(at(await pixels(tester), width ~/ 2, height ~/ 2), kWindowNight, reason: '$path');
    }
  });

  testWidgets('the picture shows, and its sign flares and cuts out', (tester) async {
    await show(tester, pinkSign);
    await waitForCentre(tester, (c) => c.r > c.b);
    // À côté de l'enseigne : la nuit de la photo, à peine éclairée.
    expect(at(await pixels(tester), 12, 45).computeLuminance(), lessThan(0.1));

    final List<double> sign = [];
    for (int i = 0; i < 130; i++) {
      await tester.pump(const Duration(milliseconds: 40));
      sign.add(at(await pixels(tester), width ~/ 2, height ~/ 2).computeLuminance());
    }
    sign.sort();
    expect(sign.last, greaterThan(0.25));
    expect(sign.first, lessThan(sign.last * 0.4));
    // Seule enseigne de l'image, elle prend tous les crépitements : elle reste
    // quand même allumée la plupart du temps.
    expect(sign[sign.length ~/ 2], greaterThan(sign.last * 0.6));
  });

  testWidgets('the rain can be switched off', (tester) async {
    Future<double> movement(bool rain) async {
      await show(tester, greyWall, rain: rain);
      await waitForCentre(tester, (c) => c != kWindowNight);
      final Uint8List before = await pixels(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final Uint8List after = await pixels(tester);
      double largest = 0;
      // Hors de la buée des bords, qui reste même sans pluie.
      for (int y = 25; y < height - 25; y++) {
        for (int x = 16; x < width - 16; x++) {
          largest = math.max(largest, (at(before, x, y).computeLuminance() - at(after, x, y).computeLuminance()).abs());
        }
      }
      return largest;
    }

    expect(await movement(false), 0);
    expect(await movement(true), greaterThan(0.01));
  });

  testWidgets('nothing moves when the phone asks for less motion', (tester) async {
    await show(tester, pinkSign, rain: true, reduceMotion: true, animation: WindowAnimation.nightCity);
    await waitForCentre(tester, (c) => c.r > c.b);
    final Uint8List before = await pixels(tester);
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 700));
      expect(await pixels(tester), before);
    }
  });

  testWidgets('another picture replaces the first one', (tester) async {
    final TempoSyncController tempo = await show(tester, pinkSign);
    await waitForCentre(tester, (c) => c.r > c.b);

    await show(tester, blueSign, tempo: tempo);
    // Jamais l'ancienne enseigne sous la nouvelle Vibe, même le temps du chargement.
    await tester.pump(const Duration(milliseconds: 16));
    final Color meanwhile = at(await pixels(tester), width ~/ 2, height ~/ 2);
    expect(meanwhile.r, lessThanOrEqualTo(meanwhile.b));

    final Color blue = await waitForCentre(tester, (c) => c.b > c.r && c != kWindowNight);
    expect(blue.b, greaterThan(0.5));
  });

  testWidgets('coming back before the other picture is ready keeps the first one', (tester) async {
    final TempoSyncController tempo = await show(tester, pinkSign);
    await waitForCentre(tester, (c) => c.r > c.b);

    await show(tester, blueSign, tempo: tempo);
    await show(tester, pinkSign, tempo: tempo);
    // Largement le temps que l'image abandonnée finisse de charger.
    for (int i = 0; i < 40; i++) {
      await load(tester);
      expect(at(await pixels(tester), width ~/ 2, height ~/ 2), isNot(kWindowNight), reason: 'image $i');
    }

    // Et l'autre se charge bien quand on y retourne.
    await show(tester, blueSign, tempo: tempo);
    await waitForCentre(tester, (c) => c.b > c.r && c != kWindowNight);
  });

  /// Le Lecteur, qui reste derrière la page Vibe, et la vignette de cette page.
  Future<void> showTwo(WidgetTester tester, TempoSyncController tempo, {String? player, String? tile}) =>
      tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(),
        child: Column(
          children: [
            for (final (String key, String? path) in [('lecteur', player), ('vignette', tile)])
              if (path != null)
                RepaintBoundary(
                  key: ValueKey(key),
                  child: SizedBox(
                    width: width.toDouble(),
                    height: height.toDouble(),
                    child: BehindWindowBackground(
                      tempo: tempo,
                      imagePath: path,
                      animation: WindowAnimation.neon,
                      rain: false,
                    ),
                  ),
                ),
          ],
        ),
      ));
  final Finder player = find.byKey(const ValueKey('lecteur'));
  final Finder tile = find.byKey(const ValueKey('vignette'));

  testWidgets('the Vibe page of another playlist never puts out the player behind it', (tester) async {
    final TempoSyncController tempo = TempoSyncController(vsync: const TestVSync())..start();
    addTearDown(tempo.dispose);
    await showTwo(tester, tempo, player: pinkSign);
    await waitForCentre(tester, (c) => c.r > c.b, of: player);

    await showTwo(tester, tempo, player: pinkSign, tile: blueSign);
    await waitForCentre(tester, (c) => c.b > c.r && c != kWindowNight, of: tile);
    await waitForCentre(tester, (c) => c.r > c.b, of: player);

    await showTwo(tester, tempo, player: pinkSign);
    await tester.pump(const Duration(milliseconds: 16));
    final Color back = at(await pixels(tester, of: player), width ~/ 2, height ~/ 2);
    expect(back.r, greaterThan(back.b));
  });

  testWidgets('the player and the tile of the same playlist both show the picture being decoded', (tester) async {
    final TempoSyncController tempo = TempoSyncController(vsync: const TestVSync())..start();
    addTearDown(tempo.dispose);
    // Une copie : aucune autre instance ne l'a déjà décodée.
    final String fresh = File(pinkSign).copySync('${dir.path}/neuve.png').path;
    await showTwo(tester, tempo, player: fresh, tile: fresh);
    await waitForCentre(tester, (c) => c.r > c.b, of: player);
    await waitForCentre(tester, (c) => c.r > c.b, of: tile);
  });
}
