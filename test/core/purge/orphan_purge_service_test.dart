import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/purge/orphan_detector_service.dart';
import 'package:playlist_app/core/purge/orphan_purge_service.dart';
import 'package:playlist_app/core/purge/orphan_track.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';

void main() {
  late AppDatabase db;
  late TrackRepository tracks;
  late Directory dir;
  late StorageManagerService storage;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tracks = TrackRepository(db);
    dir = Directory.systemTemp.createTempSync('vibe_purge');
    Directory(p.join(dir.path, 'track_covers')).createSync();
    storage = StorageManagerService(appFolderResolver: () async => dir, isUsed: tracks.isCoverUsed);
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  File cover(String stem) => File(p.join(dir.path, 'track_covers', '${stem}_1700000000000.jpg'))..writeAsBytesSync([1]);

  Future<Track> add(String id, {String coverPath = '', int bytes = 3}) async {
    final File file = File(p.join(dir.path, '$id.mp3'))..writeAsBytesSync(List.filled(bytes, 0));
    await tracks.upsertTrack(ScannedTrack(
      id: id,
      title: id,
      album: '',
      primaryArtist: 'Artist',
      artists: const ['Artist'],
      filePath: file.path,
      durationMs: 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    ));
    if (coverPath.isNotEmpty) {
      await (db.update(db.tracks)..where((t) => t.id.equals(id)))
          .write(TracksCompanion(coverArtPath: Value(coverPath)));
    }
    return (await tracks.findById(id))!;
  }

  test('the cover leaves with the file, not for a blacklisted title nor the others', () async {
    final File gone = cover('a');
    final File protected = cover('b');
    final File other = cover('c');
    final Track a = await add('a', coverPath: gone.path);
    final Track b = await add('b', coverPath: protected.path);
    await add('c', coverPath: other.path);

    final PurgeResult result =
        await OrphanPurgeService(db, deleteFile: (path) async => path != b.filePath, storage: storage)
            .deleteTracks([a, b]);

    expect(result.blacklisted.map((t) => t.id), ['b']);
    expect(gone.existsSync(), isFalse);
    expect(protected.existsSync(), isTrue, reason: 'le titre masqué peut revenir');
    expect(other.existsSync(), isTrue);
  });

  test('a cover still used by another version of the title is kept', () async {
    final File shared = cover('a');
    final File renamed = cover('old-key');
    final Track a = await add('a');
    final Track old = await add('old-key');
    await add('a~2', coverPath: shared.path);
    await add('new-key', coverPath: renamed.path);

    await OrphanPurgeService(db, deleteFile: (_) async => true, storage: storage).deleteTracks([a, old]);

    expect(shared.existsSync(), isTrue);
    expect(renamed.existsSync(), isTrue);
  });

  test('a deleted version takes its cover away, even stored under the id of the title', () async {
    final File kept = cover('a');
    final File gone = File(p.join(dir.path, 'track_covers', 'a_1700000000001.jpg'))..writeAsBytesSync([1]);
    await add('a', coverPath: kept.path);
    final Track version = await add('a~2', coverPath: gone.path);

    await OrphanPurgeService(db, deleteFile: (_) async => true, storage: storage).deleteTracks([version]);

    expect(gone.existsSync(), isFalse);
    expect(kept.existsSync(), isTrue);
  });

  test('sizes are read for every orphan beyond one batch, 0 for a missing file', () async {
    for (int i = 0; i < 70; i++) {
      await add('t$i', bytes: i);
    }
    File((await tracks.findById('t5'))!.filePath).deleteSync();

    final List<OrphanTrack> found = await OrphanDetectorService(db).findOrphans();

    expect(found, hasLength(70));
    expect({for (final o in found) o.track.id: o.fileSizeBytes}, {for (int i = 0; i < 70; i++) 't$i': i == 5 ? 0 : i});
  });
}
