import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/shared/widgets/mini_player.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/settings/presentation/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late ProviderContainer container;

  Future<void> pump(WidgetTester tester, {Size size = const Size(412, 900), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: buildDarkTheme(), home: const SettingsScreen()),
    ));
    await tester.pump();
  }

  testWidgets('the delay of the "previous" button is chosen here, and explained', (tester) async {
    await pump(tester);

    ChoiceChip chip(String label) => tester.widget(find.widgetWithText(ChoiceChip, label));
    expect(chip('3 s').selected, isTrue, reason: 'le délai d\'origine');
    expect(find.text('Avant 3 s de lecture, il passe au titre d\'avant. Après, il relance le titre en cours.'),
        findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, '1 min'));
    await tester.pump();
    expect((chip('3 s').selected, chip('1 min').selected), (false, true));
    expect(container.read(previousRestartSecondsProvider), 60);
    expect(find.textContaining('Avant 1 min de lecture'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Illimité'));
    await tester.pump();
    expect(container.read(previousRestartSecondsProvider), 0);
    expect(find.text('Il passe toujours au titre d\'avant.'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getInt('player.previous_restart_seconds'), 0);
  });

  testWidgets('a chosen theme chip keeps its icon', (tester) async {
    await pump(tester);
    for (final String label in ['Système', 'Clair', 'Sombre']) {
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label)).showCheckmark, isFalse);
    }
  });

  testWidgets('the mini player can be turned off', (tester) async {
    await pump(tester);

    final Finder tile = find.widgetWithText(SwitchListTile, 'Mini-lecteur');
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
    await tester.tap(tile);
    await tester.pump();

    expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    expect(container.read(miniPlayerEnabledProvider), isFalse);
    expect((await SharedPreferences.getInstance()).getBool('player.mini_player'), isFalse);
  });

  testWidgets('no overflow at 200% on a 360 dp screen', (tester) async {
    await pump(tester, size: const Size(360, 640), textScale: 2);
    await tester.scrollUntilVisible(find.text('À propos'), 200, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });
}
