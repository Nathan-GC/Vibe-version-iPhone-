import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../audio_analysis/ffmpeg_statistics.dart';
import '../../diagnostics/error_journal.dart';

class TrimResult {
  const TrimResult({required this.trimStartMs, required this.trimEndMs});

  final int trimStartMs;
  final int trimEndMs;
}

/// Un silence, en secondes depuis le début de ce qui a été lu ; [end] `null` :
/// pas fini avant la fin.
typedef Silence = ({double start, double? end});

/// Lance FFmpeg avec des arguments et dit s'il a réussi. Injectable pour tester
/// le service sans FFmpeg (indisponible hors appareil).
typedef FfmpegArgumentsRunner = Future<bool> Function(List<String> arguments);

Future<bool> _runWithFfmpegKit(List<String> arguments) async {
  await ensureFfmpegStatisticsDisabled();
  final session = await FFmpegKit.executeWithArguments(arguments);
  return ReturnCode.isSuccess(await session.getReturnCode());
}

/// Détecte le silence en tête/fin de piste (dB < seuil pendant > durée min) via
/// le filtre `silencedetect` de FFmpeg, pour peupler `trim_start_ms`/`trim_end_ms`.
///
/// Convention : `trim_start_ms` = durée de silence à ignorer depuis le début
/// (la lecture doit démarrer à cet offset) ; `trim_end_ms` = durée de silence à
/// ignorer avant la fin (la lecture doit s'arrêter à `duration_ms - trim_end_ms`).
///
/// Seules les deux extrémités sont décodées ([_window] de chaque côté), et le
/// fichier entier si l'une d'elles n'est que silence.
class SilenceTrimmerService {
  SilenceTrimmerService({FfmpegArgumentsRunner? runFfmpeg, Future<Directory> Function()? temporaryDirectory})
      : _runFfmpeg = runFfmpeg ?? _runWithFfmpegKit,
        _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory;

  static const double silenceThresholdDb = -45.0;
  static const Duration minSilenceDuration = Duration(milliseconds: 500);
  static const Duration _window = Duration(seconds: 12);

  // Le premier silence compte comme « en tête » s'il commence à 0,05 s au plus.
  static const double _headTolerance = 0.05;

  static const TrimResult _none = TrimResult(trimStartMs: 0, trimEndMs: 0);

  // Quatre fichiers sont lus à la fois : un fichier de résultat par commande.
  static int _sequence = 0;

  final FfmpegArgumentsRunner _runFfmpeg;
  final Future<Directory> Function() _temporaryDirectory;

  /// Ne lève jamais : sans résultat, le titre est simplement lu en entier.
  Future<TrimResult> detect(String filePath, {required int durationMs}) async {
    try {
      final String seconds = '${_window.inSeconds}';
      final List<Silence> head = await _silences(filePath, ['-t', seconds]);
      final List<Silence> tail = await _silences(filePath, ['-sseof', '-$seconds']);
      if (!_fills(head) && !_fills(tail)) {
        final int windowMs = durationMs < _window.inMilliseconds ? durationMs : _window.inMilliseconds;
        return TrimResult(trimStartMs: _leadingMs(head), trimEndMs: _trailingMs(tail, windowMs));
      }
      final List<Silence> whole = await _silences(filePath, const []);
      if (_fills(whole)) return _none;
      return TrimResult(trimStartMs: _leadingMs(whole), trimEndMs: _trailingMs(whole, durationMs));
    } catch (error, stack) {
      recordError('Analyse audio', error, stack);
      return _none;
    }
  }

  /// Silences écrits par `ametadata`. Une valeur peut être négative ou en
  /// notation scientifique (« -2.26757e-05 »).
  @visibleForTesting
  static List<Silence> parseSilences(String output) {
    final List<Silence> silences = [];
    for (final RegExpMatch match in RegExp(r'lavfi\.silence_(start|end)=(\S+)').allMatches(output)) {
      final double? value = double.tryParse(match.group(2)!);
      if (value == null) continue;
      if (match.group(1) == 'start') {
        silences.add((start: value, end: null));
      } else if (silences.isNotEmpty) {
        silences.last = (start: silences.last.start, end: value);
      }
    }
    return silences;
  }

  /// Le résultat passe par un fichier, jamais par le journal de FFmpeg : un
  /// `ffprobe -v error` lancé en même temps fait taire tout le processus.
  Future<List<Silence>> _silences(String filePath, List<String> seek) async {
    final Directory directory = await _temporaryDirectory();
    final File output = File('${directory.path}/silence_${DateTime.now().microsecondsSinceEpoch}_${_sequence++}.txt');
    final String filter = 'silencedetect=noise=${silenceThresholdDb.round()}dB'
        ':d=${minSilenceDuration.inMilliseconds / 1000},ametadata=mode=print:file=${output.path}';
    try {
      final bool ok =
          await _runFfmpeg(['-hide_banner', ...seek, '-i', filePath, '-vn', '-af', filter, '-f', 'null', '-']);
      if (!ok || !await output.exists()) return const [];
      return parseSilences(await output.readAsString());
    } finally {
      try {
        if (await output.exists()) await output.delete();
      } on FileSystemException {
        // Fichier temporaire : Android videra le cache.
      }
    }
  }

  static bool _fills(List<Silence> silences) =>
      silences.isNotEmpty && silences.first.start <= _headTolerance && silences.first.end == null;

  static int _leadingMs(List<Silence> silences) {
    if (silences.isEmpty || silences.first.start > _headTolerance) return 0;
    return ((silences.first.end ?? 0) * 1000).round();
  }

  /// Seul un silence jamais fini va jusqu'au bout du fichier.
  static int _trailingMs(List<Silence> silences, int windowMs) {
    if (silences.isEmpty || silences.last.end != null) return 0;
    final int ms = (windowMs - silences.last.start * 1000).round();
    return ms > 0 ? ms : 0;
  }
}
