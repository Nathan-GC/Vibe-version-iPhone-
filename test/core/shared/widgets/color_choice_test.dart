import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/color_choice.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/playlists/data/custom_color_history.dart';

void main() {
  Future<void> pump(WidgetTester tester, Color color, {bool selected = false, VoidCallback? onTap}) =>
      tester.pumpWidget(MaterialApp(
        theme: applyAccent(buildLightTheme(), kAccentColorChoices.first),
        home: Scaffold(body: Center(child: ColorChoice(color: color, selected: selected, onTap: onTap ?? () {}))),
      ));

  BoxDecoration disc(WidgetTester tester) => tester
      .widget<DecoratedBox>(find.descendant(of: find.byType(ColorChoice), matching: find.byType(DecoratedBox)))
      .decoration as BoxDecoration;

  test('every colour offered by the app has its own French name, the others their code', () {
    for (final List<Color> palette in [kAccentColorChoices, kVibeSwatches]) {
      final List<String> names = palette.map(colorName).toList();
      expect(names, everyElement(isNot(startsWith('Couleur'))));
      expect(names.toSet(), hasLength(palette.length));
    }
    expect(colorName(const Color(0xFF12AB34)), 'Couleur #12AB34');
  });

  testWidgets('a 40 dp disc in a 48 dp target, named and with its state for a screen reader', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    int taps = 0;
    await pump(tester, const Color(0xFF9B51E0), selected: true, onTap: () => taps++);
    expect(tester.getSize(find.byType(ColorChoice)), const Size.square(48));
    expect(
      tester.getSize(find.descendant(of: find.byType(ColorChoice), matching: find.byType(DecoratedBox))),
      const Size.square(40),
    );
    final SemanticsData data = tester.getSemantics(find.bySemanticsLabel('Violet')).getSemanticsData();
    expect(data.flagsCollection.isSelected, Tristate.isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    // Le bord de la cible, hors du disque.
    await tester.tapAt(tester.getTopLeft(find.byType(ColorChoice)) + const Offset(24, 2));
    expect(taps, 1);
    semantics.dispose();
  });

  testWidgets('a colour close to the page gets an outline, the others none', (tester) async {
    await pump(tester, Colors.white);
    expect(disc(tester).border, isNotNull);
    await pump(tester, const Color(0xFF9B51E0));
    expect(disc(tester).border, isNull);
  });
}
