import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/shared/widgets/mini_player.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/vibe_engine/playlist_vibe_resolver.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/app_fonts.dart';
import 'track_fixture.dart';

/// Lecteur sans moteur audio : retient les gestes demandés.
class _Player extends PlayerController {
  int toggles = 0;
  int skips = 0;
  final StreamController<Duration> positions = StreamController<Duration>.broadcast();

  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  void show(PlayerSnapshot snapshot) => state = snapshot;

  @override
  Future<void> togglePlayPause() async => toggles++;

  @override
  Future<void> next() async => skips++;

  @override
  Stream<Duration> get positionStream => positions.stream;
}

PlayerSnapshot _paused({
  String title = 'Titre',
  PlaybackStatus status = PlaybackStatus.paused,
  String? playlist,
}) =>
    PlayerSnapshot(status: status, currentTrack: fakeTrack(title: title), currentPlaylistId: playlist);

/// Contraste WCAG de [text], à l'opacité [alpha], sur [background].
double _contrast(Color text, Color background, {double alpha = 1}) {
  final double a = Color.alphaBlend(text.withValues(alpha: alpha), background).computeLuminance() + 0.05;
  final double b = background.computeLuminance() + 0.05;
  return a > b ? a / b : b / a;
}

void main() {
  setUpAll(loadAppFonts);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late _Player player;
  late StreamController<List<Playlist>> playlists;

  Future<void> pump(
    WidgetTester tester, {
    PlayerSnapshot? snapshot,
    Size size = const Size(412, 900),
    double textScale = 1,
    Brightness brightness = Brightness.light,
    List<Playlist> stored = const [],
  }) async {
    playlists = StreamController<List<Playlist>>()..add(stored);
    // Sans abonné, `close()` ne se termine jamais : ne pas l'attendre.
    addTearDown(() => unawaited(playlists.close()));
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    player = _Player();
    final GoRouter router = GoRouter(initialLocation: '/page', routes: [
      GoRoute(
        path: '/page',
        builder: (_, __) => const Scaffold(body: SizedBox.expand(), bottomNavigationBar: MiniPlayer()),
      ),
      GoRoute(path: '/player', builder: (_, __) => const Scaffold(body: Text('LECTEUR'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(() => player),
        allPlaylistsProvider.overrideWith((ref) => playlists.stream),
      ],
      child: MaterialApp.router(routerConfig: router, theme: ThemeData(brightness: brightness)),
    ));
    if (snapshot != null) {
      player.show(snapshot);
      await tester.pump();
      await tester.pump();
    }
  }

  List<Color> background(WidgetTester tester) {
    final Ink band = tester.widget(find.descendant(of: find.byType(MiniPlayer), matching: find.byType(Ink)));
    return ((band.decoration! as BoxDecoration).gradient! as LinearGradient).colors;
  }

  Color titleColor(WidgetTester tester, [String title = 'Titre']) =>
      tester.widget<Text>(find.text(title)).style!.color!;

  testWidgets('with nothing loaded there is no row, only the system area', (tester) async {
    await pump(tester);

    expect(find.byType(TrackRow), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(tester.getSize(find.byType(MiniPlayer)).height, 48);
  });

  testWidgets('shows the cover, the title and the artist, above the system area', (tester) async {
    await pump(tester, snapshot: _paused());

    final Finder mini = find.byType(MiniPlayer);
    expect(find.descendant(of: mini, matching: find.byType(TrackCover)), findsOneWidget);
    expect(find.descendant(of: mini, matching: find.text('Titre')), findsOneWidget);
    expect(find.descendant(of: mini, matching: find.text('Artiste')), findsOneWidget);
    expect(tester.getRect(find.byType(TrackRow)).bottom, 900 - 48);
    expect(tester.getRect(find.descendant(of: mini, matching: find.byType(Ink))).bottom, 900 - 48);
  });

  testWidgets('wears the colours of the vibe of the playing playlist, and follows them', (tester) async {
    await pump(tester, snapshot: _paused(playlist: 'soiree'), stored: [
      fakePlaylist('soiree', VibePreset.organic),
      fakePlaylist('nuit', VibePreset.newOled),
    ]);
    expect(background(tester), VibePreset.organic.gradientColors);
    expect(titleColor(tester), VibePreset.organic.accentColor);
    for (final IconData icon in [Icons.play_arrow, Icons.skip_next]) {
      expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon)).color, VibePreset.organic.accentColor);
    }

    // Une autre playlist démarre : ses couleurs dès la première image.
    player.show(_paused(playlist: 'nuit'));
    await tester.pump();
    expect(background(tester), [Colors.black, Colors.black]);
    expect(titleColor(tester), Colors.white);

    // Sa vibe change sur la page d'édition.
    playlists.add([fakePlaylist('nuit', VibePreset.retro)]);
    await tester.pump();
    await tester.pump();
    expect(titleColor(tester), VibePreset.retro.accentColor);
  });

  testWidgets('without a playlist, or while it is unknown, wears the colours of the theme', (tester) async {
    for (final PlayerSnapshot snapshot in [_paused(), _paused(playlist: 'inconnue')]) {
      await pump(tester, snapshot: snapshot);
      final ColorScheme scheme = Theme.of(tester.element(find.byType(MiniPlayer))).colorScheme;
      expect(background(tester).toSet(), {scheme.surfaceContainerHigh});
      expect(titleColor(tester), scheme.onSurface);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('turned off in the settings, it only keeps the system area', (tester) async {
    await pump(tester, snapshot: _paused());
    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(MiniPlayer)));

    await container.read(miniPlayerEnabledProvider.notifier).set(false);
    await tester.pump();
    expect(find.byType(TrackRow), findsNothing);
    expect(tester.getSize(find.byType(MiniPlayer)).height, 48);

    await container.read(miniPlayerEnabledProvider.notifier).set(true);
    await tester.pump();
    expect(find.byType(TrackRow), findsOneWidget);
  });

  group('colours', () {
    const Color light = Color(0xFFE5E8E0);
    const Color dark = Color(0xFF262B26);

    test('every built-in vibe keeps its accent, the one of the player buttons', () {
      for (final VibePreset preset in VibePreset.values) {
        final VibeVisual vibe = fakePlaylist('p', preset).resolvedVibe;
        expect(miniPlayerColors(vibe, light).foreground, preset.accentColor, reason: preset.name);
      }
    });

    test('colours that are already readable are left alone', () {
      final VibeVisual vibe =
          fakePlaylist('p', VibePreset.custom, bgColors: ['FF102040', 'FF401020'], accent: 'FFFFE14D').resolvedVibe;
      final colors = miniPlayerColors(vibe, light);
      expect(colors.background, const [Color(0xFF102040), Color(0xFF401020)]);
      expect(colors.foreground, const Color(0xFFFFE14D));
    });

    test('whatever the user picks, title and subtitle can be read', () {
      const List<String> picks = [
        'FF000000', 'FFFFFFFF', 'FF808080', 'FFFF007F', 'FF00F3FF', 'FF2F80ED', //
        'FFFFE14D', 'FF3A0050', 'FFC62828', 'FF1DB954', 'FFFFD6E8', '00000000',
      ];
      for (final String accent in picks) {
        for (final String first in picks) {
          for (final String second in picks) {
            final VibeVisual vibe =
                fakePlaylist('p', VibePreset.custom, bgColors: [first, second], accent: accent).resolvedVibe;
            for (final Color surface in [light, dark]) {
              final colors = miniPlayerColors(vibe, surface);
              for (final Color color in colors.background) {
                final String reason = 'accent $accent, fond $first → $second, sur $surface';
                expect(_contrast(colors.foreground, color), greaterThanOrEqualTo(4.5), reason: reason);
                expect(_contrast(colors.foreground, color, alpha: 0.75), greaterThanOrEqualTo(4.5), reason: reason);
              }
            }
          }
        }
      }
    });

    test('unreadable colours keep their hue rather than turning black or white', () {
      double saturation(Color color) => HSVColor.fromColor(color).saturation;
      final pink = miniPlayerColors(
          fakePlaylist('p', VibePreset.custom, bgColors: ['FF2F80ED', 'FF9B51E0'], accent: 'FFFF007F').resolvedVibe,
          dark);
      expect(pink.background.every((c) => saturation(c) > 0.5 && HSVColor.fromColor(c).value > 0.2), isTrue);
      expect(saturation(pink.foreground), greaterThan(0.3));

      final pale = miniPlayerColors(
          fakePlaylist('p', VibePreset.custom, bgColors: ['FFFFD6E8', 'FFBFE3FF'], accent: 'FF7A1FA2').resolvedVibe,
          light);
      expect(pale.background, everyElement(predicate<Color>((c) => saturation(c) > 0.1)));

      final black = miniPlayerColors(
          fakePlaylist('p', VibePreset.custom, bgColors: ['FF101010', 'FF000000'], accent: 'FF3A0050').resolvedVibe,
          light);
      expect(black.background, const [Color(0xFF101010), Color(0xFF000000)],
          reason: 'c\'est l\'accent qui s\'éclaircit');
    });
  });

  testWidgets('pause turns into play, and both buttons act without opening the player', (tester) async {
    await pump(tester, snapshot: _paused(status: PlaybackStatus.playing));

    await tester.tap(find.byTooltip('Pause'));
    await tester.tap(find.byTooltip('Titre suivant'));
    await tester.pumpAndSettle();
    expect((player.toggles, player.skips), (1, 1));
    expect(find.text('LECTEUR'), findsNothing);
    for (final String tooltip in ['Pause', 'Titre suivant']) {
      final Size target =
          tester.getSize(find.widgetWithIcon(IconButton, tooltip == 'Pause' ? Icons.pause : Icons.skip_next));
      expect(target.width >= 48 && target.height >= 48, isTrue, reason: tooltip);
    }

    player.show(_paused());
    await tester.pump();
    expect(find.byTooltip('Pause'), findsNothing);
    await tester.tap(find.byTooltip('Lecture'));
    expect(player.toggles, 2);
  });

  testWidgets('a tap on the row opens the player, and a screen reader is told so', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pump(tester, snapshot: _paused());

    final Finder row = find.bySemanticsLabel('Titre en cours : Titre, Artiste. Ouvrir le lecteur');
    expect(row, findsOneWidget);
    expect(tester.getSemantics(row).getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.text('Titre'));
    await tester.pumpAndSettle();
    expect(find.text('LECTEUR'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a moving position or an unrelated change does not rebuild it', (tester) async {
    final PlayerSnapshot snapshot = _paused();
    await pump(tester, snapshot: snapshot);
    final TrackRow before = tester.widget(find.byType(TrackRow));

    player.positions.add(const Duration(seconds: 1));
    player.show(snapshot.copyWith(repeatMode: PlayerRepeatMode.shuffle));
    await tester.pump();

    expect(player.positions.hasListener, isFalse);
    expect(tester.widget<TrackRow>(find.byType(TrackRow)), same(before));
    player.show(snapshot.copyWith(currentTrack: fakeTrack(id: 't2', title: 'Suite')));
    await tester.pump();
    expect(find.text('Suite'), findsOneWidget);
  });

  testWidgets('no overflow at 200% on a 360 dp screen, in both themes', (tester) async {
    for (final Brightness brightness in Brightness.values) {
      await pump(
        tester,
        snapshot: _paused(title: 'Un titre vraiment très long qui ne tient sur aucune ligne'),
        size: const Size(360, 640),
        textScale: 2,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Titre suivant'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
