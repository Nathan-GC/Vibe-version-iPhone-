import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/bootstrap.dart';
import 'package:playlist_app/core/audio_analysis/bass_analysis_service.dart';
import 'package:playlist_app/core/diagnostics/error_journal.dart';
import 'package:playlist_app/core/storage/silence_trimmer/silence_trimmer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late ErrorJournal previous;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('journal');
    previous = ErrorJournal.instance;
    ErrorJournal.instance = ErrorJournal(directory: () async => directory);
  });
  tearDown(() async {
    await ErrorJournal.instance.flush();
    ErrorJournal.instance = previous;
    await directory.delete(recursive: true);
  });

  Future<List<String>> places() async => [for (final ErrorEntry e in await ErrorJournal.instance.read()) e.place];

  test('a failing startup step is noted', () async {
    await runStartupStep('service audio', () async => throw StateError('refusé'));

    expect(await places(), ['Démarrage (service audio)']);
  });

  test('uncaught errors are noted and behave as before', () async {
    final FlutterExceptionHandler? flutterBefore = FlutterError.onError;
    final ErrorCallback? platformBefore = PlatformDispatcher.instance.onError;
    final List<Object> shown = [];
    try {
      FlutterError.onError = (details) => shown.add(details.exception);
      installErrorHooks();

      FlutterError.onError!(FlutterErrorDetails(exception: StateError('dessin')));
      expect(PlatformDispatcher.instance.onError!(StateError('fond'), StackTrace.empty), isFalse);

      expect(shown, hasLength(1), reason: 'l\'affichage par défaut reste');
    } finally {
      FlutterError.onError = flutterBefore;
      PlatformDispatcher.instance.onError = platformBefore;
    }
    expect(await places(), ['Application', 'Affichage']);
  });

  test('data that fails to load is noted once, not again by what depends on it', () async {
    final FutureProvider<int> source = FutureProvider((ref) => throw StateError('base'), retry: (_, __) => null);
    final FutureProvider<int> dependent =
        FutureProvider((ref) async => await ref.watch(source.future) + 1, retry: (_, __) => null);
    final ProviderContainer container = ProviderContainer(observers: const [ErrorJournalObserver()]);
    addTearDown(container.dispose);

    await expectLater(container.read(dependent.future), throwsA(anything));

    final List<ErrorEntry> entries = await ErrorJournal.instance.read();
    expect(entries.map((e) => (e.place, e.message)), [('Données', 'StateError: Bad state: base')]);
  });

  test('a failing bass analysis is noted without the file name', () async {
    final File audio = File('${directory.path}/Daft Punk.mp3')..writeAsStringSync('x');
    final BassAnalysisService service = BassAnalysisService(
      runFfmpeg: (_) async => false,
      temporaryDirectory: () async => directory,
    );

    expect(await service.analyze(audio.path), isNull);

    final ErrorEntry entry = (await ErrorJournal.instance.read()).single;
    expect(entry.place, 'Analyse audio');
    expect(entry.message, isNot(contains('Daft')));
  });

  test('a silence detection that crashes is noted', () async {
    final SilenceTrimmerService service = SilenceTrimmerService(
      runFfmpeg: (_) async => throw StateError('canal'),
      temporaryDirectory: () async => directory,
    );

    await service.detect('/storage/x.mp3', durationMs: 60000);

    expect(await places(), ['Analyse audio']);
  });
}
