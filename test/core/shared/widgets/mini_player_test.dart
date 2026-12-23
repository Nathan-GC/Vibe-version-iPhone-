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

PlayerSnapshot _paused({String title = 'Titre', PlaybackStatus status = PlaybackStatus.paused}) =>
    PlayerSnapshot(status: status, currentTrack: fakeTrack(title: title));

void main() {
  setUpAll(loadAppFonts);

  late _Player player;

  Future<void> pump(
    WidgetTester tester, {
    PlayerSnapshot? snapshot,
    Size size = const Size(412, 900),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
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
      overrides: [playerControllerProvider.overrideWith(() => player)],
      child: MaterialApp.router(routerConfig: router, theme: ThemeData(brightness: brightness)),
    ));
    if (snapshot != null) {
      player.show(snapshot);
      await tester.pump();
    }
  }

  testWidgets('with nothing loaded there is no row, only the system area', (tester) async {
    await pump(tester);

    expect(find.byType(TrackRow), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(tester.getSize(find.byType(MiniPlayer)).height, 48);
  });

  testWidgets('shows the cover, the title and the artist, on a surface down to the screen edge', (tester) async {
    await pump(tester, snapshot: _paused());

    final Finder mini = find.byType(MiniPlayer);
    expect(find.descendant(of: mini, matching: find.byType(TrackCover)), findsOneWidget);
    expect(find.descendant(of: mini, matching: find.text('Titre')), findsOneWidget);
    expect(find.descendant(of: mini, matching: find.text('Artiste')), findsOneWidget);
    final Finder surface = find.descendant(of: mini, matching: find.byType(Material)).first;
    final ColorScheme scheme = Theme.of(tester.element(mini)).colorScheme;
    expect(tester.widget<Material>(surface).color, scheme.surfaceContainerHigh);
    expect(tester.getRect(surface).bottom, 900);
    expect(tester.getRect(find.byType(TrackRow)).bottom, 900 - 48);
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
    player.show(snapshot.copyWith(repeatMode: PlayerRepeatMode.shuffle, currentPlaylistId: 'p'));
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
