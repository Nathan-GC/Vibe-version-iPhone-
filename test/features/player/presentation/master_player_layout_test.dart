import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/player_immersive_mode_provider.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/navigation/open_player.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/player/presentation/master_player_screen.dart';
import 'package:playlist_app/features/player/widgets/album_art_reactive.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';

import '../../../support/app_fonts.dart';

final Track _track = Track(
  id: 't1',
  title: 'Un titre vraiment très long qui ne tient pas sur une seule ligne du lecteur',
  album: '',
  releaseYear: 2001,
  artists: const ['Un artiste au nom interminable', 'Un second artiste'],
  durationSeconds: 285,
  bpm: 120,
  trimStartMs: 0,
  trimEndMs: 0,
  filePath: '/m/t1.mp3',
  coverArtPath: '',
  tags: const [],
  createdAt: DateTime(2026),
  requiresUserReview: false,
  playCount: 0,
  lastModifiedEpochMs: 0,
  trackNumber: 0,
  discNumber: 0,
  trackCount: 0,
  enrichmentAttempts: 0,
  enrichmentStatus: EnrichmentStatus.pending,
  identityLocked: false,
  overwriteOnEnrich: false,
  releaseDate: '',
);

class _Player extends PlayerController {
  _Player(this.track, this.mode);

  final Track? track;
  final PlayerRepeatMode mode;

  @override
  PlayerSnapshot build() => PlayerSnapshot(status: PlaybackStatus.paused, currentTrack: track, repeatMode: mode);

  @override
  Stream<Duration> get positionStream => Stream.value(const Duration(seconds: 83));

  @override
  Stream<Duration?> get durationStream => Stream.value(const Duration(seconds: 285));
}

void main() {
  setUpAll(loadAppFonts);

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    Track? track,
    bool empty = false,
    PlayerRepeatMode mode = PlayerRepeatMode.playlistOrder,
    Size size = const Size(360, 640),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    // Barre d'état et barre d'onglets posée sur le Lecteur.
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 80);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(ProviderScope(
      key: UniqueKey(),
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => _Player(empty ? null : (track ?? _track), mode)),
        allPlaylistsProvider.overrideWith((ref) => Stream.value(const <Playlist>[])),
        queueTracksProvider.overrideWith((ref) => const <Track>[]),
        isTrackLikedProvider.overrideWith((ref, id) => Stream.value(false)),
      ],
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? buildLightTheme(seedColor: const Color(0xFF1DB954))
            : buildDarkTheme(seedColor: const Color(0xFF1DB954)),
        home: const MasterPlayerScreen(),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return ProviderScope.containerOf(tester.element(find.byType(MasterPlayerScreen)));
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Size coverSize(WidgetTester tester) =>
      Size.square(tester.widget<AlbumArtReactive>(find.byType(AlbumArtReactive)).size);

  ScrollPosition scroll(WidgetTester tester) => tester
      .state<ScrollableState>(find.ancestor(of: find.byType(AlbumArtReactive), matching: find.byType(Scrollable)).first)
      .position;

  test('the cover takes its size from the room left in the page', () {
    expect(playerCoverSize(width: 400, height: 790, textScale: 1), 312);
    expect(playerCoverSize(width: 312, height: 520, textScale: 1), 220);
    expect(playerCoverSize(width: 400, height: 790, textScale: 2), 190);
    expect(playerCoverSize(width: 200, height: 300, textScale: 1), 160);
    expect(playerCoverSize(width: 800, height: 1200, textScale: 1), 360);
  });

  testWidgets('on a 360 x 640 screen with a long title, everything fits without scrolling', (tester) async {
    await pump(tester);

    expect(scroll(tester).maxScrollExtent, 0);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  for (final Size size in const [Size(360, 640), Size(412, 915)]) {
    for (final double textScale in const [1, 2]) {
      for (final Brightness brightness in Brightness.values) {
        testWidgets('no overflow at $size, text $textScale, $brightness', (tester) async {
          await pump(tester, size: size, textScale: textScale, brightness: brightness);
          expect(tester.takeException(), isNull);
          await pump(tester, empty: true, size: size, textScale: textScale, brightness: brightness);
          expect(tester.takeException(), isNull);
          await unmount(tester);
        });
      }
    }
  }

  testWidgets('the cover keeps its size when Focus frees the bars', (tester) async {
    final ProviderContainer container = await pump(tester);
    final Size before = coverSize(tester);

    container.read(playerImmersiveModeProvider.notifier).set(true);
    tester.view.padding = FakeViewPadding.zero;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    expect(coverSize(tester), before);
    await unmount(tester);
  });

  testWidgets('the cover has the same size with and without a track', (tester) async {
    await pump(tester);
    final Size loaded = coverSize(tester);
    await pump(tester, empty: true);

    expect(coverSize(tester), loaded);
    await unmount(tester);
  });

  testWidgets('"Liste de lecture" slides to the queue, the three central buttons staying centred', (tester) async {
    final ProviderContainer container = await pump(tester);
    final Finder queue = find.byTooltip('Liste de lecture');
    expect(tester.getSize(find.widgetWithIcon(IconButton, Icons.queue_music)).shortestSide, greaterThanOrEqualTo(48));
    expect(tester.getCenter(find.bySemanticsLabel('Lecture')).dx, 180);

    await tester.tap(queue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(container.read(playerPageControllerProvider).page, 1);
    await unmount(tester);
  });

  testWidgets('a dot marks the active play modes, without moving their icon', (tester) async {
    const Key dot = Key('mode-dot');
    await pump(tester);
    expect(find.byKey(dot), findsNothing);
    final Offset neutral = tester.getCenter(find.byIcon(Icons.repeat));

    await pump(tester, mode: PlayerRepeatMode.shuffle);
    expect(find.byKey(dot), findsOneWidget);
    expect(tester.getCenter(find.byIcon(Icons.shuffle)), neutral);
    expect(tester.getSize(find.byKey(dot)), const Size.square(4));

    await pump(tester, mode: PlayerRepeatMode.repeatOne);
    expect(find.byKey(dot), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the slider reads "1:23 sur 4:45" and the two times are not read twice', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pump(tester);

    expect(find.semantics.byValue('1:23 sur 4:45'), findsOne);
    expect(find.text('1:23'), findsOneWidget);
    expect(find.bySemanticsLabel('1:23'), findsNothing);
    expect(find.bySemanticsLabel('4:45'), findsNothing);

    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('the long press of the cover is announced', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pump(tester);

    expect(
      tester.getSemantics(find.byType(AlbumArtReactive)),
      isSemantics(hasLongPressAction: true, onLongPressHint: 'passer en mode Focus'),
    );

    semantics.dispose();
    await unmount(tester);
  });

  testWidgets('an empty player says what to do, and keeps its buttons', (tester) async {
    await pump(tester, empty: true);

    expect(find.text('Aucune lecture'), findsOneWidget);
    expect(find.text('Choisis une playlist dans Découverte ou Espace.'), findsOneWidget);
    for (final IconData icon in [Icons.skip_previous, Icons.play_circle_filled, Icons.skip_next, Icons.queue_music]) {
      expect(find.byIcon(icon), findsOneWidget);
    }

    await pump(tester);
    expect(find.textContaining('Choisis une playlist'), findsNothing);
    await unmount(tester);
  });
}
