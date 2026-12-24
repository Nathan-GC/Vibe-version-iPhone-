import 'package:drift/drift.dart' show TableUpdate, Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> insertPlaylist({VibePreset style = VibePreset.neon}) =>
      db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Test', vibeStyle: Value(style)));

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> pumpScreen(WidgetTester tester, {Size size = const Size(800, 3000), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    // La tuile choisie bougerait sans fin : animations coupées, comme réglage du téléphone.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: VibeCustomizerScreen(playlistId: 'p')),
    ));
    await settle(tester);
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<Playlist> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.playlists).getSingle()))!;

  Finder chip(String label) => find.widgetWithText(ChoiceChip, label);
  Finder rainSwitch() => find.widgetWithText(SwitchListTile, 'Pluie sur la vitre');
  bool isSelected(WidgetTester tester, String label) => tester.widget<ChoiceChip>(chip(label)).selected;

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('no window effect setting when another Vibe is active', (tester) async {
    await insertPlaylist(style: VibePreset.newOled);
    await pumpScreen(tester);
    expect(find.text('Animation des néons'), findsNothing);
    expect(chip('Intense'), findsNothing);
    expect(rainSwitch(), findsNothing);
    await teardownTree(tester);
  });

  testWidgets('the four animations show in enum order with the current one selected, without image', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester);

    expect(find.text('Animation des néons'), findsOneWidget);
    const List<String> labels = ['Discret', 'Néon', 'Intense', 'Night City'];
    final List<String> shown = tester
        .widgetList<ChoiceChip>(find.byType(ChoiceChip))
        .map((c) => (c.label as Text).data!)
        .where(labels.contains)
        .toList();
    expect(shown, labels);
    expect([for (final String label in labels) isSelected(tester, label)], [false, true, false, false]);
    for (final String label in labels) {
      expect(tester.getSize(chip(label)).height, greaterThanOrEqualTo(48));
    }
    expect(tester.widget<SwitchListTile>(rainSwitch()).value, isTrue);
    await teardownTree(tester);
  });

  testWidgets('tapping "Intense" stores it at once', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester);

    await tapAndSettle(tester, chip('Intense'));

    expect((await stored(tester)).windowAnimation, WindowAnimation.intense);
    expect(isSelected(tester, 'Intense'), isTrue);
    expect(isSelected(tester, 'Néon'), isFalse);
    await teardownTree(tester);
  });

  testWidgets('tapping the current animation writes nothing and keeps it selected', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester);
    int writes = 0;
    final subscription = db.tableUpdates().listen((Set<TableUpdate> _) => writes++);

    await tapAndSettle(tester, chip('Néon'));

    expect(writes, 0);
    expect(isSelected(tester, 'Néon'), isTrue);
    await tester.runAsync(subscription.cancel);
    await teardownTree(tester);
  });

  testWidgets('the rain switch stores its value', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester);

    await tapAndSettle(tester, rainSwitch());
    expect((await stored(tester)).windowRain, isFalse);
    expect(tester.widget<SwitchListTile>(rainSwitch()).value, isFalse);

    await tapAndSettle(tester, rainSwitch());
    expect((await stored(tester)).windowRain, isTrue);
    await teardownTree(tester);
  });

  testWidgets('the settings are found again after a round trip through another Vibe', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester);
    await tapAndSettle(tester, chip('Night City'));
    await tapAndSettle(tester, rainSwitch());

    await tapAndSettle(tester, find.byKey(const ValueKey('vibe-tile-newOled')));
    expect(rainSwitch(), findsNothing);
    await tapAndSettle(tester, find.byKey(const ValueKey('vibe-tile-neon')));

    expect(isSelected(tester, 'Night City'), isTrue);
    expect(tester.widget<SwitchListTile>(rainSwitch()).value, isFalse);
    await teardownTree(tester);
  });

  testWidgets('no overflow at 360 dp with 200 % text', (tester) async {
    await insertPlaylist();
    await pumpScreen(tester, size: const Size(360, 6000), textScale: 2);

    expect(rainSwitch(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await teardownTree(tester);
  });

  testWidgets('the check mark of the chosen tile stands out from its disc', (tester) async {
    await insertPlaylist(style: VibePreset.newOled);
    await pumpScreen(tester);

    final ColorScheme scheme = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
    final Finder check = find.byIcon(Icons.check);
    expect(check, findsOneWidget);
    expect(tester.widget<Icon>(check).color, scheme.onPrimary);
    expect((scheme.onPrimary.computeLuminance() - scheme.primary.computeLuminance()).abs(), greaterThan(0.4));
    await teardownTree(tester);
  });
}
