import 'dart:async';
import 'dart:ui';

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:image_picker/image_picker.dart';
import 'package:vibe_media/vibe_media.dart';

import '../audio_analysis/ffmpeg_statistics.dart';
import '../platform/app_platform.dart';

/// Adresse `content://` ou `file://` de la vidéo choisie dans la galerie, `null` si on y renonce.
Future<String?> chooseVideo() async {
  // iOS : la photothèque ne donne pas d'adresse lisible, le sélecteur copie la vidéo dans tmp/. `pickVideo` supprime cette
  // copie dès que la page « Recadrer » se ferme.
  if (AppPlatform.isIOS) {
    final XFile? picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    return picked == null ? null : Uri.file(picked.path).toString();
  }
  return VibeMedia.pickVideo();
}

/// Une vidéo de fond tourne en boucle derrière les boutons : trente secondes suffisent.
const Duration kMaxClip = Duration(seconds: 30);
const Duration kMinClip = Duration(seconds: 1);

/// La taille de l'écran, 1 080 px de large au plus : au-delà, chaque image coûte plus cher à décoder pour une différence
/// qui ne se voit pas derrière les boutons.
Size videoTarget(Size screen) => screen.width <= 1080 ? screen : screen * (1080 / screen.width);

/// 0,12 bit par pixel à 30 images par seconde, le débit que YouTube conseille en 1080p : environ 9 Mb/s plein écran, là
/// où un téléphone filme à 50 ou 100 Mb/s.
int videoBitrate(Size size) => (size.width * size.height * 30 * 0.12).round();

/// Poids attendu d'un extrait, en octets.
int clipBytes(Size size, Duration length) => videoBitrate(size) * length.inMilliseconds ~/ 8000;

/// Conversion d'une vidéo de fond. Une classe, pour la remplacer en test.
class VideoConverter {
  const VideoConverter();

  /// Écrit dans [output] l'extrait de [source] (adresse `content://` ou `file://`) entre [start] et [end], réduit à
  /// [crop] (de 0 à 1) puis à [size]. `false` : arrêtée par [cancel]. Lève une exception si le téléphone n'y arrive pas.
  Future<bool> convert({
    required String source,
    required String output,
    required Rect crop,
    required Size size,
    required Duration start,
    required Duration end,
    required void Function(double progress) onProgress,
  }) {
    if (AppPlatform.isIOS) {
      return _convertOnIphone(
        iphoneVideoArguments(source: source, output: output, crop: crop, size: size, start: start, end: end),
      );
    }
    return VibeMedia.exportVideo(
      source: source,
      output: output,
      crop: crop,
      width: size.width.round(),
      height: size.height.round(),
      start: start,
      end: end,
      bitrate: videoBitrate(size),
      onProgress: onProgress,
    );
  }

  Future<void> cancel() async {
    // Cette conversion seulement : `FFmpegKit.cancel()` sans numéro couperait aussi l'analyse des titres.
    if (AppPlatform.isIOS) return _onIphone?.cancel();
    return VibeMedia.cancelExport();
  }
}

/// La conversion en cours sur l'iPhone.
FFmpegSession? _onIphone;

/// iOS : `vibe_media` n'existe que pour Android, l'iPhone passe par le FFmpeg déjà embarqué et par l'encodeur de sa puce
/// (`h264_videotoolbox`, présent dans la variante « min » depuis la 3.5.2).
///
/// JAMAIS ESSAYÉ SUR UN IPHONE. La commande a été vérifiée sur PC avec un autre encodeur (sens de la vidéo, zone, HDR,
/// lieu de prise de vue retiré). À contrôler au premier essai :
///  - « Ton téléphone n'arrive pas à convertir cette vidéo » à chaque fois : `h264_videotoolbox` manque ou refuse la
///    taille. Afficher `session.getAllLogsAsString()` ; à défaut, `mpeg4` (toujours présent, un peu moins net).
///  - Conversion trop lente en 4K : le décodage se fait au processeur. Ajouter `-hwaccel videotoolbox` avant `-i`, ou
///    écrire la partie iOS de `packages/vibe_media` avec AVFoundation (AVAssetReader, AVMutableVideoComposition,
///    AVAssetWriter), l'équivalent de Media3 Transformer sur Android.
///  - Pas de pourcentage : les statistiques de FFmpeg sont coupées pour toute l'app (voir `ffmpeg_statistics.dart`).
Future<bool> _convertOnIphone(List<String> arguments) async {
  await ensureFfmpegStatisticsDisabled();
  final Completer<ReturnCode?> ended = Completer<ReturnCode?>();
  _onIphone = await FFmpegKit.executeWithArgumentsAsync(
    arguments,
    (session) async => ended.complete(await session.getReturnCode()),
  );
  try {
    final ReturnCode? code = await ended.future;
    if (ReturnCode.isCancel(code)) return false;
    if (!ReturnCode.isSuccess(code)) throw StateError('vidéo non convertie par FFmpeg (code ${code?.getValue()})');
    return true;
  } finally {
    _onIphone = null;
  }
}

/// FFmpeg redresse l'image avant les filtres : [crop] s'applique dans le sens où on voit la vidéo.
@visibleForTesting
List<String> iphoneVideoArguments({
  required String source,
  required String output,
  required Rect crop,
  required Size size,
  required Duration start,
  required Duration end,
}) =>
    [
      '-y',
      '-ss',
      '${start.inMilliseconds / 1000}',
      '-t',
      '${(end - start).inMilliseconds / 1000}',
      '-i',
      Uri.parse(source).toFilePath(),
      '-an',
      // Ni lieu, ni appareil, ni date dans le clip.
      '-map_metadata',
      '-1',
      '-vf',
      'crop=iw*${crop.width}:ih*${crop.height}:iw*${crop.left}:ih*${crop.top},'
          // L'iPhone filme en HDR par défaut : sans ces couleurs de sortie, le fond serait gris et délavé.
          'scale=${size.width.round()}:${size.height.round()}:flags=lanczos:'
          'out_color_matrix=bt709:out_primaries=bt709:out_transfer=bt709:out_range=tv,'
          // Trente images par seconde au plus, sans en inventer pour une vidéo qui en a moins.
          "fps='min(30,source_fps)'",
      '-c:v',
      'h264_videotoolbox',
      '-b:v',
      '${videoBitrate(size)}',
      '-pix_fmt',
      'yuv420p',
      '-movflags',
      '+faststart',
      output,
    ];
