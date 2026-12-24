import 'package:audio_session/audio_session.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_audio_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String url = 'https://example.com/extrait.m4a';
  const String other = 'https://example.com/autre.m4a';
  late FakeAudioPlayer music;
  late FakeAudioPlayer extract;
  late ProviderContainer container;
  late PlayerController player;
  late PreviewPlayerController preview;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));
  PlaybackStatus status() => container.read(playerControllerProvider).status;
  String? current() => container.read(previewPlayerControllerProvider);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async => null);
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    for (int i = 0; i < 2; i++) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
          id: 't$i', title: 'T$i', album: '', artists: const ['A'], durationSeconds: 180, filePath: '/music/t$i.mp3'));
    }
    music = FakeAudioPlayer();
    extract = FakeAudioPlayer();
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      audioPlayerProvider.overrideWithValue(music),
      previewAudioPlayerProvider.overrideWithValue(extract),
    ]);
    addTearDown(container.dispose);
    player = container.read(playerControllerProvider.notifier);
    preview = container.read(previewPlayerControllerProvider.notifier);
    await player.playPlaylist('p', await db.select(db.tracks).get());
  });

  test('the music waits during the extract, then comes back', () async {
    expect(await preview.togglePreview(url), isTrue);
    await settle();
    expect((extract.loaded, extract.playing, music.playing), (url, true, false));
    // « En attente », pas en pause : la musique garde son service de premier plan.
    expect((current(), status()), (url, PlaybackStatus.interrupted));

    await preview.togglePreview(url);
    await settle();
    expect((current(), extract.playing, music.playing), (null, false, true));
  });

  test('a finished extract gives the music back too', () async {
    await preview.togglePreview(url);
    extract.complete();
    await settle();

    expect((current(), music.playing), (null, true));
  });

  test('music that was paused stays paused', () async {
    await player.pause();
    await preview.togglePreview(url);
    await preview.stop();
    await settle();

    expect((music.playing, status()), (false, PlaybackStatus.paused));
  });

  test('an extract that cannot be read says so and gives the music back', () async {
    extract.unreadable.add(url);

    expect(await preview.togglePreview(url), isFalse);
    await settle();

    expect((current(), music.playing), (null, true));
  });

  test('the tap shows at once, and a second one cancels a slow load', () async {
    final Future<bool> loading = preview.togglePreview(url);
    expect(current(), url);
    await preview.togglePreview(url);

    expect(await loading, isTrue, reason: 'annulé, pas en échec');
    await settle();
    expect((current(), extract.playing, music.playing), (null, false, true));
  });

  test('going from one extract to another keeps the music waiting', () async {
    await preview.togglePreview(url);
    final Future<bool> second = preview.togglePreview(other);
    expect(music.playing, isFalse);
    await second;
    await settle();

    expect((current(), extract.loaded, music.playing), (other, other, false));
    await preview.stop();
    await settle();
    expect(music.playing, isTrue);
  });

  test('a headset unplugged ends the extract without music on the speaker', () async {
    await preview.togglePreview(url);
    // Les deux lecteurs l'apprennent : just_audio met l'extrait en pause, Vibe la musique.
    await extract.pause();
    await player.pause();
    await settle();

    expect((current(), music.playing, status()), (null, false, PlaybackStatus.paused));
  });

  test('a call ends the extract, and the music only comes back after it', () async {
    await preview.togglePreview(url);
    player.onAudioInterruption(AudioInterruptionEvent(true, AudioInterruptionType.pause));
    await extract.pause();
    await settle();
    expect((current(), music.playing), (null, false));

    player.onAudioInterruption(AudioInterruptionEvent(false, AudioInterruptionType.pause));
    await settle();
    expect(music.playing, isTrue);
  });

  test('music started by hand ends the extract: never two sounds at once', () async {
    await preview.togglePreview(url);
    await player.play();
    await settle();
    expect((current(), extract.playing, music.playing), (null, false, true));

    await preview.togglePreview(url);
    await player.playTrackAt(1);
    await settle();
    expect((current(), extract.playing, music.loaded, music.volume), (null, false, '/music/t1.mp3', 1.0));
  });

  test('stopping when nothing plays does not wake music held by a call', () async {
    player.onAudioInterruption(AudioInterruptionEvent(true, AudioInterruptionType.pause));
    await preview.stop();
    await settle();

    expect(music.playing, isFalse);
  });

  test('a local extract starts after the silence at the head of the file', () async {
    await preview.togglePreview('/music/x.mp3', startAt: const Duration(milliseconds: 800));
    expect((extract.loaded, extract.position), ('/music/x.mp3', const Duration(milliseconds: 800)));
  });
}
