import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/silence_trimmer/silence_trimmer.dart';

/// Sortie réelle d'`ametadata` sur un titre qui commence par 2,46 s de silence.
const String _realOutput = '''
frame:21   pts:23633   pts_time:0.492354
lavfi.silence_start=0
frame:102  pts:116945  pts_time:2.436354
lavfi.silence_end=2.458625
lavfi.silence_duration=2.458625
''';

String _starts(double seconds) => 'frame:1    pts:1       pts_time:$seconds\nlavfi.silence_start=$seconds\n';

String _ends(double seconds) => 'frame:2    pts:2       pts_time:$seconds\nlavfi.silence_end=$seconds\n';

/// FFmpeg factice : écrit dans le fichier demandé le texte prévu pour la
/// fenêtre (`head`, `tail` ou `whole`), sans rien écrire s'il n'y en a pas.
class _FakeFfmpeg {
  _FakeFfmpeg({this.head, this.tail, this.whole, this.succeeds = true});

  final String? head;
  final String? tail;
  final String? whole;
  final bool succeeds;
  final List<List<String>> calls = [];
  final List<String> outputs = [];

  Future<bool> run(List<String> arguments) async {
    calls.add(arguments);
    final String filter = arguments[arguments.indexOf('-af') + 1];
    final String path = filter.substring(filter.indexOf('file=') + 'file='.length);
    outputs.add(path);
    final String? text = arguments.contains('-t') ? head : (arguments.contains('-sseof') ? tail : whole);
    if (text != null) File(path).writeAsStringSync(text);
    return succeeds;
  }
}

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('vibe_silence'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<TrimResult> detect(_FakeFfmpeg ffmpeg, {int durationMs = 200000, String path = '/music/a.mp3'}) =>
      SilenceTrimmerService(runFfmpeg: ffmpeg.run, temporaryDirectory: () async => dir)
          .detect(path, durationMs: durationMs);

  test('parses the real ametadata output', () {
    expect(SilenceTrimmerService.parseSilences(_realOutput), [(start: 0.0, end: 2.458625)]);
  });

  test('parses negative and exponent values, and a silence that never ends', () {
    expect(
      SilenceTrimmerService.parseSilences('lavfi.silence_start=-2.26757e-05\nlavfi.silence_end=1\n${_starts(9.5)}'),
      [(start: -2.26757e-05, end: 1.0), (start: 9.5, end: null)],
    );
  });

  test('runs one command per end of the file, the path kept as a single argument', () async {
    final _FakeFfmpeg ffmpeg = _FakeFfmpeg();

    await detect(ffmpeg, path: '/music/Say "yes".mp3');

    const String filter = 'silencedetect=noise=-45dB:d=0.5,ametadata=mode=print:file=';
    expect(ffmpeg.calls, [
      [
        '-hide_banner',
        '-t',
        '12',
        '-i',
        '/music/Say "yes".mp3',
        '-vn',
        '-af',
        '$filter${ffmpeg.outputs[0]}',
        '-f',
        'null',
        '-',
      ],
      [
        '-hide_banner',
        '-sseof',
        '-12',
        '-i',
        '/music/Say "yes".mp3',
        '-vn',
        '-af',
        '$filter${ffmpeg.outputs[1]}',
        '-f',
        'null',
        '-',
      ],
    ]);
    expect(ffmpeg.outputs.toSet(), hasLength(2));
    expect(dir.listSync(), isEmpty);
  });

  test('trims the leading silence and the trailing one of the two windows', () async {
    final TrimResult result = await detect(_FakeFfmpeg(head: _realOutput, tail: _starts(9.5)));

    expect((result.trimStartMs, result.trimEndMs), (2459, 2500));
  });

  test('accepts a silence starting slightly before zero', () async {
    final TrimResult result = await detect(_FakeFfmpeg(head: '${_starts(-0.0229)}${_ends(1.5)}'));

    expect(result.trimStartMs, 1500);
  });

  test('ignores a silence inside the music, at both ends', () async {
    final TrimResult result = await detect(_FakeFfmpeg(
      head: '${_starts(3)}${_ends(4)}',
      tail: '${_starts(2)}${_ends(3)}',
    ));

    expect((result.trimStartMs, result.trimEndMs), (0, 0));
  });

  test('takes the last unfinished silence of the tail', () async {
    final TrimResult result = await detect(_FakeFfmpeg(tail: '${_starts(1)}${_ends(2)}${_starts(11)}'));

    expect(result.trimEndMs, 1000);
  });

  test('uses the track duration as window when it is shorter than 12 s', () async {
    final TrimResult result = await detect(_FakeFfmpeg(tail: _starts(9)), durationMs: 10000);

    expect(result.trimEndMs, 1000);
  });

  for (final (String name, String? head, String? tail) in [
    ('head', _starts(0), null),
    ('tail', null, _starts(0)),
  ]) {
    test('reads the whole file when the $name window is entirely silent', () async {
      final _FakeFfmpeg ffmpeg = _FakeFfmpeg(head: head, tail: tail, whole: '${_starts(0)}${_ends(20)}${_starts(180)}');

      final TrimResult result = await detect(ffmpeg);

      expect((result.trimStartMs, result.trimEndMs), (20000, 20000));
      expect(ffmpeg.calls, hasLength(3));
      expect(ffmpeg.calls.last, isNot(contains('-t')));
      expect(ffmpeg.calls.last, isNot(contains('-sseof')));
      expect(dir.listSync(), isEmpty);
    });
  }

  test('a fully silent file is not trimmed at all', () async {
    final TrimResult result = await detect(_FakeFfmpeg(head: _starts(0), tail: _starts(0), whole: _starts(0)));

    expect((result.trimStartMs, result.trimEndMs), (0, 0));
  });

  test('no output file or a failed command means no silence', () async {
    for (final _FakeFfmpeg ffmpeg in [_FakeFfmpeg(), _FakeFfmpeg(head: _realOutput, succeeds: false)]) {
      final TrimResult result = await detect(ffmpeg);

      expect((result.trimStartMs, result.trimEndMs), (0, 0));
    }
    expect(dir.listSync(), isEmpty);
  });

  for (final Object error in [StateError('no plugin'), TimeoutException('FFmpeg ne répond plus')]) {
    test('gives up at the first ${error.runtimeType}, without throwing: the track is kept whole', () async {
      int commands = 0;
      final SilenceTrimmerService service = SilenceTrimmerService(
        runFfmpeg: (_) async {
          commands++;
          throw error;
        },
        temporaryDirectory: () async => dir,
      );

      final TrimResult result = await service.detect('/music/a.mp3', durationMs: 200000);

      expect((result.trimStartMs, result.trimEndMs), (0, 0));
      expect(commands, 1);
    });
  }
}
