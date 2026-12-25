import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/media/crop_geometry.dart';

void main() {
  const Size phone = Size(1080, 2400);
  const Size square = Size.square(1200);

  void expectRect(Rect actual, Rect expected) {
    expect(actual.left, closeTo(expected.left, 1e-9));
    expect(actual.top, closeTo(expected.top, 1e-9));
    expect(actual.width, closeTo(expected.width, 1e-9));
    expect(actual.height, closeTo(expected.height, 1e-9));
  }

  group('centeredCrop', () {
    test('landscape media: full height, centred', () {
      expectRect(centeredCrop(const Size(4000, 3000), 1), const Rect.fromLTWH(0.125, 0, 0.75, 1));
    });

    test('portrait media: full width, centred', () {
      expectRect(centeredCrop(const Size(3000, 4000), 1), const Rect.fromLTWH(0, 0.125, 1, 0.75));
    });

    test('square media for a phone screen', () {
      expectRect(centeredCrop(const Size(1000, 1000), 0.45), const Rect.fromLTWH(0.275, 0, 0.45, 1));
    });

    test('panorama keeps a narrow slice of the width', () {
      expectRect(centeredCrop(const Size(10000, 1000), 1), const Rect.fromLTWH(0.45, 0, 0.1, 1));
    });

    test('same ratio keeps everything', () {
      expectRect(centeredCrop(const Size(540, 1200), 0.45), const Rect.fromLTWH(0, 0, 1, 1));
    });
  });

  group('exportSize', () {
    Size size(Size media, Size target, [Rect? crop]) =>
        exportSize(media: media, crop: crop ?? centeredCrop(media, target.aspectRatio), target: target);

    test('a large photo gives exactly the target', () {
      expect(size(const Size(4000, 3000), phone), phone);
      expect(size(const Size(3000, 4000), square), square);
      expect(size(const Size(10000, 3000), phone), phone);
    });

    test('a photo smaller than the target is never enlarged and keeps the target ratio', () {
      expect(size(const Size(800, 600), square), const Size.square(600));
      expect(size(const Size(600, 800), phone), const Size(360, 800));
    });

    test('a zoomed crop only gives the pixels it keeps', () {
      expect(size(const Size(4000, 3000), square, const Rect.fromLTWH(0.4, 0.4, 0.15, 0.2)), const Size.square(600));
    });

    test('odd sides are rounded down to even ones', () {
      expect(size(const Size(901, 901), square), const Size.square(900));
      expect(size(const Size(5000, 5000), const Size(1179, 2556)), const Size(1178, 2556));
    });

    test('never below 2 pixels', () {
      expect(size(const Size(1, 1), square), const Size.square(2));
    });
  });

  group('screenTarget', () {
    Future<Size> target(WidgetTester tester, {required Size display, required Size window}) async {
      tester.view.display.size = display;
      tester.view.physicalSize = window;
      addTearDown(tester.view.display.reset);
      addTearDown(tester.view.reset);
      late Size target;
      await tester.pumpWidget(Builder(builder: (context) {
        target = screenTarget(context);
        return const SizedBox();
      }));
      return target;
    }

    testWidgets('is the whole screen in portrait, whatever the window', (tester) async {
      expect(await target(tester, display: const Size(2400, 1080), window: const Size(900, 700)), phone);
    });

    testWidgets('is the window while Android has not announced its screen', (tester) async {
      expect(await target(tester, display: const Size(-1, -1), window: phone), phone);
    });
  });
}
