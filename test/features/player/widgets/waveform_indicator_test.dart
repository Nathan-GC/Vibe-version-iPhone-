import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/features/player/widgets/waveform_indicator.dart';

void main() {
  Future<void> pump(WidgetTester tester, {bool animationsOff = false}) => tester.pumpWidget(MediaQuery(
        data: MediaQueryData(disableAnimations: animationsOff),
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: WaveformIndicator(color: Colors.white)),
        ),
      ));

  List<double> bars(WidgetTester tester) => [
        for (final Element bar
            in find.descendant(of: find.byType(WaveformIndicator), matching: find.byType(ColoredBox)).evaluate())
          bar.size!.height,
      ];

  testWidgets('the four bars ripple one after the other', (tester) async {
    await pump(tester);
    await tester.pump(const Duration(milliseconds: 130));
    final List<double> before = bars(tester);
    expect(before.toSet(), hasLength(4));

    await tester.pump(const Duration(milliseconds: 100));
    expect(bars(tester), isNot(before));
    for (final double height in [...before, ...bars(tester)]) {
      expect(height, inInclusiveRange(4, 16));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with the animations of the phone off, they hold still, in the shape of an equalizer', (tester) async {
    await pump(tester, animationsOff: true);
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(bars(tester).toSet().length, greaterThan(1));
  });
}
