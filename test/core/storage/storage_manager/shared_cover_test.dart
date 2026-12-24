import 'dart:io';

import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/blacklist_repository.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';

class _FakeDisk extends DiskSpacePlus {
  @override
  Future<double?> get getFreeDiskSpace async => null;
}

/// La pochette intégrée d'une autre version (`<id>~2`) porte l'id de base.
void main() {
  late Directory root;
  late AppDatabase db;
  late TrackRepository tracks;
  late StorageManagerService storage;

  setUp(() {
    root = Directory.systemTemp.createTempSync('vibe_shared_cover');
    Directory(p.join(root.path, 'track_covers')).createSync();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tracks = TrackRepository(db);
    storage = StorageManagerService(
      diskSpace: _FakeDisk(),
      appFolderResolver: () async => root,
      isUsed: tracks.isCoverUsed,
    );
  });
  tearDown(() async {
    await db.close();
    root.deleteSync(recursive: true);
  });

  File cover(String name) => File(p.join(root.path, 'track_covers', name))..writeAsBytesSync([1]);

  Future<Track> add(String id, File image) async {
    await tracks.upsertTrack(ScannedTrack(
      id: id,
      title: 'Title',
      album: '',
      primaryArtist: 'Artist',
      artists: const ['Artist'],
      filePath: '/music/$id.mp3',
      durationMs: 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    ));
    await tracks.updateCoverArtPath(id, image.path);
    return (await tracks.findById(id))!;
  }

  Future<void> changeCover(String id) => storage.importTrackCoverImage(
        File(p.join(root.path, 'picked.jpg'))..writeAsBytesSync([2]),
        id,
        save: (path) => tracks.updateCoverArtPath(id, path),
      );

  test('a new cover for a title keeps the one of its other version', () async {
    final File own = cover('song_1700000000000.jpg');
    final File ofVersion = cover('song_1700000000001.jpg');
    await add('song', own);
    await add('song~2', ofVersion);

    await changeCover('song');

    expect(own.existsSync(), isFalse);
    expect(ofVersion.existsSync(), isTrue);
  });

  test('nor the one of a version in the blacklist, which can come back', () async {
    final File ofVersion = cover('song_1700000000001.jpg');
    await add('song', cover('song_1700000000000.jpg'));
    final Track version = await add('song~2', ofVersion);
    await BlacklistRepository(db).blacklist([version], reason: BlacklistReason.manual);

    await changeCover('song');

    expect(ofVersion.existsSync(), isTrue);
  });

  test('the app itself runs with this check', () async {
    final ProviderContainer container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    final File used = cover('song_1700000000000.jpg');
    await add('song', used);

    final Future<bool> Function(String path) isUsed = container.read(storageManagerServiceProvider).isUsed!;

    expect(await isUsed(used.path), isTrue);
    expect(await isUsed(p.join(root.path, 'track_covers', 'song_1700000000009.jpg')), isFalse);
  });
}
