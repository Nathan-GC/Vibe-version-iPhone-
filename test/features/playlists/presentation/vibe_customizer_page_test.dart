import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/player/widgets/fluid_background.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/app_fonts.dart';

const String _apply = 'Appliquer la Vibe personnalisée';

Finder _tile(VibePreset preset) => find.byKey(ValueKey('vibe-tile-${preset.name}'));

void main() {
  late AppDatabase db;

  setUpAll(loadAppFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> insert(
    WidgetTester tester, {
    VibePreset style = VibePreset.newOled,
    List<String> colors = const [],
    String video = '',
  }) =>
      tester.runAsync(() => db.into(db.playlists).insert(PlaylistsCompanion.insert(
            id: 'p',
            title: 'Test',
            vibeStyle: Value(style),
            bgColors: Value(colors),
            customBackgroundVideoPath: Value(video),
          )));

  /// La tuile choisie bouge sans fin : jamais de `pumpAndSettle`.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> pumpScreen(
    WidgetTester tester, {
    Size size = const Size(412, 2400),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? buildLightTheme(seedColor: const Color(0xFF1DB954))
            : buildDarkTheme(seedColor: const Color(0xFF1DB954)),
        home: const VibeCustomizerScreen(playlistId: 'p'),
      ),
    ));
    await settle(tester);
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<Playlist> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.playlists).getSingle()))!;

  Future<void> choose(WidgetTester tester, VibePreset preset) async {
    await tester.ensureVisible(_tile(preset));
    await tester.pump();
    await tester.tap(_tile(preset));
    await settle(tester);
  }

  bool selected(WidgetTester tester, VibePreset preset) =>
      tester.getSemantics(_tile(preset)).flagsCollection.isSelected.toBoolOrNull() ?? false;

  FluidBackground backgroundIn(WidgetTester tester, Finder of) =>
      tester.widget<FluidBackground>(find.descendant(of: of, matching: find.byType(FluidBackground), matchRoot: true));

  testWidgets('a tile per Vibe, "Personnalisé" last, the playlist one selected', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await insert(tester, style: VibePreset.organic);
    await pumpScreen(tester);

    const List<VibePreset> order = [
      VibePreset.neon,
      VibePreset.retro,
      VibePreset.organic,
      VibePreset.oled,
      VibePreset.newOled,
      VibePreset.custom,
    ];
    final List<Offset> places = [for (final VibePreset p in order) tester.getTopLeft(_tile(p))];
    for (int i = 1; i < places.length; i++) {
      expect(places[i].dy > places[i - 1].dy || places[i].dx > places[i - 1].dx, isTrue, reason: '${order[i]}');
    }
    for (final VibePreset p in order) {
      expect(find.descendant(of: _tile(p), matching: find.text(p.label)), findsOneWidget);
      expect(selected(tester, p), p == VibePreset.organic, reason: p.label);
      expect(tester.getSize(_tile(p)).shortestSide, greaterThanOrEqualTo(48));
    }
    expect(
      tester.getSemantics(_tile(VibePreset.retro)),
      isSemantics(label: 'Retro', isButton: true, isInMutuallyExclusiveGroup: true, hasTapAction: true),
    );

    semantics.dispose();
    await teardownTree(tester);
  });

  testWidgets('two columns on a phone, three from 600 dp', (tester) async {
    await insert(tester);
    double row(VibePreset p) => tester.getTopLeft(_tile(p)).dy;

    await pumpScreen(tester, size: const Size(360, 2400), textScale: 2);
    expect(row(VibePreset.retro), row(VibePreset.neon));
    expect(row(VibePreset.organic), greaterThan(row(VibePreset.neon)));

    await pumpScreen(tester, size: const Size(800, 2400));
    expect(row(VibePreset.organic), row(VibePreset.neon));
    await teardownTree(tester);
  });

  testWidgets('no name is cut on a small phone, even with text x2.0', (tester) async {
    await insert(tester);
    await pumpScreen(tester, size: const Size(360, 2400), textScale: 2);

    for (final VibePreset p in VibePreset.values) {
      final Finder name = find.descendant(of: _tile(p), matching: find.text(p.label));
      final RenderParagraph text = tester.renderObject(name);
      expect(text.didExceedMaxLines, isFalse, reason: p.label);
      expect(tester.getRect(name).right, lessThan(tester.getRect(_tile(p)).right), reason: p.label);
    }
    await teardownTree(tester);
  });

  testWidgets('tapping a tile writes its Vibe', (tester) async {
    await insert(tester);
    await pumpScreen(tester);

    await choose(tester, VibePreset.retro);

    expect((await stored(tester)).vibeStyle, VibePreset.retro);
    await teardownTree(tester);
  });

  testWidgets('without a saved custom Vibe, nothing is written before "Appliquer"', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await insert(tester);
    await pumpScreen(tester);
    expect(find.text(_apply), findsNothing);
    expect(find.byType(TextField), findsNothing);

    await choose(tester, VibePreset.custom);

    expect(find.text(_apply), findsOneWidget);
    expect(selected(tester, VibePreset.custom), isTrue);
    expect(selected(tester, VibePreset.newOled), isFalse);
    Playlist playlist = await stored(tester);
    expect(playlist.vibeStyle, VibePreset.newOled);
    expect(playlist.bgColors, isEmpty);

    await choose(tester, VibePreset.newOled);
    expect(find.text(_apply), findsNothing);
    expect(selected(tester, VibePreset.newOled), isTrue);
    playlist = await stored(tester);
    expect(playlist.bgColors, isEmpty);

    semantics.dispose();
    await teardownTree(tester);
  });

  testWidgets('a saved custom Vibe comes back at once', (tester) async {
    await insert(tester, colors: ['FF112233', 'FF445566']);
    await pumpScreen(tester);

    await choose(tester, VibePreset.custom);

    expect((await stored(tester)).vibeStyle, VibePreset.custom);
    expect(find.text(_apply), findsOneWidget);
    expect(
      backgroundIn(tester, find.byKey(const Key('vibe-preview'))).vibe.gradientColors,
      const [Color(0xFF112233), Color(0xFF445566)],
    );
    await teardownTree(tester);
  });

  testWidgets('a custom Vibe with a single colour opens', (tester) async {
    await insert(tester, style: VibePreset.custom, colors: ['FF112233']);
    await pumpScreen(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Ordre du dégradé'), findsNothing);
    await teardownTree(tester);
  });

  testWidgets('only the chosen tile moves', (tester) async {
    await insert(tester, style: VibePreset.retro);
    await pumpScreen(tester);

    Map<VibePreset, double> clocks() => {
          for (final VibePreset p in VibePreset.values)
            p: backgroundIn(tester, _tile(p)).tempoController.elapsedSeconds,
        };
    final Map<VibePreset, double> before = clocks();
    await tester.pump(const Duration(seconds: 1));
    final Map<VibePreset, double> after = clocks();

    for (final VibePreset p in VibePreset.values) {
      if (p == VibePreset.retro) {
        expect(after[p], greaterThan(before[p]!));
      } else {
        expect(after[p], 12, reason: p.label);
      }
    }
    // L'horloge du tempo et la dérive de cette seule tuile.
    expect(tester.binding.transientCallbackCount, 2);

    await choose(tester, VibePreset.newOled);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await teardownTree(tester);
  });

  testWidgets('with the editor open, its preview moves and its tile does not', (tester) async {
    await insert(tester, style: VibePreset.custom, colors: ['FF112233', 'FF445566']);
    await pumpScreen(tester);
    double clock(Finder of) => backgroundIn(tester, of).tempoController.elapsedSeconds;
    final Finder preview = find.byKey(const Key('vibe-preview'));
    final double before = clock(preview);

    await tester.pump(const Duration(seconds: 1));

    expect(clock(preview), greaterThan(before));
    expect(clock(_tile(VibePreset.custom)), 12);
    expect(tester.binding.transientCallbackCount, 2);
    await teardownTree(tester);
  });

  testWidgets('with system animations off, nothing moves', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await insert(tester, style: VibePreset.retro);
    await pumpScreen(tester);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await choose(tester, VibePreset.custom);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await teardownTree(tester);
  });

  testWidgets('a custom Vibe with a video shows a camera on its tile', (tester) async {
    await insert(tester, colors: ['FF112233'], video: '/v/fond.mp4');
    await pumpScreen(tester);

    expect(
        find.descendant(of: _tile(VibePreset.custom), matching: find.byIcon(Icons.videocam_outlined)), findsOneWidget);
    await teardownTree(tester);
  });

  testWidgets('choosing "Personnalisé" scrolls just enough to show its settings', (tester) async {
    await insert(tester);
    await pumpScreen(tester, size: const Size(360, 640));

    await choose(tester, VibePreset.custom);

    final Finder cover = find.widgetWithText(SwitchListTile, 'Afficher la pochette');
    expect(tester.getRect(cover).bottom, lessThanOrEqualTo(640));
    // La tuile touchée reste à l'écran : pas de saut jusqu'en bas.
    expect(tester.getRect(_tile(VibePreset.custom)).bottom, greaterThan(56));
    await teardownTree(tester);
  });

  for (final Size size in const [Size(360, 640), Size(412, 915)]) {
    for (final double textScale in const [1, 2]) {
      for (final Brightness brightness in Brightness.values) {
        testWidgets('no overflow at $size, text $textScale, $brightness', (tester) async {
          for (final VibePreset style in [VibePreset.neon, VibePreset.custom]) {
            await db.delete(db.playlists).go();
            await insert(tester, style: style, colors: ['FF112233', 'FF445566']);
            await pumpScreen(tester, size: size, textScale: textScale, brightness: brightness);
            // Tout est construit, visible ou non : un débordement se verrait.
            expect(find.widgetWithText(SwitchListTile, 'Afficher la pochette'), findsOneWidget);
            final ScrollPosition position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
            while (position.pixels < position.maxScrollExtent) {
              position.jumpTo((position.pixels + 300).clamp(0, position.maxScrollExtent));
              await tester.pump();
            }
            expect(tester.takeException(), isNull);
          }
          await teardownTree(tester);
        });
      }
    }
  }
}
