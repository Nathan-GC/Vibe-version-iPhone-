import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/core/theme/vibe_engine/playlist_vibe_resolver.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/player/presentation/master_player_screen.dart';
import 'package:playlist_app/features/player/presentation/queue_screen.dart';
import 'package:playlist_app/features/player/widgets/progress_slider.dart';

import '../../../support/app_fonts.dart';

class _PlayingPlayerController extends PlayerController {
  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.paused, currentPlaylistId: 'p1');

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();
}

Playlist _playlist({required String accentHex}) => Playlist(
      id: 'p1',
      title: 'Ma playlist',
      description: '',
      version: 1,
      tags: const [],
      vibeStyle: VibePreset.custom,
      bgColors: const ['FF101020', 'FF202040'],
      customBackgroundImagePath: '',
      windowBackgroundImagePath: '',
      customAccentColor: accentHex,
      coverImagePath: '',
      createdAt: DateTime(2026),
      customEffect: VibeCustomEffect.animatedGradient,
      customBackgroundVideoPath: '',
      showCoverImage: false,
      manualOrder: false,
      windowAnimation: WindowAnimation.neon,
      windowRain: true,
    );

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the player and its queue wear the playlist Vibe while the rest of the app keeps the identity', (
    tester,
  ) async {
    final Playlist playlist = _playlist(accentHex: 'FFFF0000');
    const Color identityAccent = Color(0xFF1DB954);
    final ThemeData identity = applyAccent(buildLightTheme(seedColor: identityAccent), identityAccent);

    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(_PlayingPlayerController.new),
        playlistByIdProvider.overrideWith((ref, id) => Stream.value(playlist)),
        allPlaylistsProvider.overrideWith((ref) => Stream.value([playlist])),
        queueTracksProvider.overrideWith((ref) => const <Track>[]),
      ],
      child: MaterialApp(theme: identity, home: const MasterPlayerScreen()),
    ));
    await tester.pump();

    final Color vibeAccent = playlist.resolvedVibe.accentColor;
    final ColorScheme expected = ColorScheme.fromSeed(seedColor: vibeAccent);

    // Page Lecteur : ses widgets Material reçoivent l'accent de la Vibe...
    final ThemeData playerTheme = Theme.of(tester.element(find.byType(ProgressSlider)));
    expect(playerTheme.colorScheme.primary, expected.primary);
    // ... qui n'est pas celui de l'identité de l'app.
    expect(playerTheme.colorScheme.primary, isNot(identity.colorScheme.primary));
    // Le thème au-dessus du Lecteur (le reste de l'app) reste l'identité.
    expect(Theme.of(tester.element(find.byType(MasterPlayerScreen))).colorScheme.primary, identity.colorScheme.primary);

    // Page file d'attente (swipe) : même Vibe.
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    await tester.pump(const Duration(seconds: 1));
    expect(Theme.of(tester.element(find.byType(QueueScreen))).colorScheme.primary, expected.primary);
    // Ses textes ont la couleur des boutons du Lecteur, pas une nuance dérivée.
    expect(tester.widget<QueueScreen>(find.byType(QueueScreen)).color, vibeAccent);
  });

  group('over the Vibe', () {
    /// Écran du Pixel 8 Pro, avec la barre d'état et la barre d'onglets.
    Future<void> pump(WidgetTester tester, Playlist playlist) async {
      const Size screen = Size(448, 997);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          playerControllerProvider.overrideWith(_PlayingPlayerController.new),
          playlistByIdProvider.overrideWith((ref, id) => Stream.value(playlist)),
          allPlaylistsProvider.overrideWith((ref) => Stream.value([playlist])),
          queueTracksProvider.overrideWith((ref) => const <Track>[]),
        ],
        child: MaterialApp(
          theme: buildLightTheme(seedColor: const Color(0xFF1DB954)),
          builder: (context, child) => MediaQuery(
            data: const MediaQueryData(size: screen, padding: EdgeInsets.only(top: 52, bottom: 104)),
            child: child!,
          ),
          home: const MasterPlayerScreen(),
        ),
      ));
      // La playlist arrive, puis ses couleurs remplacent celles de l'app en 800 ms.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Playlist green({bool cover = true, String accent = 'FFFFD700'}) =>
        _playlist(accentHex: accent).copyWith(bgColors: const ['FF1DB954', 'FF2F80ED'], showCoverImage: cover);

    final Finder title = find.text('Aucune lecture');

    for (final bool cover in [true, false]) {
      testWidgets('the title sits where the veil is complete (cover ${cover ? 'shown' : 'hidden'})', (tester) async {
        await pump(tester, green(cover: cover));

        final LinearGradient veil = tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .map((box) => box.decoration)
            .whereType<BoxDecoration>()
            .map((decoration) => decoration.gradient)
            .whereType<LinearGradient>()
            .singleWhere((gradient) => gradient.stops != null);
        expect(veil.colors.last.a, greaterThan(0));
        expect(tester.getRect(title).top, greaterThanOrEqualTo(997 * veil.stops!.last));
        // Le haut de la Vibe reste intact.
        expect(veil.colors.first.a, 0);
        expect(veil.stops!.first, greaterThanOrEqualTo(0.1));
      });
    }

    testWidgets('the title gets a halo of the veil colour, except on a Vibe that needs no veil', (tester) async {
      await pump(tester, green());
      expect(tester.widget<Text>(title).style!.shadows!.single.color.withValues(alpha: 1), Colors.black);

      await pump(tester, _playlist(accentHex: 'FFFFFFFF').copyWith(bgColors: const ['FF000000', 'FF101010']));
      expect(tester.widget<Text>(title).style!.shadows ?? const [], isEmpty);
    });

    testWidgets('the clock follows the veil of the queue, which can turn a light Vibe dark', (tester) async {
      SystemUiOverlayStyle top() => tester.binding.renderViews.single.debugLayer!
          .findAllAnnotations<SystemUiOverlayStyle>(const Offset(224, 20))
          .annotations
          .first;
      await pump(tester, _playlist(accentHex: 'FFFFFFFF').copyWith(bgColors: const ['FFFF8A00', 'FFFFA030']));
      expect(top().statusBarIconBrightness, Brightness.dark);

      await tester.drag(find.byType(PageView), const Offset(-600, 0));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(top().statusBarIconBrightness, Brightness.light);
    });

    testWidgets('the settings button lies on a light disc when it is dark', (tester) async {
      // Pas celui que le bouton pose lui-même, qui est transparent.
      final Finder disc = find.ancestor(
        of: find.byTooltip('Paramètres'),
        matching: find.byWidgetPredicate((w) => w is Material && w.color?.a == 0.25),
      );
      Color discColor() => tester.widget<Material>(disc).color!.withValues(alpha: 1);

      await pump(tester, green());
      expect(discColor(), Colors.black);
      await pump(tester, _playlist(accentHex: 'FF3A0050').copyWith(bgColors: const ['FFFFE14D', 'FFFFD6E8']));
      expect(discColor(), Colors.white);
    });
  });

  testWidgets('an artist playlist wears its Vibe at once, before its own stream answers', (tester) async {
    final Playlist playlist = _playlist(accentHex: 'FFFF0000').copyWith(artistKey: const Value('queen'));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(_PlayingPlayerController.new),
        playlistByIdProvider.overrideWith((ref, id) => const Stream<Playlist?>.empty()),
        allPlaylistsProvider.overrideWith((ref) => Stream.value([playlist])),
        queueTracksProvider.overrideWith((ref) => const <Track>[]),
      ],
      child: const MaterialApp(home: MasterPlayerScreen()),
    ));
    await tester.pump();

    expect(
      Theme.of(tester.element(find.byType(ProgressSlider))).colorScheme.primary,
      ColorScheme.fromSeed(seedColor: playlist.resolvedVibe.accentColor).primary,
    );
  });
}
