import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/media/video_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the target is the screen, at most 1080 pixels wide, in the same proportions', () {
    expect(videoTarget(const Size(1080, 2400)), const Size(1080, 2400));
    expect(videoTarget(const Size(720, 1600)), const Size(720, 1600));
    final Size pixel8Pro = videoTarget(const Size(1344, 2992));
    expect(pixel8Pro.width, 1080);
    expect(pixel8Pro.aspectRatio, closeTo(1344 / 2992, 0.0001));
  });

  test('thirty seconds of full-screen video stay around 35 MB', () {
    const Size screen = Size(1080, 2400);
    expect(videoBitrate(screen), closeTo(9.3e6, 0.1e6));
    expect(clipBytes(screen, kMaxClip), closeTo(35e6, 1e6));
    expect(clipBytes(screen, const Duration(seconds: 10)), closeTo(11.7e6, 0.3e6));
  });

  group('conversion', () {
    const MethodChannel channel = MethodChannel('vibe_media');
    final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late MethodCall sent;

    /// Répond comme le module Android : une avancée, puis [answer].
    void phone(Object? Function() answer) {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        sent = call;
        final ByteData progress = const StandardMethodCodec().encodeMethodCall(const MethodCall('progress', 42));
        await messenger.handlePlatformMessage('vibe_media', progress, (_) {});
        return answer();
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    Future<bool> convert(List<double> progress) => const VideoConverter().convert(
          source: 'content://media/1',
          output: '/cache/clip.mp4',
          crop: const Rect.fromLTRB(0.25, 0, 0.75, 1),
          size: const Size(540, 1200),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 12),
          onProgress: progress.add,
        );

    test('the phone receives the crop, the excerpt, the size and the bitrate', () async {
      phone(() => true);
      final List<double> progress = [];

      expect(await convert(progress), isTrue);

      expect(sent.method, 'exportVideo');
      expect(sent.arguments, {
        'source': 'content://media/1',
        'output': '/cache/clip.mp4',
        'left': 0.25,
        'top': 0.0,
        'right': 0.75,
        'bottom': 1.0,
        'width': 540,
        'height': 1200,
        'startMs': 2000,
        'endMs': 12000,
        'bitrate': videoBitrate(const Size(540, 1200)),
        'frameRate': 30,
      });
      expect(progress, [0.42]);
    });

    test('a stopped conversion is not an error, a failed one is', () async {
      phone(() => false);
      expect(await convert([]), isFalse);

      phone(() => throw PlatformException(code: 'ERROR_CODE_DECODING_FORMAT_UNSUPPORTED'));
      await expectLater(convert([]), throwsA(isA<PlatformException>()));
    });
  });
}
