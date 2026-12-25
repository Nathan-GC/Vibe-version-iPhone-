import 'dart:convert';
import 'dart:io';

import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/storage/storage_manager/imported_audio_file.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';

class _FakeDisk extends DiskSpacePlus {
  @override
  Future<double?> get getFreeDiskSpace async => null;
}

void main() {
  late Directory root;
  late StorageManagerService service;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('storage_manager_test');
    service = StorageManagerService(diskSpace: _FakeDisk(), appFolderResolver: () async => root);
  });

  tearDown(() => root.delete(recursive: true));

  File seed(String folder, String name) {
    final File f = File(p.join(root.path, folder, name));
    f.createSync(recursive: true);
    return f;
  }

  test('newOwnedFilePath returns a distinct path on each call', () async {
    final String a = await service.newOwnedFilePath('vibe_backgrounds', 'pl', '.mp4');
    File(a).createSync();
    final String b = await service.newOwnedFilePath('vibe_backgrounds', 'pl', '.mp4');
    expect(a, isNot(b));
    expect(p.basename(a), matches(RegExp(r'^pl_\d+\.mp4$')));
    expect(Directory(p.dirname(a)).existsSync(), isTrue);
  });

  test('deleteOtherOwnedFiles removes legacy and stamped files of the id only', () async {
    final File legacy = seed('track_covers', 'a_b_c.jpg');
    final File oldStamped = seed('track_covers', 'a_b_c_1700000000123.png');
    final File keep = seed('track_covers', 'a_b_c_1700000000456.jpg');
    final File otherId = seed('track_covers', 'a_b_c_d_1700000000789.jpg');
    final File numberedId = seed('track_covers', 'a_b_c_2.jpg');
    final File prefixOnly = seed('track_covers', 'a_b.jpg');
    final File alpha = seed('track_covers', 'a_b_c_x.jpg');

    await service.deleteOtherOwnedFiles('track_covers', {'a_b_c': keep.path});

    expect(legacy.existsSync(), isFalse);
    expect(oldStamped.existsSync(), isFalse);
    for (final File kept in [keep, otherId, numberedId, prefixOnly, alpha]) {
      expect(kept.existsSync(), isTrue, reason: kept.path);
    }
  });

  test('deleteOtherOwnedFiles handles many ids at once, each with its own file to keep', () async {
    final File oldA = seed('track_covers', 'a_1700000000001.jpg');
    final File keepA = seed('track_covers', 'a_1700000000002.jpg');
    final File oldB = seed('track_covers', 'b_1700000000001.jpg');
    final File other = seed('track_covers', 'c_1700000000001.jpg');

    await service.deleteOtherOwnedFiles('track_covers', {'a': keepA.path, 'b': ''});

    expect([oldA, keepA, oldB, other].map((f) => f.existsSync()), [false, true, false, true]);
  });

  test('a very long id gives a name the system accepts, still recognised as its own', () async {
    final String id = 'ずっと真夜中でいいのに' * 12;
    final File source = File(p.join(root.path, 'c.jpg'))..writeAsStringSync('x');
    final List<String> saved = [];
    Future<void> save(String path) async => saved.add(path);

    await service.importTrackCoverImage(source, id, save: save);
    await service.importTrackCoverImage(source, id, save: save);

    expect(utf8.encode(p.basename(saved.last)).length, lessThanOrEqualTo(255));
    expect(saved.map((path) => File(path).existsSync()), [false, true]);
    expect(p.basename(await service.newOwnedFilePath('track_covers', '$id bis', '.jpg')),
        isNot(startsWith(p.basenameWithoutExtension(saved.last).split('_').first)));
  });

  test('an audio file with a very long name is imported too', () async {
    final File source = File(p.join(root.path, 'src', '${'夜' * 60} - ${'朝' * 20}.mp3'))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');

    final ImportedAudioFile imported = await service.importAudioFile(source);

    expect(utf8.encode(p.basename(imported.file.path)).length, lessThanOrEqualTo(255));
    expect(imported.file.readAsStringSync(), 'x');
    expect(imported.sanitizedFromOriginalName.title, '朝' * 20);
  });

  test('the copy keeps the format of the original', () async {
    for (final (String name, String expected) in [
      ('Daft Punk - Contact.M4A', 'Daft Punk-Contact.m4a'),
      ('Daft Punk - Contact.flac', 'Daft Punk-Contact.flac'),
      ('Daft Punk - Contact', 'Daft Punk-Contact.mp3'),
    ]) {
      final File source = seed('src', name)..writeAsStringSync('x');

      expect(p.basename((await service.importAudioFile(source)).file.path), expected);
    }
  });

  test('importing a video replaces the old video but keeps the image of the playlist', () async {
    final File oldVideo = seed('vibe_backgrounds', 'pl.mp4');
    final File image = seed('vibe_backgrounds', 'pl_1700000000111.jpg');
    final File source = File(p.join(root.path, 'src.mp4'))..writeAsStringSync('v');

    late String imported;
    await service.importVibeBackgroundVideo(source, 'pl', save: (path) async => imported = path);

    expect(File(imported).existsSync(), isTrue);
    expect(imported, isNot(oldVideo.path));
    expect(oldVideo.existsSync(), isFalse);
    expect(image.existsSync(), isTrue);
  });

  test('window image goes to window_backgrounds and never touches the custom Vibe image of the playlist', () async {
    final File custom = seed('vibe_backgrounds', 'pl_1700000000111.jpg');
    final File old = seed('window_backgrounds', 'pl_1700000000222.jpg');
    final File source = File(p.join(root.path, 'w.jpg'))..writeAsStringSync('w');

    late String imported;
    await service.importWindowBackgroundImage(source, 'pl', save: (path) async => imported = path);

    expect(p.basename(p.dirname(imported)), 'window_backgrounds');
    expect(File(imported).existsSync(), isTrue);
    expect(old.existsSync(), isFalse);
    expect(custom.existsSync(), isTrue);
  });

  test('the old file goes only once the new path is saved', () async {
    final File old = seed('playlist_covers', 'pl_1700000000001.png');
    final File source = File(p.join(root.path, 'c.png'))..writeAsStringSync('x');
    late bool oldThereWhileSaving;
    late String imported;

    await service.importPlaylistCoverImage(source, 'pl', save: (path) async {
      oldThereWhileSaving = old.existsSync() && File(path).existsSync();
      imported = path;
    });

    expect(oldThereWhileSaving, isTrue);
    expect(old.existsSync(), isFalse);
    expect(File(imported).existsSync(), isTrue);
    expect(source.existsSync(), isTrue, reason: "never a file outside the app's cache");
  });

  test('an import that cannot be saved changes nothing', () async {
    final File old = seed('playlist_covers', 'pl_1700000000001.png');
    final File source = File(p.join(root.path, 'c.png'))..writeAsStringSync('x');

    await expectLater(
      service.importPlaylistCoverImage(source, 'pl', save: (_) async => throw StateError('base verrouillée')),
      throwsStateError,
    );

    expect(old.parent.listSync().map((f) => p.basename(f.path)), [p.basename(old.path)]);
  });

  test('files left behind by a previous run go at startup, the rest of the cache stays', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
    // Conversion coupée : le clip incomplet. Photo : les pixels bruts aussi.
    final File clip = await StorageManagerService.newCropFile('.mp4');
    final File raw = File('${(await StorageManagerService.newCropFile('.jpg')).path}.rgba');
    // Copies laissées par `image_picker` jusqu'à la 1.6.1, et une analyse coupée avec l'app.
    final Directory picked = Directory(p.join(root.path, 'be13d149-264f-4534-8cac-1a8e5111eb6e'))..createSync();
    final List<File> old = [
      clip,
      raw,
      for (final String name in ['scaled_82.jpg', 'bass_analysis_1798096363538702.txt', 'silence_17_0.txt'])
        File(p.join(root.path, name)),
    ];
    final File other = File(p.join(root.path, 'autre.jpg'));
    for (final File file in [...old, File(p.join(picked.path, '82.mp4')), other]) {
      file.writeAsStringSync('x');
      file.setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    }
    final File running = File(p.join(root.path, 'bass_analysis_1798096363538703.txt'))..createSync();
    final File apk = File(p.join(root.path, 'file_picker', '1798212081358', 'vibe.apk'))..createSync(recursive: true);

    await StorageManagerService.deleteAbandonedFiles();

    expect(p.dirname(clip.path), root.path);
    expect(old.where((file) => file.existsSync()), isEmpty);
    expect(picked.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    expect(running.existsSync(), isTrue, reason: 'an analysis started since the app opened');
    expect(apk.existsSync(), isTrue, reason: 'Android may restart the app while the user allows the install');

    await StorageManagerService.deleteAbandonedFiles(now: DateTime.now().add(const Duration(hours: 2)));

    expect(apk.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });

  test('deleting a playlist removes its cover and both backgrounds, not those of the others', () async {
    final List<File> mine = [
      seed('playlist_covers', 'pl_1700000000001.png'),
      seed('vibe_backgrounds', 'pl_1700000000002.jpg'),
      seed('vibe_backgrounds', 'pl_1700000000003.mp4'),
      seed('window_backgrounds', 'pl.jpg'),
    ];
    final File other = seed('vibe_backgrounds', 'pl2_1700000000004.jpg');

    await service.deletePlaylistFiles('pl');

    expect(mine.where((f) => f.existsSync()), isEmpty);
    expect(other.existsSync(), isTrue);
  });
}
