import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/player_state_storage.dart';
import 'package:playlist_app/core/audio_engine/playlist_audio_handler.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_audio_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeAudioPlayer audio;
  late ProviderContainer container;
  late PlayerController player;
  late List<Track> tracks;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 600));
  String pathOf(int index) => '/music/t$index.mp3';
  PlayerSnapshot shown() => container.read(playerControllerProvider);
  String? currentId() => shown().currentTrack?.id;
  List<String> queueIds([ProviderContainer? of]) =>
      [for (final Track t in (of ?? container).read(queueControllerProvider)) t.id];

  ProviderContainer launch(FakeAudioPlayer engine) {
    final ProviderContainer opened = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      audioPlayerProvider.overrideWithValue(engine),
    ]);
    addTearDown(opened.dispose);
    opened.read(playerControllerProvider);
    return opened;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async => null);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    for (int i = 0; i < 20; i++) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
          id: 't$i', title: 'Track $i', album: '', artists: const ['A'], durationSeconds: 180, filePath: pathOf(i)));
    }
    tracks = [
      for (int i = 0; i < 20; i++) (await (db.select(db.tracks)..where((t) => t.id.equals('t$i'))).getSingle())
    ];
    audio = FakeAudioPlayer();
    container = launch(audio);
    player = container.read(playerControllerProvider.notifier);
    await pumpEventQueue();
  });

  List<Track> first(int count) => tracks.sublist(0, count);

  group('unreadable files', () {
    test('"Précédent" steps over one, backwards', () async {
      audio.unreadable.add(pathOf(1));
      await player.playPlaylist('p', first(4), startIndex: 2);

      await player.previous();
      await settle();

      expect((currentId(), audio.loaded), ('t0', pathOf(0)));
      expect(audio.playing, isTrue);
    });

    test('at the end of the queue, the music starts over from the first title', () async {
      audio.unreadable.add(pathOf(3));
      await player.playPlaylist('p', first(4), startIndex: 2);

      audio.complete();
      await settle();

      expect((currentId(), audio.loaded), ('t0', pathOf(0)));
      expect(shown().status, PlaybackStatus.playing);
    });

    test('nothing readable: a real stop after a few tries, and Play tries again', () async {
      final PlaylistAudioHandler handler = PlaylistAudioHandler(container);
      audio.nothingReadable = true;
      await player.playPlaylist('p', tracks, startIndex: 5);

      expect(audio.requested, hasLength(PlayerController.maxUnreadable), reason: 'jamais toute la file');
      expect(audio.playing, isFalse);
      expect((shown().status, currentId()), (PlaybackStatus.idle, 't5'), reason: 'le titre demandé reste affiché');
      expect(handler.playbackState.value.playing, isFalse);
      expect(handler.playbackState.value.processingState, AudioProcessingState.idle);

      audio.nothingReadable = false;
      await player.togglePlayPause();
      await settle();
      expect((audio.loaded, audio.playing, shown().status), (pathOf(5), true, PlaybackStatus.playing));
    });

    test('a small queue is tried once, not in circles', () async {
      audio.nothingReadable = true;
      await player.playPlaylist('p', first(3));

      expect(audio.requested, [pathOf(0), pathOf(1), pathOf(2)]);
      expect(shown().status, PlaybackStatus.idle);
    });

    test('an error in the middle of a title moves on to the next one', () async {
      await player.playPlaylist('p', first(4), startIndex: 1);
      audio.position = const Duration(seconds: 40);

      audio.failWhilePlaying();
      await settle();

      expect((currentId(), audio.loaded), ('t2', pathOf(2)));
      expect(shown().status, PlaybackStatus.playing);
    });

    test('titles that all break as they start end in a real stop, not an endless loop', () async {
      await player.playPlaylist('p', first(4));
      for (int i = 0; i < PlayerController.maxUnreadable; i++) {
        audio.failWhilePlaying();
        await Future<void>.delayed(FakeAudioPlayer.loadDelay * 2);
      }

      expect((shown().status, audio.playing), (PlaybackStatus.idle, false));
      final int loads = audio.requested.length;
      await settle();
      expect(audio.requested, hasLength(loads));
    });
  });

  group('pause and end of a title', () {
    test('paused, a title dragged to its end shows the next one, still paused', () async {
      await player.playPlaylist('p', first(4), startIndex: 1);
      await player.pause();

      audio.complete();
      await settle();

      expect((currentId(), audio.playing, shown().status), ('t2', false, PlaybackStatus.paused));
    });

    test('a pause while the next title loads is kept', () async {
      await player.playPlaylist('p', first(4), startIndex: 1);

      unawaited(player.playTrackAt(2));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(shown().status, PlaybackStatus.playing);
      await player.togglePlayPause();
      expect(shown().status, PlaybackStatus.paused);
      await settle();

      expect((audio.loaded, audio.playing, shown().status), (pathOf(2), false, PlaybackStatus.paused));
    });

    test('Play answers at once, without waiting for the end of the title', () async {
      await player.playPlaylist('p', first(2));
      await player.pause();

      await player.play().timeout(const Duration(seconds: 1));

      expect(audio.playing, isTrue);
    });

    test('the end never falls before the final silence, whatever the rounding of the length', () async {
      // Fichier de 180,9 s dont le silence final commence à 179,4 s : 1,5 s à couper.
      final Track trimmed = tracks[0].copyWith(trimStartMs: 300, trimEndMs: 1500);
      await db.update(db.tracks).replace(trimmed);
      await player.playPlaylist('p', [trimmed]);

      expect(audio.source!.start, const Duration(milliseconds: 300));
      expect(audio.source!.end!.inMilliseconds, inInclusiveRange(179400, 180400));
      expect(trimmed.effectivePlaybackDuration, audio.source!.end! - audio.source!.start!);
    });

    test('without a final silence, the file is played to its end', () async {
      await player.playPlaylist('p', first(1));
      expect(audio.source!.end, isNull);
      expect(tracks[0].effectivePlaybackDuration, const Duration(seconds: 180));
    });
  });

  group('the queue changes while a title is about to load', () {
    test('"Suivant" then shuffle: the displayed title is the one played', () async {
      await player.playPlaylist('p', first(10), startIndex: 3);

      await player.next();
      await player.cycleRepeatMode();
      expect(currentId(), 't4');
      await settle();

      expect((currentId(), audio.loaded), ('t4', pathOf(4)));
      expect(queueIds().first, 't4');
    });

    test('shuffle during a load: "Suivant" then follows the new order', () async {
      await player.playPlaylist('p', first(10), startIndex: 3);

      unawaited(player.playTrackAt(6));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await player.cycleRepeatMode();
      await settle();
      expect((currentId(), queueIds().first), ('t6', 't6'));
      await player.next();
      await settle();

      expect(currentId(), queueIds()[1]);
    });

    test('a second playlist started while the first one loads replaces it', () async {
      unawaited(player.playPlaylist('p', first(4)));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await player.playPlaylist('q', tracks.sublist(10, 14), startIndex: 1);
      await settle();

      expect((currentId(), audio.loaded, shown().currentPlaylistId), ('t11', pathOf(11), 'q'));
    });

    test('a playlist shows its title at once, before it is loaded', () async {
      unawaited(player.playPlaylist('p', first(4), startIndex: 2));
      expect((currentId(), shown().currentPlaylistId, shown().status), ('t2', 'p', PlaybackStatus.playing));
      await settle();
      expect(audio.playing, isTrue);
    });
  });

  group('titles edited while they are in the queue', () {
    test('the current title follows, on screen and in the notification', () async {
      final PlaylistAudioHandler handler = PlaylistAudioHandler(container);
      await player.playPlaylist('p', first(3));

      await (db.update(db.tracks)..where((t) => t.id.equals('t0')))
          .write(const TracksCompanion(title: Value('Corrigé'), artists: Value(['B'])));
      await settle();

      expect((shown().currentTrack!.title, shown().currentTrack!.artists.single), ('Corrigé', 'B'));
      expect(handler.mediaItem.value!.title, 'Corrigé');
      expect(audio.requested, hasLength(1), reason: 'la lecture n\'est pas relancée');
    });

    test('a later one is read again when its turn comes: new name, new file', () async {
      await player.playPlaylist('p', first(3));
      await (db.update(db.tracks)..where((t) => t.id.equals('t1')))
          .write(const TracksCompanion(title: Value('Corrigé'), filePath: Value('/music/deplace.mp3')));

      await player.next();
      await settle();

      expect((shown().currentTrack!.title, audio.loaded), ('Corrigé', '/music/deplace.mp3'));
    });

    test('one that left the database keeps its place and still plays', () async {
      await player.playPlaylist('p', first(3));
      await (db.delete(db.tracks)..where((t) => t.id.equals('t1'))).go();

      await player.next();
      await settle();
      expect((currentId(), audio.loaded), ('t1', pathOf(1)));

      await player.next();
      await settle();
      expect(currentId(), 't2');
    });

    test('a change to another title redraws nothing', () async {
      await player.playPlaylist('p', first(3));
      await settle();
      int changes = 0;
      container.listen(playerControllerProvider, (_, __) => changes++);

      await (db.update(db.tracks)..where((t) => t.id.equals('t9'))).write(const TracksCompanion(title: Value('X')));
      await settle();

      expect(changes, 0);
    });
  });

  group('the last session', () {
    Future<(ProviderContainer, FakeAudioPlayer, PlayerController)> relaunch({FakeAudioPlayer? engine}) async {
      final FakeAudioPlayer next = engine ?? FakeAudioPlayer();
      final ProviderContainer reopened = launch(next);
      await settle();
      return (reopened, next, reopened.read(playerControllerProvider.notifier));
    }

    test('comes back paused, and its file is only opened on Play', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await pumpEventQueue();

      final (ProviderContainer app, FakeAudioPlayer engine, PlayerController controller) = await relaunch();
      final PlayerSnapshot restored = app.read(playerControllerProvider);
      expect(
          (restored.status, restored.currentTrack?.id, restored.currentPlaylistId), (PlaybackStatus.paused, 't3', 'p'));
      expect(engine.requested, isEmpty);

      await controller.togglePlayPause();
      await settle();
      expect((engine.loaded, engine.playing), (pathOf(3), true));
    });

    test('Play starts where the bar was moved to', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await pumpEventQueue();
      final (_, FakeAudioPlayer engine, PlayerController controller) = await relaunch();

      await controller.seek(const Duration(seconds: 90));
      await controller.play();
      await settle();

      expect(engine.position, const Duration(seconds: 90));
    });

    test('finds its title again after others were removed', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await player.removeTracks({'t0', 't1'});
      await pumpEventQueue();

      final (ProviderContainer app, _, _) = await relaunch();

      expect(app.read(playerControllerProvider).currentTrack?.id, 't3');
      expect(queueIds(app), ['t2', 't3', 't4']);
    });

    test('with a missing file, still shows the session, then plays the next title', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await pumpEventQueue();
      final FakeAudioPlayer broken = FakeAudioPlayer()..unreadable.add(pathOf(3));
      final (ProviderContainer app, FakeAudioPlayer engine, PlayerController controller) =
          await relaunch(engine: broken);
      expect(app.read(playerControllerProvider).currentPlaylistId, 'p');

      await controller.play();
      await settle();

      expect((engine.loaded, app.read(playerControllerProvider).currentPlaylistId), (pathOf(4), 'p'));
    });

    test('in shuffle mode, keeps the mode, the order, and the way back to the playlist order', () async {
      await player.playPlaylist('p', first(8), startIndex: 2);
      await player.cycleRepeatMode();
      final List<String> shuffled = queueIds();
      await pumpEventQueue();

      final (ProviderContainer app, _, PlayerController controller) = await relaunch();
      expect(app.read(playerControllerProvider).repeatMode, PlayerRepeatMode.shuffle);
      expect(queueIds(app), shuffled);

      await controller.cycleRepeatMode();
      expect(queueIds(app), [for (int i = 0; i < 8; i++) 't$i']);
    });

    test('a title touched during the launch wins over the session being restored', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await pumpEventQueue();
      final FakeAudioPlayer engine = FakeAudioPlayer();
      final ProviderContainer app = launch(engine);

      await app.read(playerControllerProvider.notifier).playPlaylist('q', tracks.sublist(10, 13));
      await settle();

      expect((app.read(playerControllerProvider).currentTrack?.id, engine.loaded), ('t10', pathOf(10)));
      expect(queueIds(app), ['t10', 't11', 't12']);
    });

    test('the headset button pressed during the launch starts it as soon as it is back', () async {
      await player.playPlaylist('p', first(5), startIndex: 3);
      await pumpEventQueue();
      final FakeAudioPlayer engine = FakeAudioPlayer();
      final ProviderContainer app = launch(engine);

      await app.read(playerControllerProvider.notifier).togglePlayPause();
      await settle();

      expect((engine.loaded, engine.playing), (pathOf(3), true));
    });
  });

  group('notification', () {
    test('its position is sent on a change, not several times per second', () async {
      final PlaylistAudioHandler handler = PlaylistAudioHandler(container);
      await player.playPlaylist('p', first(3));
      await settle();
      final List<PlaybackState> sent = [];
      handler.playbackState.skip(1).listen(sent.add);

      audio.position = const Duration(seconds: 12);
      await player.pause();
      await pumpEventQueue();
      expect(sent.last.updatePosition, const Duration(seconds: 12));

      await player.seek(const Duration(seconds: 70));
      await pumpEventQueue();
      expect(sent.last.updatePosition, const Duration(seconds: 70));
      expect(sent.length, lessThanOrEqualTo(3));
    });

    test('goes away when the last title of the queue is removed', () async {
      final PlaylistAudioHandler handler = PlaylistAudioHandler(container);
      await player.playPlaylist('p', first(1));
      expect(handler.playbackState.value.processingState, AudioProcessingState.ready);

      await player.removeTracks({'t0'});
      await pumpEventQueue();

      expect(handler.playbackState.value.processingState, AudioProcessingState.idle);
    });
  });

  test('a call during a removal while on hold still brings the music back', () async {
    await player.playPlaylist('p', first(4), startIndex: 1);
    player.onAudioInterruption(AudioInterruptionEvent(true, AudioInterruptionType.pause));
    await player.removeTracks({'t1'});
    expect((currentId(), audio.playing, shown().status), ('t2', false, PlaybackStatus.interrupted));

    player.onAudioInterruption(AudioInterruptionEvent(false, AudioInterruptionType.pause));
    await settle();

    expect((audio.loaded, audio.playing), (pathOf(2), true));
  });

  test('only the current title is written at each change, the queue when it changes', () async {
    final PlayerStateStorage storage = PlayerStateStorage();
    await player.playPlaylist('p', first(4));
    await pumpEventQueue();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(PlayerStateStorage.keyQueueIds, ['témoin']);

    await player.next();
    await settle();
    expect(prefs.getStringList(PlayerStateStorage.keyQueueIds), ['témoin']);
    expect((await storage.load())!.currentTrackId, 't1');

    await player.removeTracks({'t3'});
    await pumpEventQueue();
    expect(prefs.getStringList(PlayerStateStorage.keyQueueIds), ['t0', 't1', 't2']);
  });

  test('a listen is counted when a title starts, paused or not', () async {
    await player.playPlaylist('p', first(2));
    await pumpEventQueue();
    final Track played = (await TrackRepository(db).findById('t0'))!;
    expect(played.playCount, 1);
  });
}
