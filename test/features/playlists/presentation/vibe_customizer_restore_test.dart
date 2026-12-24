import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/custom_color_history.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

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
  }

  Future<void> chooseCustom(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('vibe-tile-custom')));
    await settle(tester);
  }

  Future<Playlist> apply(WidgetTester tester) async {
    final Finder button = find.text('Appliquer la Vibe personnalisée');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle(tester);
    return (await tester.runAsync(() => db.select(db.playlists).getSingle()))!;
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('with another preset active, the editor still holds the custom Vibe', (tester) async {
    final Directory temp = Directory.systemTemp.createTempSync('t21a_vibe');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows garde un instant le fichier que l'aperçu lit.
      }
    });
    // Un PNG d'un pixel : l'aperçu lit vraiment le fichier.
    final File image = File('${temp.path}/image.png')
      ..writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='));
    await tester.runAsync(() => db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: 'p',
          title: 'Test',
          vibeStyle: const Value(VibePreset.newOled),
          bgColors: const Value(['FF112233', 'FF445566']),
          customAccentColor: const Value('FFABCDEF'),
          customEffect: const Value(VibeCustomEffect.radiation),
          customBackgroundImagePath: Value(image.path),
          customBackgroundVideoPath: const Value('/x/video.mp4'),
        )));
    await pumpScreen(tester);
    await chooseCustom(tester);

    final Playlist saved = await apply(tester);

    expect(saved.vibeStyle, VibePreset.custom);
    expect(saved.bgColors, ['FF112233', 'FF445566']);
    expect(saved.customAccentColor, 'FFABCDEF');
    expect(saved.customEffect, VibeCustomEffect.radiation);
    expect(saved.customBackgroundImagePath, image.path);
    expect(saved.customBackgroundVideoPath, '/x/video.mp4');

    await teardownTree(tester);
  });

  testWidgets('a playlist that never had a custom Vibe starts as before', (tester) async {
    await tester.runAsync(() => db
        .into(db.playlists)
        .insert(PlaylistsCompanion.insert(id: 'p', title: 'Test', vibeStyle: const Value(VibePreset.neon))));
    await pumpScreen(tester);
    await chooseCustom(tester);

    final Playlist saved = await apply(tester);

    expect(saved.bgColors, hasLength(2));
    expect(saved.bgColors.first, _hex(kVibeSwatches[0]));
    expect(saved.bgColors.last, _hex(kVibeSwatches[4]));
    expect(saved.customAccentColor, _hex(VibePreset.neon.accentColor));
    expect(saved.customEffect, VibeCustomEffect.fluid);

    await teardownTree(tester);
  });

  testWidgets('one cover switch, shared by every Vibe, the custom one included', (tester) async {
    await tester.runAsync(() => db
        .into(db.playlists)
        .insert(PlaylistsCompanion.insert(id: 'p', title: 'Test', vibeStyle: const Value(VibePreset.newOled))));
    await pumpScreen(tester);
    final Finder cover = find.widgetWithText(SwitchListTile, 'Afficher la pochette');
    expect(cover, findsOneWidget);
    final bool before = tester.widget<SwitchListTile>(cover).value;

    await tester.tap(cover);
    await settle(tester);
    await chooseCustom(tester);

    expect(cover, findsOneWidget);
    expect(tester.widget<SwitchListTile>(cover).value, !before);

    await teardownTree(tester);
  });
}

String _hex(Color color) => color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();
