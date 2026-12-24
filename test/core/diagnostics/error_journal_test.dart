import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:drift/isolate.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/diagnostics/error_journal.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

/// Rien de ce qui suit ne doit finir dans le journal.
const List<String> _secrets = [
  'Daft Punk',
  'Daft',
  'Punk',
  'One More Time',
  'Discovery',
  'Soirée',
  'été',
  'storage',
  'emulated',
  'nathan',
  'Users',
  'com.vibeplayer',
];

void _expectClean(String? message) {
  expect(message, isNotNull);
  for (final String secret in _secrets) {
    expect(message!.toLowerCase(), isNot(contains(secret.toLowerCase())), reason: message);
  }
}

DioException _dio(DioExceptionType type, {int? status, Object? error}) {
  final RequestOptions options = RequestOptions(
    path: 'https://itunes.apple.com/search',
    queryParameters: {'term': 'Daft Punk One More Time'},
  );
  return DioException(
    requestOptions: options,
    type: type,
    error: error,
    response: status == null ? null : Response<Object?>(requestOptions: options, statusCode: status, data: 'Daft'),
  );
}

void main() {
  group('privacy', () {
    test('a full path only keeps the extension, whatever its shape', () {
      for (final String message in [
        'Cannot open /storage/emulated/0/Music/Daft Punk/Discovery/One More Time.mp3',
        'Cannot open /data/user/0/com.vibeplayer.app/files/Soirée été/Daft Punk - One More Time.mp3',
        'Cannot open file:///storage/emulated/0/Music/Daft%20Punk/One%20More%20Time.mp3',
        r'Cannot open C:\Users\nathan\Musique\Soirée été\One More Time.mp3',
        'Cannot open content://media/external/audio/Daft Punk/One More Time.mp3',
        "Cannot open '/storage/emulated/0/Guns n' Roses/Daft Punk's One More Time.mp3'",
        'Cannot open Daft Punk - One More Time.mp3',
      ]) {
        final String? clean = describeError(Exception(message));
        _expectClean(clean);
        expect(clean, contains('‹fichier .mp3›'), reason: message);
      }
    });

    test('a folder or a file without extension leaves nothing behind', () {
      final String? clean = describeError(StateError('No space in /storage/emulated/0/Daft Punk/Soirée été'));
      _expectClean(clean);
      expect(clean, contains('‹fichier›'));
    });

    test('a file system error keeps the system reason, not the name', () {
      final String? clean = describeError(const FileSystemException(
        'Cannot open file',
        '/storage/emulated/0/Music/Daft Punk - One More Time.flac',
        OSError('Permission denied', 13),
      ));
      _expectClean(clean);
      expect(clean, allOf(contains('Cannot open file'), contains('‹fichier .flac›'), contains('Permission denied')));
    });

    test('an address only keeps its domain', () {
      final String? clean = describeError(
          Exception('GET https://nathan:pw@itunes.apple.com/search?term=Daft+Punk failed for nathan@example.com'));
      _expectClean(clean);
      expect(clean, contains('itunes.apple.com'));
      expect(clean, isNot(contains('term')));
    });

    test('quoted texts are removed, apostrophes included', () {
      for (final String message in [
        "Playlist 'Soirée d'été' introuvable",
        'Playlist "Daft Punk" introuvable',
        'Playlist « Soirée été » introuvable',
        'Playlist “Discovery” introuvable',
        "Titre 'One More Time",
        "Titre 'Rock 'n' Punk' introuvable",
      ]) {
        _expectClean(describeError(Exception(message)));
      }
      expect(describeError(Exception("L'import n'a pas abouti")), contains("L'import n'a pas abouti"));
    });

    test('an already imported title is not named', () {
      _expectClean(describeError(Exception('« One More Time » est déjà dans la bibliothèque')));
    });

    test('only the first line is kept, 300 characters at most', () {
      final String clean = describeError(Exception('${'x' * 500}\nDaft Punk'))!;
      _expectClean(clean);
      expect(clean.length, lessThanOrEqualTo(320));
    });

    test('a SQLite error keeps the message and the statement, never the values', () {
      final String clean = describeError(SqliteException(
        extendedResultCode: 2067,
        message: 'UNIQUE constraint failed: tracks.id',
        causingStatement: 'INSERT INTO "tracks" ("title", "artist")\nVALUES (?, \'Daft Punk\')',
        parametersToStatement: ['One More Time', 'Daft Punk'],
      ))!;
      _expectClean(clean);
      expect(clean, contains('UNIQUE constraint failed: tracks.id'));
      expect(clean, contains('INSERT INTO "tracks" ("title", "artist")'));
      expect(clean, isNot(contains('parameters')));
    });

    test('the same error coming from the database isolate is cleaned too', () async {
      final DriftIsolate isolate = await DriftIsolate.spawn(() => DatabaseConnection(NativeDatabase.memory()));
      final AppDatabase db = AppDatabase.forTesting(await isolate.connect(singleClientMode: true));
      addTearDown(db.close);
      Object? caught;
      try {
        await db.customInsert(
          'INSERT INTO no_such_table VALUES (?)',
          variables: [const Variable<String>('One More Time')],
        );
      } catch (error) {
        caught = error;
      }
      expect(caught, isA<DriftRemoteException>());

      final String? clean = describeError(caught!);
      _expectClean(clean);
      expect(clean, allOf(contains('no such table'), contains('INSERT INTO no_such_table')));
    });

    test('a database error that only survives as text loses its values', () {
      final String? clean = describeError(Exception(
          'SqliteException(19): constraint failed, Causing statement: INSERT ?, parameters: One More Time, Daft Punk'));
      _expectClean(clean);
    });

    test('a format error does not keep the source text', () {
      final String? clean = describeError(const FormatException('Unexpected character', '{"title":"Daft Punk"', 3));
      _expectClean(clean);
      expect(clean, contains('Unexpected character'));
    });

    test('a platform error does not keep its details', () {
      final String? clean = describeError(PlatformException(code: 'E1', message: 'refusé', details: 'Daft Punk'));
      _expectClean(clean);
      expect(clean, allOf(contains('E1'), contains('refusé')));
    });

    test('a plain text is cleaned like the rest', () {
      expect(describeError('FFmpeg a échoué'), 'FFmpeg a échoué');
      _expectClean(describeError('Lecture de /storage/emulated/0/Daft Punk.mp3 impossible'));
    });

    test('an assertion of the framework still says where it failed', () {
      final String? clean =
          describeError(Exception("'package:flutter/src/widgets/x.dart': Failed assertion: line 5: is not true."));
      expect(clean, contains('package:flutter/src/widgets/x.dart'));
    });
  });

  group('network', () {
    test('ordinary connection failures are not errors of the app', () {
      for (final Object error in [
        _dio(DioExceptionType.connectionTimeout),
        _dio(DioExceptionType.sendTimeout),
        _dio(DioExceptionType.receiveTimeout),
        _dio(DioExceptionType.connectionError),
        _dio(DioExceptionType.cancel),
        _dio(DioExceptionType.unknown, error: const SocketException('Failed host lookup')),
        const SocketException('Failed host lookup'),
      ]) {
        expect(describeError(error), isNull, reason: '$error');
      }
    });

    test('a refused, failing or unreadable answer is noted with the domain only', () {
      for (final DioException error in [
        _dio(DioExceptionType.badResponse, status: 403),
        _dio(DioExceptionType.badResponse, status: 503),
        _dio(DioExceptionType.unknown, error: const FormatException('Unexpected character', 'Daft Punk')),
      ]) {
        final String? clean = describeError(error);
        _expectClean(clean);
        expect(clean, contains('itunes.apple.com'));
      }
      expect(describeError(_dio(DioExceptionType.badResponse, status: 403)), contains('403'));
    });
  });

  group('file', () {
    late Directory directory;
    DateTime now = DateTime(2026, 12, 24, 14, 3);

    final List<ErrorJournal> opened = [];

    setUp(() async => directory = await Directory.systemTemp.createTemp('journal'));
    tearDown(() async {
      // Sous Windows, un fichier encore écrit ne se supprime pas.
      for (final ErrorJournal journal in opened) {
        await journal.flush();
      }
      opened.clear();
      await directory.delete(recursive: true);
    });

    ErrorJournal open() {
      opened.add(ErrorJournal(directory: () async => directory, clock: () => now));
      return opened.last;
    }

    File file() => File('${directory.path}/journal_erreurs.jsonl');

    test('newest first, readable again after a restart, one JSON line each', () async {
      final ErrorJournal journal = open();
      journal.record('Lecture', StateError('premier'));
      now = now.add(const Duration(minutes: 1));
      journal.record('Import', StateError('second'));
      await journal.flush();

      final List<ErrorEntry> entries = await open().read();
      expect(entries.map((e) => e.place), ['Import', 'Lecture']);
      expect(entries.first.message, 'StateError: Bad state: second');
      expect(entries.first.date, now);
      expect(file().readAsLinesSync(), hasLength(2));
      expect(directory.listSync(), hasLength(1), reason: 'pas de fichier temporaire oublié');
    });

    test('the same error in a row is counted, not repeated', () async {
      final ErrorJournal journal = open();
      for (int i = 0; i < 12; i++) {
        journal.record('Import', FileSystemException('Illisible', '/storage/emulated/0/$i.mp3'));
      }
      await journal.flush();
      expect((await journal.read()).single.count, 12);

      final ErrorJournal restarted = open()..record('Import', FileSystemException('Illisible', '/sdcard/x.mp3'));
      await restarted.flush();
      expect((await restarted.read()).single.count, 13);

      restarted.record('Lecture', StateError('autre'));
      restarted.record('Import', FileSystemException('Illisible', '/sdcard/x.mp3'));
      expect(await restarted.read(), hasLength(3), reason: 'seulement « à la suite »');
    });

    test('keeps the 200 newest errors', () async {
      final ErrorJournal journal = open();
      for (int i = 0; i < 230; i++) {
        journal.record('Vibe', StateError('n$i'));
      }
      await journal.flush();

      final List<ErrorEntry> entries = await open().read();
      expect(entries, hasLength(ErrorJournal.maxEntries));
      expect(entries.first.message, contains('n229'));
      expect(entries.last.message, contains('n30'));
    });

    test('keeps 6 lines of the app stack at most', () async {
      final StackTrace stack = StackTrace.fromString([
        '#0 List.[] (dart:core-patch/array.dart:1)',
        for (int i = 1; i <= 8; i++) '#$i A.b (package:playlist_app/a.dart:$i:1)',
        '#9 State.setState (package:flutter/src/widgets/framework.dart:2:1)',
      ].join('\n'));
      final ErrorJournal journal = open()..record('Vibe', StateError('x'), stack);

      final List<String> kept = (await journal.read()).single.stack;
      expect(kept, hasLength(6));
      expect(kept, everyElement(contains('package:playlist_app/')));
    });

    test('a damaged file keeps what can still be read', () async {
      final ErrorJournal journal = open()..record('Lecture', StateError('bon'));
      await journal.flush();
      file().writeAsBytesSync([...file().readAsBytesSync(), 0xff, 0x7b, 10, ...'{"d":1}\n[]\n'.codeUnits]);

      final ErrorJournal restarted = open()..record('Import', StateError('après'));
      expect((await restarted.read()).map((e) => e.place), ['Import', 'Lecture']);
    });

    test('clearing empties the file for good', () async {
      final ErrorJournal journal = open()..record('Lecture', StateError('x'));
      await journal.clear();

      expect(await journal.read(), isEmpty);
      expect(await open().read(), isEmpty);
    });

    test('recording never throws, even without any folder or with a hostile error', () async {
      final ErrorJournal journal = ErrorJournal(directory: () => throw MissingPluginException());
      journal.record('Vibe', _Hostile());
      journal.record('Vibe', StateError('x'));
      await journal.flush();

      expect(await journal.read(), hasLength(2));
    });

    test('the global function records in the shared journal', () async {
      final ErrorJournal previous = ErrorJournal.instance;
      addTearDown(() => ErrorJournal.instance = previous);
      ErrorJournal.instance = open();

      recordError('Lecture', StateError('x'));
      recordError('Lecture', _dio(DioExceptionType.connectionError));

      expect(await ErrorJournal.instance.read(), hasLength(1));
    });
  });
}

class _Hostile implements Exception {
  @override
  String toString() => throw StateError('toString');
}
