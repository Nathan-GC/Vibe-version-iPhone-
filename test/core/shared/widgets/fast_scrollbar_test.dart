import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/fast_scrollbar.dart';

void main() {
  late ScrollController controller;
  late int taps;

  Future<void> pump(WidgetTester tester, {Color? color}) async {
    controller = ScrollController();
    addTearDown(controller.dispose);
    taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FastScrollbar(
          controller: controller,
          color: color,
          child: ListView.builder(
            controller: controller,
            itemExtent: 64,
            itemCount: 2000,
            itemBuilder: (context, index) => Row(
              children: [
                const Spacer(),
                IconButton(key: ValueKey('b$index'), icon: const Icon(Icons.more_vert), onPressed: () => taps++),
                const SizedBox(width: FastScrollbar.gutter),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging the thumb scrolls a long list, anywhere in the 28 dp zone', (tester) async {
    await pump(tester);
    final double right = tester.getSize(find.byType(FastScrollbar)).width;
    for (final double fromRight in [4, FastScrollbar.gutter - 1]) {
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      // Petits pas, comme un vrai doigt : un saut de 20 dp d'un coup
      // dépasserait d'abord le seuil de la liste.
      await tester.timedDragFrom(Offset(right - fromRight, 24), const Offset(0, 200), const Duration(seconds: 1));
      await tester.pumpAndSettle();
      // Glisser du contenu vers le bas ne pourrait pas descendre : c'est bien la poignée.
      expect(controller.offset, greaterThan(20000), reason: 'à $fromRight dp du bord');
    }
  });

  testWidgets('a button placed before the gutter is still tappable beside the thumb', (tester) async {
    await pump(tester);
    final Rect button = tester.getRect(find.byKey(const ValueKey('b0')));
    final double right = tester.getSize(find.byType(FastScrollbar)).width;
    expect(right - button.right, FastScrollbar.gutter);
    await tester.tapAt(Offset(button.right - 1, button.center.dy), kind: PointerDeviceKind.touch);
    await tester.pumpAndSettle();
    expect(taps, 1);
    expect(controller.offset, 0);
  });

  testWidgets('thumb is always visible, 48 dp high at least, onSurface 50 % by default', (tester) async {
    await pump(tester);
    RawScrollbar bar = tester.widget(find.byType(RawScrollbar));
    final ColorScheme scheme = Theme.of(tester.element(find.byType(RawScrollbar))).colorScheme;
    expect(bar.thumbColor, scheme.onSurface.withValues(alpha: 0.5));
    expect((bar.thumbVisibility, bar.interactive, bar.thickness, bar.minThumbLength), (true, true, 8, 48));

    await pump(tester, color: const Color(0xFFFF0000));
    bar = tester.widget(find.byType(RawScrollbar));
    expect(bar.thumbColor, const Color(0xFFFF0000));
  });
}
