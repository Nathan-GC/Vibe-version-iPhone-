import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/bootstrap.dart';

void main() {
  late List<String> logs;

  setUp(() => logs = []);

  /// `debugPrint` doit être rendu avant la fin du test.
  Future<void> capturing(Future<void> Function() body) async {
    final DebugPrintCallback original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) => logs.add(message ?? '');
    try {
      await body();
    } finally {
      debugPrint = original;
    }
  }

  testWidgets('the audio service starts at once, background tasks only after a first frame', (tester) async {
    final List<String> started = [];
    startServices(
      audioService: () async => started.add('audio'),
      backgroundTasks: () async => started.add('background'),
    );
    expect(started, ['audio']);

    await tester.pumpWidget(const SizedBox());

    expect(started, ['audio', 'background']);
  });

  testWidgets('an audio service that fails or never answers does not hold back the rest', (tester) async {
    await capturing(() async {
      for (final Future<void> Function() audio in [
        () async => throw StateError('service refusé'),
        () => throw StateError('canal absent'),
        () => Completer<void>().future,
      ]) {
        int background = 0;
        startServices(audioService: audio, backgroundTasks: () async => background++);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();

        expect(background, 1);
        expect(tester.takeException(), isNull);
      }
    });
    expect(logs, hasLength(2));
    expect(logs.first, contains('service audio'));
  });

  testWidgets('background tasks that fail are logged, not thrown', (tester) async {
    await capturing(() async {
      startServices(audioService: () async {}, backgroundTasks: () async => throw StateError('workmanager'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    expect(tester.takeException(), isNull);
    expect(logs.single, contains('tâches de fond'));
  });
}
