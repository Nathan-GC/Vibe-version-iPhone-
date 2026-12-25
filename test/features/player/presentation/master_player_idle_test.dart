import 'dart:async';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/app.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/player_immersive_mode_provider.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';
import 'package:playlist_app/core/purge/purge_providers.dart';
import 'package:playlist_app/core/storage/cover_art/remote_cover_auto_trigger.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/metadata_extractor/embedded_cover_backfill.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/library/data/library_rescan_providers.dart';
import 'package:playlist_app/features/library/data/library_rescan_service.dart';
import 'package:playlist_app/features/player/presentation/master_player_screen.dart';
import 'package:playlist_app/features/player/widgets/fluid_background.dart';
import 'package:playlist_app/features/player/widgets/vibe_video_background.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/settings/presentation/legal_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/fake_video_player.dart';

Track _track(String id) => Track(
      id: id,
      title: 'Titre $id',
      album: '',
      releaseYear: 0,
      artists: const ['A'],
      durationSeconds: 180,
      bpm: 120,
      trimStartMs: 0,
      trimEndMs: 0,
      filePath: '/m/$id.mp3',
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

Playlist _playlist(
  String id,
  VibePreset preset, {
  List<String> bgColors = const [],
  VibeCustomEffect effect = VibeCustomEffect.fluid,
  String video = '',
  bool showCover = true,
}) =>
    Playlist(
      id: id,
      title: id,
      description: '',
      version: 1,
      tags: const [],
      vibeStyle: preset,
      bgColors: bgColors,
      customBackgroundImagePath: '',
      windowBackgroundImagePath: '',
      customAccentColor: '',
      coverImagePath: '',
      createdAt: DateTime(2026),
      customEffect: effect,
      customBackgroundVideoPath: video,
      showCoverImage: showCover,
      manualOrder: false,
      windowAnimation: WindowAnimation.neon,
      windowRain: true,
    );

final Map<String, Playlist> _playlists = {
  for (final Playlist p in [
    _playlist('oled', VibePreset.newOled),
    _playlist('oled-bare', VibePreset.newOled, showCover: false),
    _playlist('none', VibePreset.custom, bgColors: ['00000000'], effect: VibeCustomEffect.animatedGradient),
    _playlist('video', VibePreset.custom, bgColors: ['00000000'], video: '/v/fond.mp4'),
    _playlist('retro', VibePreset.retro),
    _playlist('organic', VibePreset.organic),
    _playlist('space', VibePreset.oled),
    _playlist('window', VibePreset.neon),
    _playlist('fluid', VibePreset.custom, bgColors: ['FF101020', 'FF101020']),
    _playlist('gradient', VibePreset.custom, bgColors: ['FF101020'], effect: VibeCustomEffect.animatedGradient),
    _playlist('radiation', VibePreset.custom, bgColors: ['FF101020', 'FF202040'], effect: VibeCustomEffect.radiation),
  ])
    p.id: p,
};

class _FakePlayer extends PlayerController {
  _FakePlayer(this.initial);

  final PlayerSnapshot initial;
  final StreamController<Duration> positions = StreamController<Duration>.broadcast();

  @override
  PlayerSnapshot build() => initial;

  void set(PlayerSnapshot snapshot) => state = snapshot;

  @override
  Stream<Duration> get positionStream => positions.stream;

  @override
  Stream<Duration?> get durationStream => const Stream.empty();
}

PlayerSnapshot _snapshot(String playlist, {PlaybackStatus status = PlaybackStatus.paused, String track = 't1'}) =>
    PlayerSnapshot(status: status, currentTrack: _track(track), currentPlaylistId: playlist);

/// Le fond s'anime sans fin sous certaines Vibes : jamais de `pumpAndSettle`.
Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 4; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Aucune image programmée : c'est la seule façon de ne plus rien redessiner.
void _expectIdle(WidgetTester tester, {String? reason}) {
  expect(tester.binding.hasScheduledFrame, isFalse, reason: reason);
  expect(SchedulerBinding.instance.transientCallbackCount, 0, reason: reason);
}

/// Services de lancement de l'app, sans effet en test.
class _Quiet implements LocalNotificationService, RemoteCoverAutoTrigger, EmbeddedCoverBackfill, LibraryRescanService {
  @override
  Future<int> runPass() async => 0;

  @override
  Future<void> runOnce() async {}

  @override
  Future<void> runIfPending() async {}

  // `initialize` a un paramètre de plus sur l'iPhone : passé par ici, le test vaut pour les deux.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #initialize ? Future<void>.value() : super.noSuchMethod(invocation);
}

void main() {
  late _FakePlayer player;
  late ValueNotifier<bool> onScreen;
  late List<String> haptics;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    onScreen = ValueNotifier<bool>(true);
    haptics = [];
  });

  Future<ProviderContainer> pumpPlayer(WidgetTester tester, PlayerSnapshot initial) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add('${call.arguments}');
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    player = _FakePlayer(initial);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playerControllerProvider.overrideWith(() => player),
        playlistByIdProvider.overrideWith((ref, id) => Stream.value(_playlists[id])),
        allPlaylistsProvider.overrideWith((ref) => Stream.value(_playlists.values.toList())),
        queueTracksProvider.overrideWith((ref) => const <Track>[]),
        isTrackLikedProvider.overrideWith((ref, id) => Stream.value(false)),
      ],
      child: MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: onScreen,
          builder: (context, visible, child) => TickerMode(enabled: visible, child: child!),
          child: const MasterPlayerScreen(),
        ),
      ),
    ));
    await _settle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(MasterPlayerScreen)));
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  FluidBackground background(WidgetTester tester) => tester.widget<FluidBackground>(find.byType(FluidBackground));

  group('what does not move is not redrawn', () {
    for (final String id in ['oled', 'oled-bare', 'none']) {
      testWidgets('paused on "$id", no frame is scheduled', (tester) async {
        await pumpPlayer(tester, _snapshot(id));

        _expectIdle(tester);
        await unmount(tester);
      });
    }

    testWidgets('playing on OLED, a new position draws one frame and nothing keeps running', (tester) async {
      await pumpPlayer(tester, _snapshot('oled', status: PlaybackStatus.playing));
      _expectIdle(tester);

      player.positions.add(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump();

      expect(find.text('0:03'), findsOneWidget);
      _expectIdle(tester);
      await unmount(tester);
    });

    testWidgets('the cover floats in Focus mode only', (tester) async {
      final ProviderContainer container = await pumpPlayer(tester, _snapshot('oled'));

      container.read(playerImmersiveModeProvider.notifier).set(true);
      await _settle(tester);
      expect(tester.binding.hasScheduledFrame, isTrue);

      container.read(playerImmersiveModeProvider.notifier).set(false);
      await _settle(tester);
      _expectIdle(tester);
      await unmount(tester);
    });
  });

  // « Continuité des Vibes » : la pause de la musique n'arrête aucun fond animé.
  group('a moving Vibe keeps moving while the music is paused', () {
    for (final String id in ['retro', 'organic', 'space', 'window', 'fluid', 'gradient', 'radiation']) {
      testWidgets(id, (tester) async {
        await pumpPlayer(tester, _snapshot(id));
        final double before = background(tester).tempoController.elapsedSeconds;

        await tester.pump(const Duration(seconds: 1));

        expect(tester.binding.hasScheduledFrame, isTrue);
        expect(background(tester).tempoController.elapsedSeconds, greaterThan(before));
        await unmount(tester);
      });
    }

    testWidgets('it stops on OLED and resumes afterwards without jumping back', (tester) async {
      await pumpPlayer(tester, _snapshot('retro'));
      player.set(_snapshot('oled'));
      await _settle(tester);
      _expectIdle(tester);
      final double frozen = background(tester).tempoController.elapsedSeconds;

      player.set(_snapshot('retro'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 500));

      final double resumed = background(tester).tempoController.elapsedSeconds;
      expect(resumed, greaterThan(frozen));
      expect(resumed, lessThan(frozen + 1));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await unmount(tester);
    });
  });

  // Réglage du téléphone « Supprimer les animations ».
  group('with the animations of the phone off, no Vibe moves', () {
    for (final String id in ['retro', 'organic', 'space', 'window', 'fluid', 'gradient', 'radiation']) {
      testWidgets(id, (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
        final ProviderContainer container = await pumpPlayer(tester, _snapshot(id, status: PlaybackStatus.playing));
        _expectIdle(tester);

        // La pochette ne flotte pas non plus en Focus.
        container.read(playerImmersiveModeProvider.notifier).set(true);
        await _settle(tester);
        _expectIdle(tester);
        await unmount(tester);
      });
    }
  });

  // La coque et ses onglets compris : rien d'autre ne doit tourner autour du Lecteur.
  testWidgets('in the whole app, the paused OLED player schedules no frame', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
    });
    final _Quiet quiet = _Quiet();
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    player = _FakePlayer(_snapshot('oled'));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        localNotificationServiceProvider.overrideWithValue(quiet),
        remoteCoverAutoTriggerProvider.overrideWithValue(quiet),
        embeddedCoverBackfillProvider.overrideWithValue(quiet),
        libraryRescanServiceProvider.overrideWithValue(quiet),
        purgeCheckOnLaunchProvider.overrideWith((ref) async {}),
        playerControllerProvider.overrideWith(() => player),
        playlistByIdProvider.overrideWith((ref, id) => Stream.value(_playlists[id])),
        allPlaylistsProvider.overrideWith((ref) => Stream.value(_playlists.values.toList())),
        queueTracksProvider.overrideWith((ref) => const <Track>[]),
        isTrackLikedProvider.overrideWith((ref, id) => Stream.value(false)),
      ],
      child: const PlaylistApp(),
    ));
    await _settle(tester);

    expect(find.byType(MasterPlayerScreen), findsOneWidget);
    _expectIdle(tester);
    await unmount(tester);
  });

  group('video background', () {
    testWidgets('on a hidden tab the video pauses and no frame is scheduled', (tester) async {
      final FakeVideoPlayer video = FakeVideoPlayer.install();
      await pumpPlayer(tester, _snapshot('video'));
      expect(video.playing, isTrue);
      // Onglet affiché, musique en pause : rien à redessiner côté Flutter.
      _expectIdle(tester);

      onScreen.value = false;
      await _settle(tester);
      expect(video.playing, isFalse);
      _expectIdle(tester);

      onScreen.value = true;
      await _settle(tester);
      expect(video.playing, isTrue);
      await unmount(tester);
    });

    testWidgets('a video that cannot be read leaves room for the colours of the Vibe', (tester) async {
      FakeVideoPlayer.install().unreadable = true;
      await pumpPlayer(tester, _snapshot('video'));
      await _settle(tester);
      // Le fondu d'une Vibe à l'autre.
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(VibeVideoBackground), findsNothing);
      expect(find.byType(FluidBackground), findsOneWidget);
      await unmount(tester);
    });
  });

  group('track change vibration', () {
    Future<void> nextTrack(WidgetTester tester) async {
      haptics.clear();
      player.set(_snapshot('oled', track: 't2'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('vibrates when the player is on screen', (tester) async {
      await pumpPlayer(tester, _snapshot('oled'));

      await nextTrack(tester);

      expect(haptics, hasLength(1));
      await unmount(tester);
    });

    testWidgets('stays still when the player tab is hidden', (tester) async {
      await pumpPlayer(tester, _snapshot('oled'));
      onScreen.value = false;
      await _settle(tester);

      await nextTrack(tester);

      expect(haptics, isEmpty);
      await unmount(tester);
    });

    testWidgets('stays still when the app is in the background', (tester) async {
      await pumpPlayer(tester, _snapshot('oled'));
      for (final AppLifecycleState state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }

      await nextTrack(tester);

      expect(haptics, isEmpty);
      for (final AppLifecycleState state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await unmount(tester);
    });
  });

  testWidgets('play and pause reuse the Vibe theme already computed', (tester) async {
    await pumpPlayer(tester, _snapshot('oled'));
    // La donnée posée par l'écran, et non `Theme.of` qui en fait une copie localisée.
    ThemeData theme() =>
        tester.widget<Theme>(find.ancestor(of: find.byType(PageView), matching: find.byType(Theme)).first).data;
    final ThemeData before = theme();

    player.set(_snapshot('oled', status: PlaybackStatus.playing));
    await tester.pump();

    expect(identical(theme(), before), isTrue);
    await unmount(tester);
  });

  testWidgets('changing playlist leaves the image cache alone', (tester) async {
    await pumpPlayer(tester, _snapshot('oled'));
    final ImageCache cache = PaintingBinding.instance.imageCache;
    final image = await tester.runAsync(() => createTestImage(width: 1, height: 1));
    cache.putIfAbsent('vignette', () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image!))));
    await tester.pump();

    player.set(_snapshot('retro'));
    await tester.pump();

    expect(cache.containsKey('vignette'), isTrue);
    cache.clear();
    await unmount(tester);
  });
}
