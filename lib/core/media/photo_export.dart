/// Lecture d'une photo à la taille utile, et enregistrement de la zone gardée.
library;

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';

import '../audio_analysis/ffmpeg_statistics.dart';
import 'crop_geometry.dart';

/// Grand côté de l'aperçu de la page « Recadrer ».
const int _previewSide = 2048;

/// Grand côté au-delà duquel une photo n'est jamais décodée : 200 Mpx ne
/// tiennent pas en mémoire.
const int _decodeSide = 4096;

/// Une photo ouverte pour être recadrée. À libérer avec [dispose].
class OpenedPhoto {
  OpenedPhoto._(this.path, this.preview, this.size);

  final String path;

  /// Décodée à 2 048 px au plus sur le grand côté.
  final ui.Image preview;

  /// Pixels de l'original, dans le sens où on la voit : le décodeur de Flutter
  /// applique déjà l'orientation EXIF.
  final ui.Size size;

  void dispose() => preview.dispose();
}

/// Lève une exception si le fichier est absent ou illisible.
Future<OpenedPhoto> openPhoto(String path) async {
  late ui.Size size;
  final ui.Image preview = await _decode(path, (width, height) {
    size = ui.Size(width.toDouble(), height.toDouble());
    return _scaled(size, _previewSide / size.longestSide);
  });
  return OpenedPhoto._(path, preview, size);
}

/// La taille de décodage à l'échelle [scale], jamais au-delà de l'original. Un
/// seul côté donné : l'autre suit, sans déformer.
ui.TargetImageSize _scaled(ui.Size size, double scale) {
  if (scale >= 1) return const ui.TargetImageSize();
  final int side = math.max(1, (size.longestSide * scale).ceil());
  return size.width >= size.height ? ui.TargetImageSize(width: side) : ui.TargetImageSize(height: side);
}

Future<ui.Image> _decode(String path, ui.TargetImageSizeCallback target) async {
  // Le tampon est libéré par `instantiateImageCodecWithSize`.
  final ui.Codec codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromFilePath(path),
    getTargetSize: target,
  );
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

/// Écrit des pixels RGBA en JPEG ; remplaçable en test, où FFmpeg n'existe pas.
typedef JpegWriter = Future<void> Function(Uint8List rgba, int width, int height, String path);

/// Enregistre en JPEG la zone [crop] de [photo], à la taille de [target] au plus.
Future<void> exportPhoto(
  OpenedPhoto photo, {
  required ui.Rect crop,
  required ui.Size target,
  required String output,
  JpegWriter write = writeJpeg,
}) async {
  // La sortie se calcule sur ce qui sera réellement décodé : au-delà de la
  // limite, elle rétrécit plutôt que d'étirer des pixels.
  final double limit = math.min(1, _decodeSide / photo.size.longestSide);
  final ui.Size size = exportSize(media: photo.size * limit, crop: crop, target: target);
  // Juste assez grand pour que la zone gardée ait les pixels de la sortie.
  final double scale = math.min(
    limit,
    math.max(size.width / (crop.width * photo.size.width), size.height / (crop.height * photo.size.height)),
  );

  final ui.Image image = await _decode(photo.path, (_, __) => _scaled(photo.size, scale));
  ui.Picture? picture;
  ui.Image? result;
  try {
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      // Le JPEG n'a pas de transparence : sans fond, un PNG détouré virait au noir.
      ..drawColor(const ui.Color(0xFFFFFFFF), ui.BlendMode.src)
      ..drawImageRect(
        image,
        ui.Rect.fromLTRB(
          crop.left * image.width,
          crop.top * image.height,
          crop.right * image.width,
          crop.bottom * image.height,
        ),
        ui.Offset.zero & size,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    picture = recorder.endRecording();
    result = await picture.toImage(size.width.toInt(), size.height.toInt());
    final ByteData data = (await result.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!;
    await write(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      size.width.toInt(),
      size.height.toInt(),
      output,
    );
  } finally {
    image.dispose();
    picture?.dispose();
    result?.dispose();
  }
}

/// Encode avec le FFmpeg déjà embarqué : `dart:ui` n'écrit que du PNG, cinq à dix
/// fois plus lourd pour une photo. Ce JPEG neuf n'emporte ni le lieu de la prise
/// de vue ni l'appareil de la photo d'origine.
Future<void> writeJpeg(Uint8List rgba, int width, int height, String path) async {
  final File raw = File('$path.rgba');
  final File output = File(path);
  try {
    await raw.writeAsBytes(rgba);
    await ensureFfmpegStatisticsDisabled();
    final session = await FFmpegKit.executeWithArguments([
      '-y',
      '-f',
      'rawvideo',
      '-pixel_format',
      'rgba',
      '-video_size',
      '${width}x$height',
      '-i',
      raw.path,
      '-frames:v',
      '1',
      '-c:v',
      'mjpeg',
      '-pix_fmt',
      'yuvj444p',
      '-q:v',
      '2',
      path,
    ]);
    if (!ReturnCode.isSuccess(await session.getReturnCode()) || !await output.exists() || await output.length() == 0) {
      throw FileSystemException('JPEG non écrit par FFmpeg', path);
    }
  } catch (_) {
    await _deleteQuietly(output);
    rethrow;
  } finally {
    await _deleteQuietly(raw);
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } on FileSystemException {
    // Verrouillé ou déjà parti : sans conséquence.
  }
}
