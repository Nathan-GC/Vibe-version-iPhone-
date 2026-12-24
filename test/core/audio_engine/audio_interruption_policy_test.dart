import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/audio_interruption_policy.dart';

void main() {
  late AudioInterruptionPolicy policy;

  setUp(() => policy = AudioInterruptionPolicy());

  InterruptionAction begin(AudioInterruptionType type, {bool isPlaying = true}) =>
      policy.onEvent(AudioInterruptionEvent(true, type), isPlaying: isPlaying);

  InterruptionAction end(AudioInterruptionType type) =>
      policy.onEvent(AudioInterruptionEvent(false, type), isPlaying: false);

  test('a notification (Android "can duck") lowers the volume, never pauses', () {
    expect(begin(AudioInterruptionType.duck), InterruptionAction.duck);
    expect(end(AudioInterruptionType.duck), InterruptionAction.unduck);
  });

  test('resumes after a transient interruption when the system allows it (Android gain, iOS shouldResume)', () {
    expect(begin(AudioInterruptionType.pause), InterruptionAction.pause);
    expect(end(AudioInterruptionType.pause), InterruptionAction.resume);

    expect(begin(AudioInterruptionType.unknown), InterruptionAction.pause, reason: 'iOS : début toujours sans type');
    expect(end(AudioInterruptionType.pause), InterruptionAction.resume);
  });

  test('never resumes a track that was paused manually before the interruption', () {
    expect(begin(AudioInterruptionType.pause, isPlaying: false), InterruptionAction.none);
    expect(end(AudioInterruptionType.pause), InterruptionAction.none);
  });

  test('does not resume when the system does not grant it (permanent loss, no iOS shouldResume)', () {
    begin(AudioInterruptionType.unknown);

    expect(end(AudioInterruptionType.unknown), InterruptionAction.none);
  });

  test('resumes at most once per interruption', () {
    begin(AudioInterruptionType.pause);
    end(AudioInterruptionType.pause);

    expect(end(AudioInterruptionType.pause), InterruptionAction.none);
  });

  test('a play/pause from the user cancels the pending resume', () {
    begin(AudioInterruptionType.pause);
    policy.cancelResume();

    expect(policy.onHold, isFalse);
    expect(end(AudioInterruptionType.pause), InterruptionAction.none);
  });

  test('Android: a call or the assistant puts playback on hold until it ends', () {
    begin(AudioInterruptionType.pause);
    expect(policy.onHold, isTrue);

    end(AudioInterruptionType.pause);
    expect(policy.onHold, isFalse);
  });

  test('nothing is on hold for a notification, a paused track or an iOS interruption', () {
    begin(AudioInterruptionType.duck);
    expect(policy.onHold, isFalse);
    begin(AudioInterruptionType.pause, isPlaying: false);
    expect(policy.onHold, isFalse);
    begin(AudioInterruptionType.unknown);
    expect(policy.onHold, isFalse);
  });

  test('another app taking the sound for good during the hold ends it: nothing else would', () {
    begin(AudioInterruptionType.pause);

    expect(begin(AudioInterruptionType.unknown, isPlaying: false), InterruptionAction.pause);
    expect(policy.onHold, isFalse);
    expect(end(AudioInterruptionType.pause), InterruptionAction.none);
  });

  test('iOS: a nested interruption keeps the promise to resume', () {
    begin(AudioInterruptionType.unknown);

    expect(begin(AudioInterruptionType.unknown, isPlaying: false), InterruptionAction.none);
    expect(end(AudioInterruptionType.pause), InterruptionAction.resume);
  });
}
