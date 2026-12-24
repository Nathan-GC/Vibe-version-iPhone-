import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/library_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';

/// Lecture factice (ffprobe/ffmpeg indisponibles hors appareil) : un titre par
/// fichier ; le nom du fichier choisit le cas d'erreur.
class _FakeReader implements LibraryScanService {
  final List<String> read = [];
  Future<void> Function(String name)? onRead;

  @override
  Future<ScannedTrack?> processSingleFile(File file, {Future<bool> Function(String trackKey)? skipKey}) async {
    final String name = p.basenameWithoutExtension(file.path);
    read.add(name);
    await onRead?.call(name);
    if (name.startsWith('broken')) throw const FileSystemException('corrompu');
    return ScannedTrack(
      id: name,
      title: name,
      album: '',
      primaryArtist: 'Artist',
      artists: const ['Artist'],
      filePath: file.path,
      durationMs: name.startsWith('nodur') ? 0 : 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;
  late TrackRepository repository;
  late Directory root;
  late _FakeReader reader;
  late FullDeviceScanProgress progress;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
    root = Directory.systemTemp.createTempSync('vibe_scan');
    reader = _FakeReader();
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  File write(String name) => File(p.join(root.path, '$name.mp3'))..writeAsBytesSync([1, 2, 3]);

  Future<void> scan({
    Future<void> Function(ScannedTrack track)? onTrack,
    Directory? from,
    Duration fileTimeout = const Duration(minutes: 1),
  }) =>
      FullDeviceScanService(
        scanService: reader,
        resolveRoot: () async => from ?? root,
        fileTimeout: fileTimeout,
      ).scan(
        trackRepository: repository,
        onTrack: onTrack ?? repository.upsertTrack,
        onProgress: (value) => progress = value,
      );

  Future<List<String>> titles() async => (await repository.fetchAllTracks()).map((t) => t.title).toList()..sort();

  test('hands each track over as soon as it is read, without waiting for the others', () async {
    write('fast');
    write('slow');
    final Completer<void> gate = Completer<void>();
    final Completer<void> handed = Completer<void>();
    reader.onRead = (name) => name == 'slow' ? gate.future : Future<void>.value();

    final Future<void> running = scan(onTrack: (track) async {
      await repository.upsertTrack(track);
      if (track.title == 'fast') handed.complete();
    });
    await handed.future;

    expect(await titles(), ['fast']);
    gate.complete();
    await running;
    expect(await titles(), ['fast', 'slow']);
  });

  test('keeps four files in flight, taking the next one as soon as one ends', () async {
    for (int i = 0; i < 9; i++) {
      write('t$i');
    }
    final List<Completer<void>> gates = [];
    reader.onRead = (_) {
      gates.add(Completer<void>());
      return gates.last.future;
    };
    Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 200));

    final Future<void> running = scan();
    await settle();
    expect(reader.read, hasLength(4));

    gates.first.complete();
    await settle();
    expect(reader.read, hasLength(5));

    reader.onRead = null;
    for (final Completer<void> gate in gates.skip(1)) {
      gate.complete();
    }
    await running;
    expect(await titles(), hasLength(9));
  });

  test('a failing file is counted and skipped, the others are saved', () async {
    write('good');
    write('broken');
    write('nodur');
    write('refused');
    final File vanishing = write('vanishing');
    reader.onRead = (name) async {
      if (name == 'vanishing') await vanishing.delete();
    };

    await scan(onTrack: (track) async {
      if (track.title == 'refused') throw StateError('disque plein');
      await repository.upsertTrack(track);
    });

    expect(await titles(), ['good']);
    expect(progress.phase, FullDeviceScanPhase.done);
    expect((progress.processed, progress.total, progress.unreadable), (5, 5, 4));
  });

  test('files that never answer do not hold the scan', () async {
    for (int i = 0; i < 5; i++) {
      write('stuck$i');
    }
    write('good');
    reader.onRead = (name) => name.startsWith('stuck') ? Completer<void>().future : Future<void>.value();

    await scan(fileTimeout: const Duration(milliseconds: 300));

    expect(await titles(), ['good']);
    expect((progress.processed, progress.unreadable), (6, 5));
  });

  test('an interrupted scan reads only what is missing and imports nothing twice', () async {
    write('a');
    write('b');
    write('c');
    await scan(onTrack: (track) async {
      if (track.title == 'c') throw StateError('application fermée');
      await repository.upsertTrack(track);
    });
    reader.read.clear();

    await scan();

    expect(reader.read, ['c']);
    expect(await titles(), ['a', 'b', 'c']);
    expect(progress.unreadable, 0);
  });

  test('no full hash is stored anymore, the modification date is', () async {
    final File file = write('a');

    await scan();

    final Track track = (await repository.fetchAllTracks()).single;
    expect(track.fileHash, isNull);
    expect(track.lastModifiedEpochMs, file.statSync().modified.millisecondsSinceEpoch);
  });

  test('an unreadable storage fails the whole scan instead of finding nothing', () async {
    await expectLater(scan(from: Directory(p.join(root.path, 'nope'))), throwsA(isA<FileSystemException>()));
    await expectLater(
      FullDeviceScanService(scanService: reader, resolveRoot: () async => null)
          .scan(trackRepository: repository, onTrack: repository.upsertTrack),
      throwsA(isA<FileSystemException>()),
    );
  });
}
