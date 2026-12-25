import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/media/crop_frame.dart';
import 'package:playlist_app/core/media/crop_geometry.dart';

import '../../support/app_fonts.dart';

const Size _media = Size(2000, 1000);
const Key _child = Key('media');

void main() {
  setUpAll(loadAppFonts);

  late Rect crop;
  late List<Rect> changes;

  Future<void> pump(WidgetTester tester, {Size size = const Size(400, 600), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => CropFrame(
            mediaSize: _media,
            aspectRatio: 0.5,
            crop: crop,
            onChanged: (value) => setState(() {
              changes.add(value);
              crop = value;
            }),
            child: const ColoredBox(key: _child, color: Colors.teal),
          ),
        ),
      ),
    ));
  }

  setUp(() {
    crop = centeredCrop(_media, 0.5);
    changes = [];
  });

  Finder area() => find.byKey(const Key('crop-area'));

  /// Le point de l'image placé au centre du cadre est le centre de la zone gardée.
  void expectShows(WidgetTester tester, Rect expected) {
    final Rect image = tester.getRect(find.byKey(_child));
    final Offset center = tester.getCenter(area()) - image.topLeft;
    expect(center.dx / image.width, closeTo(expected.center.dx, 1e-6));
    expect(center.dy / image.height, closeTo(expected.center.dy, 1e-6));
  }

  testWidgets('starts on the given area, without calling back', (tester) async {
    await pump(tester);

    expectShows(tester, crop);
    final Rect image = tester.getRect(find.byKey(_child));
    // Cadre au plus grand : la hauteur disponible, l'image le couvre juste.
    expect(image.height, closeTo(tester.getSize(area()).height, 1e-6));
    expect(image.width / image.height, closeTo(2, 1e-6));
    expect(changes, isEmpty);
  });

  testWidgets('dragging moves the picture with the finger and stops at its edge', (tester) async {
    await pump(tester);
    final double before = tester.getRect(find.byKey(_child)).left;

    await tester.drag(area(), const Offset(60, 0));
    await tester.pump();

    expect(tester.getRect(find.byKey(_child)).left, greaterThan(before));
    expect(crop.left, lessThan(0.375));
    expect(crop.width, closeTo(0.25, 1e-9));
    expectShows(tester, crop);

    await tester.drag(area(), const Offset(3000, 0));
    await tester.pump();

    expect(crop.left, 0);
    // Image couvrant toujours le cadre : rien à déplacer en hauteur.
    expect(crop.top, closeTo(0, 1e-9));
    expect(crop.height, closeTo(1, 1e-9));
    expectShows(tester, crop);
  });

  testWidgets('the slider zooms around the centre of the frame', (tester) async {
    await pump(tester);
    final Offset center = crop.center;

    final Rect slider = tester.getRect(find.byType(Slider));
    await tester.tapAt(slider.centerRight - const Offset(2, 0));
    await tester.pump();

    expect(crop.width, closeTo(0.25 / 5, 1e-9));
    expect(crop.height, closeTo(1 / 5, 1e-9));
    expect(crop.center.dx, closeTo(center.dx, 1e-9));
    expect(crop.center.dy, closeTo(center.dy, 1e-9));
    expectShows(tester, crop);
  });

  testWidgets('the minus and plus buttons zoom by steps, between 1 and 5', (tester) async {
    await pump(tester);
    final Rect whole = crop;

    await tester.tap(find.byTooltip('Dézoomer'));
    await tester.pump();
    expect(changes, isEmpty, reason: 'the picture always covers the frame');

    await tester.tap(find.byTooltip('Zoomer'));
    await tester.pump();
    expect(crop.width, closeTo(whole.width / 1.25, 1e-9));
    expect(crop.center.dx, closeTo(whole.center.dx, 1e-9));
    expectShows(tester, crop);

    await tester.tap(find.byTooltip('Dézoomer'));
    await tester.pump();
    expect(crop.width, closeTo(whole.width, 1e-9));
  });

  testWidgets('pinching zooms, from 1 to 5', (tester) async {
    await pump(tester);
    final Offset middle = tester.getCenter(area());

    Future<void> pinch(double from, double to) async {
      final TestGesture a = await tester.startGesture(middle - Offset(from, 0), pointer: 1);
      final TestGesture b = await tester.startGesture(middle + Offset(from, 0), pointer: 2);
      for (int i = 1; i <= 8; i++) {
        final double half = from + (to - from) * i / 8;
        await a.moveTo(middle - Offset(half, 0));
        await b.moveTo(middle + Offset(half, 0));
        await tester.pump();
      }
      await a.up();
      await b.up();
      await tester.pump();
    }

    await pinch(30, 90);
    expect(crop.width, lessThan(0.2));
    expect(crop.width, greaterThanOrEqualTo(0.05 - 1e-9));

    await pinch(5, 180);
    await pinch(5, 180);
    expect(crop.width, closeTo(0.05, 1e-9));

    await pinch(180, 5);
    await pinch(180, 5);
    expect(crop.width, closeTo(0.25, 1e-9));
    expect(crop.height, closeTo(1, 1e-9));
  });

  testWidgets('the kept area stays when the room changes', (tester) async {
    crop = const Rect.fromLTWH(0.6, 0.2, 0.1, 0.4);
    await pump(tester);
    expectShows(tester, crop);
    final double width = tester.getSize(find.byKey(_child)).width;

    await pump(tester, size: const Size(700, 300));

    expect(tester.getSize(find.byKey(_child)).width, lessThan(width));
    expectShows(tester, crop);
    expect(crop, const Rect.fromLTWH(0.6, 0.2, 0.1, 0.4));
    expect(changes, isEmpty);
  });

  testWidgets('the zoom slider is named, says a percentage and is at least 48 dp high', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pump(tester);

    expect(tester.getSize(find.byType(Slider)).height, greaterThanOrEqualTo(48));
    expect(tester.getSemantics(find.byType(Slider)), isSemantics(label: 'Zoom', value: '100 %', isSlider: true));
    semantics.dispose();
  });

  testWidgets('fits a 360 × 640 dp screen with text at 200 %', (tester) async {
    await pump(tester, size: const Size(360, 640), textScale: 2);

    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(Slider)).bottom, lessThanOrEqualTo(640));
  });
}
