import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';

import '../shared/awake_timeout.dart';
import 'ffmpeg_statistics.dart';

/// Ce qu'on laisse à FFmpeg ou à FFprobe pour un fichier : bien plus que la
/// seconde ou deux qu'il leur faut d'ordinaire.
const Duration ffmpegLimit = Duration(seconds: 30);

/// Lance FFmpeg et dit s'il a réussi.
///
/// Passé [limit], cette séance (et elle seule) est annulée et une
/// [TimeoutException] est levée : un FFmpeg qui ne rendait jamais la main
/// laissait « Import 0 / 1... » affiché sans fin, boutons bloqués.
Future<bool> executeFfmpeg(List<String> arguments, {Duration limit = ffmpegLimit}) async {
  await ensureFfmpegStatisticsDisabled();
  final FFmpegSession session = await FFmpegSession.create(arguments);
  try {
    await FFmpegKitConfig.ffmpegExecute(session).timeoutAwake(limit);
  } on TimeoutException {
    FFmpegKit.cancel(session.getSessionId()).ignore();
    rethrow;
  }
  return ReturnCode.isSuccess(await session.getReturnCode());
}
