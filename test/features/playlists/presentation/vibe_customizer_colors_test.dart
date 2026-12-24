import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/color_choice.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/player/widgets/fluid_background.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Test'));
  });

  tearDown(() => db.close());

  Finder swatches([Color? color]) =>
      find.byWidgetPredicate((widget) => widget is ColorChoice && (color == null || widget.color == color));

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    // La tuile choisie bougerait sans fin : animations coupées, comme réglage du téléphone.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: VibeCustomizerScreen(playlistId: 'p')),
    ));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('vibe-tile-custom')));
    await settle(tester);
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<Playlist> savedPlaylist(WidgetTester tester) async {
    final Finder apply = find.text('Appliquer la Vibe personnalisée');
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await settle(tester);
    return (await tester.runAsync(() => db.select(db.playlists).getSingle()))!;
  }

  testWidgets('"Aucune couleur" clears the gradient and saves the transparent sentinel', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('Aucune couleur'));
    await tester.pump();
    expect(find.textContaining('Ordre du dégradé'), findsNothing);

    final Playlist saved = await savedPlaylist(tester);
    expect(saved.bgColors, ['00000000']);
    expect(saved.vibeStyle, VibePreset.custom);

    await teardownTree(tester);
  });

  testWidgets('picking a colour after "Aucune couleur" deselects it', (tester) async {
    await pumpScreen(tester);

    await tester.tap(find.text('Aucune couleur'));
    await tester.pump();
    await tester.tap(swatches(const Color(0xFFFF3D68)).first);
    await tester.pump();

    final Playlist saved = await savedPlaylist(tester);
    expect(saved.bgColors, ['FFFF3D68']);

    await teardownTree(tester);
  });

  testWidgets('dragging the second colour before the first reverses the saved order', (tester) async {
    await pumpScreen(tester);

    final Finder items = find.bySemanticsLabel(RegExp('Couleur . sur 2'));
    expect(items, findsNWidgets(2));
    final Offset first = tester.getCenter(items.at(0));
    final Offset second = tester.getCenter(items.at(1));

    final TestGesture gesture = await tester.startGesture(second);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (int step = 1; step <= 8; step++) {
      await gesture.moveTo(second + (first - second) * (step / 8) - const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final Playlist saved = await savedPlaylist(tester);
    expect(saved.bgColors, ['FF00F0FF', 'FFFF3D68']);

    await teardownTree(tester);
  });

  testWidgets('the fixed palette has 9 swatches in each of the two palettes', (tester) async {
    await pumpScreen(tester);
    expect(swatches(), findsNWidgets(18));
    await teardownTree(tester);
  });

  testWidgets('a valid hex code is remembered in both palettes and survives a reopening', (tester) async {
    await pumpScreen(tester);

    await tester.enterText(find.byType(TextField).first, '#123456');
    await tester.tap(find.text('Ajouter').first);
    await settle(tester);
    expect(swatches(const Color(0xFF123456)), findsNWidgets(2));

    await teardownTree(tester);
    await pumpScreen(tester);
    expect(swatches(const Color(0xFF123456)), findsNWidgets(2));

    await teardownTree(tester);
  });

  testWidgets('the preview gradient follows the reorder before saving', (tester) async {
    await pumpScreen(tester);

    List<Color> previewGradient() => tester
        .widget<FluidBackground>(find.descendant(
            of: find.byKey(const Key('vibe-preview')), matching: find.byType(FluidBackground), matchRoot: true))
        .vibe
        .gradientColors;

    final List<Color> before = previewGradient();
    final Finder items = find.bySemanticsLabel(RegExp('Couleur . sur 2'));
    final Offset first = tester.getCenter(items.at(0));
    final Offset second = tester.getCenter(items.at(1));
    final TestGesture gesture = await tester.startGesture(second);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (int step = 1; step <= 8; step++) {
      await gesture.moveTo(second + (first - second) * (step / 8) - const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final List<Color> after = previewGradient();
    expect(after, before.reversed.toList());
    expect(identical(after, before), isFalse);

    await teardownTree(tester);
  });
}
