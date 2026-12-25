import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/media/video_export.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';

/// Ce que l'iPhone fait autrement pour une vidéo de fond : le sélecteur copie, FFmpeg convertit. La conversion elle-même
/// n'est vérifiable que sur un iPhone.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(String channel, Object? Function(MethodCall call) reply) {
    final MethodChannel mocked = MethodChannel(channel);
    messenger.setMockMethodCallHandler(mocked, (call) async => reply(call));
    addTearDown(() => messenger.setMockMethodCallHandler(mocked, null));
  }

  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('the video comes from the iPhone picker, as a file address', () async {
    answer('plugins.flutter.io/image_picker', (call) => call.method == 'pickVideo' ? '/tmp/image_picker_Été 1.mov' : null);

    expect(Uri.parse((await chooseVideo())!).toFilePath(windows: false), '/tmp/image_picker_Été 1.mov');
  });

  test('FFmpeg receives the excerpt, the crop, the size and the bitrate, and drops the metadata', () {
    final List<String> arguments = iphoneVideoArguments(
      source: 'file:///tmp/film.mov',
      output: '/cache/clip.mp4',
      crop: const Rect.fromLTRB(0.25, 0, 0.75, 1),
      size: const Size(540, 1200),
      start: const Duration(seconds: 2),
      end: const Duration(milliseconds: 12500),
    );
    String after(String option) => arguments[arguments.indexOf(option) + 1];

    expect(after('-ss'), '2.0');
    expect(after('-t'), '10.5');
    expect(after('-i'), endsWith('film.mov'));
    expect(after('-map_metadata'), '-1');
    expect(arguments, contains('-an'));
    expect(after('-vf'), startsWith('crop=iw*0.5:ih*1.0:iw*0.25:ih*0.0,scale=540:1200:'));
    expect(after('-c:v'), 'h264_videotoolbox');
    expect(after('-b:v'), '${videoBitrate(const Size(540, 1200))}');
    expect(arguments.last, '/cache/clip.mp4');
    // `-ss` avant `-i` : sinon FFmpeg décoderait tout ce qui précède l'extrait.
    expect(arguments.indexOf('-ss'), lessThan(arguments.indexOf('-i')));
  });

  test('the copy the picker leaves in tmp/, outside the cache, is deleted; another file is not', () async {
    final Directory root = Directory.systemTemp.createTempSync('ios_tmp');
    addTearDown(() => root.deleteSync(recursive: true));
    final Directory cache = Directory('${root.path}/Caches')..createSync();
    final File copy = File('${root.path}/image_picker_1.mov')..createSync();
    final File other = File('${root.path}/film.mov')..createSync();
    answer('plugins.flutter.io/path_provider', (_) => cache.path);

    await StorageManagerService.discardCachedFile(copy);
    await StorageManagerService.discardCachedFile(other);

    expect(copy.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}
