import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_analysis/ffmpeg_statistics.dart';
import 'package:playlist_app/core/audio_analysis/execute_ffmpeg.dart';
import 'package:playlist_app/core/storage/metadata_extractor/metadata_extractor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  const Duration limit = Duration(milliseconds: 50);
  late List<MethodCall> calls;
  late int returnCode;
  // Ce que FFmpeg met à rendre la main ; jamais terminé : FFmpeg bloqué.
  late Future<void> execution;

  setUp(() {
    calls = [];
    returnCode = 0;
    execution = Future<void>.value();
    resetFfmpegStatisticsForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'ffmpegSession' || 'mediaInformationSession':
          return {'sessionId': 7, 'createTime': 0, 'command': ''};
        case 'ffmpegSessionExecute' || 'mediaInformationSessionExecute':
          await execution;
          return null;
        case 'abstractSessionGetReturnCode':
          return returnCode;
        default:
          return null;
      }
    });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  List<String> methods() => [for (final MethodCall call in calls) call.method];

  test('passes the arguments as they are and tells whether FFmpeg succeeded', () async {
    expect(await executeFfmpeg(['-i', '/music/Say "yes".mp3', '-']), isTrue);
    returnCode = 1;
    expect(await executeFfmpeg(['-']), isFalse);

    expect(calls.firstWhere((call) => call.method == 'ffmpegSession').arguments, {
      'arguments': ['-i', '/music/Say "yes".mp3', '-'],
    });
    expect(methods(), isNot(contains('cancelSession')));
  });

  test('cuts the statistics before the first command', () async {
    await executeFfmpeg(['-']);

    expect(methods().indexOf('disableStatistics'), isNonNegative);
    expect(methods().indexOf('disableStatistics'), lessThan(methods().indexOf('ffmpegSessionExecute')));
  });

  test('stops an FFmpeg that never answers, and only that one', () async {
    execution = Completer<void>().future;

    await expectLater(executeFfmpeg(['-'], limit: limit), throwsA(isA<TimeoutException>()));
    // L'annulation part après l'exception.
    await pumpEventQueue();

    final MethodCall cancelled = calls.singleWhere((call) => call.method.startsWith('cancel'));
    expect(cancelled.method, 'cancelSession');
    expect(cancelled.arguments, {'sessionId': 7});
  });

  test('reading the tags does not wait for ever either', () async {
    execution = Completer<void>().future;

    await expectLater(MetadataExtractor(limit: limit).extract(File('a.mp3')), throwsA(isA<TimeoutException>()));
  });
}
