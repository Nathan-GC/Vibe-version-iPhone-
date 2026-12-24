import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/theme/vibe_engine/neon/neon_analysis.dart';

/// Plus grand côté décodé de l'image "Behind the window". Au-delà, on paie la
/// mémoire GPU (2048×1536 ≈ 12 Mo) sans gain visible derrière la pluie et la
/// buée.
const int kWindowMaxDecodeSide = 2048;

/// Largeur de la miniature floue de la buée. Valeur reprise telle quelle par
/// behind_window.frag (taille d'un texel de uBackdropBlur) : les deux doivent
/// changer ensemble.
const int kWindowBlurWidth = 48;

/// Taille de décodage (largeur, hauteur) de l'image de [imageWidth]×[imageHeight]
/// pour couvrir un écran de [screenPixels] pixels physiques, comme
/// `BoxFit.cover` : proportions gardées, plus grand côté borné à [maxSide].
///
/// Une photo de 12 Mpx décodée telle quelle pèse ~48 Mo : la décoder
/// directement à cette taille divise la mémoire par 4 à 10. Jamais
/// d'agrandissement : décoder plus grand que la source n'ajoute aucun détail.
/// Écran vide (premier layout, tests) : seule la borne s'applique.
(int, int) windowDecodeSize(int imageWidth, int imageHeight, ui.Size screenPixels,
    {int maxSide = kWindowMaxDecodeSide}) {
  if (imageWidth <= 0 || imageHeight <= 0) return (1, 1);
  double scale =
      screenPixels.isEmpty ? 1 : math.max(screenPixels.width / imageWidth, screenPixels.height / imageHeight);
  scale = math.min(scale, 1);
  scale = math.min(scale, maxSide / math.max(imageWidth, imageHeight));
  return (math.max(1, (imageWidth * scale).round()), math.max(1, (imageHeight * scale).round()));
}

/// Vrai quand la taille cible [target] s'écarte nettement (plus de 20 % sur le
/// plus grand côté) de la taille [current] déjà décodée. Une rotation d'écran
/// donne souvent la même taille (borne à 2048) ou presque : on garde alors
/// l'image plutôt que de tout redécoder pour quelques pixels.
bool windowDecodeSizeChanged((int, int) current, (int, int) target) {
  final int currentSide = math.max(current.$1, current.$2);
  final int targetSide = math.max(target.$1, target.$2);
  return (targetSide - currentSide).abs() > currentSide * 0.2;
}

/// Image "Behind the window" prête à peindre : image à la taille de l'écran,
/// miniature floue (buée), lumière de ses néons et carte de leurs tubes. Tout est
/// calculé une fois par image, jamais par frame.
class WindowBackdrop {
  WindowBackdrop._({
    required this.path,
    required this.analysis,
    required this.sourceWidth,
    required this.sourceHeight,
    required List<ui.Image> images,
  }) : _images = images;

  final String path;
  final NeonAnalysis analysis;
  // Taille native du fichier : permet de recalculer la taille cible après une
  // rotation sans relire ni redécoder le fichier.
  final int sourceWidth;
  final int sourceHeight;
  final List<ui.Image> _images;

  ui.Image get image => _images[0];
  ui.Image get blur => _images[1];
  ui.Image get glow => _images[2];
  ui.Image get tubes => _images[3];

  (int, int) get decodeSize => (image.width, image.height);

  /// Autre poignée sur les mêmes images, sans copie en mémoire : elles ne sont
  /// libérées qu'avec la dernière poignée.
  WindowBackdrop clone() => WindowBackdrop._(
        path: path,
        analysis: analysis,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
        images: [for (final ui.Image image in _images) image.clone()],
      );

  void dispose() {
    for (final ui.Image image in _images) {
      image.dispose();
    }
  }
}

/// Lit et décode l'image de [path] pour un écran de [screenPixels] pixels
/// physiques. Renvoie `null` si le fichier est absent, illisible ou d'un format
/// non supporté : l'appelant garde alors l'aplat nuit, sans exception.
///
/// Un seul descripteur pour trois décodages réduits (écran, miniature de buée,
/// échantillon analysé) : le fichier n'est lu qu'une fois et l'image n'est
/// jamais décodée en pleine résolution.
Future<WindowBackdrop?> loadWindowBackdrop(String path, ui.Size screenPixels) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  final List<ui.Image> images = [];
  try {
    // Le chemin vient de la base : seule son existence est vérifiée, le
    // décodeur rejette de lui-même tout ce qui n'est pas une image.
    final File file = File(path);
    if (!await file.exists()) return null;
    buffer = await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes());
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final int sourceWidth = descriptor.width;
    final int sourceHeight = descriptor.height;
    final (int width, int height) = windowDecodeSize(sourceWidth, sourceHeight, screenPixels);
    images.add(await _decodeFrame(descriptor, width, height));
    // Hauteur omise : le décodeur garde les proportions, donc la même UV
    // `cover` que l'image écran tombe sur le même endroit de la photo.
    images.add(await _decodeFrame(descriptor, kWindowBlurWidth, null));
    final NeonAnalysis analysis = await _analyze(descriptor);
    images.add(await _imageOf(analysis.glow, analysis.width, analysis.height));
    images.add(await _imageOf(analysis.tubes, analysis.width, analysis.height));
    return WindowBackdrop._(
      path: path,
      analysis: analysis,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      images: images,
    );
  } catch (error, stack) {
    recordError('Vibe', error, stack);
    for (final ui.Image image in images) {
      image.dispose();
    }
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<ui.Image> _decodeFrame(ui.ImageDescriptor descriptor, int? width, int? height) async {
  final ui.Codec codec = await descriptor.instantiateCodec(targetWidth: width, targetHeight: height);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<ui.Image> _imageOf(Uint8List rgba, int width, int height) async {
  final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
  final ui.ImageDescriptor descriptor =
      ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
  try {
    return await _decodeFrame(descriptor, null, null);
  } finally {
    descriptor.dispose();
    buffer.dispose();
  }
}

/// L'échantillon analysé est décodé quatre fois plus grand puis réduit par
/// moyenne : réduit d'un coup, le décodeur saute des pixels, et les enseignes
/// trouvées changeaient d'une image à l'autre.
const int _kSampleScale = 4;

/// Néons de l'image, cherchés sur un petit échantillon et dans un isolate pour
/// ne jamais saccader l'affichage. Un échec ici prive seulement l'image de ses
/// néons, il ne doit pas la faire disparaître.
Future<NeonAnalysis> _analyze(ui.ImageDescriptor descriptor) async {
  try {
    // Proportions gardées, sauf pour une image démesurément haute ou large.
    final int height = (kNeonSampleWidth * descriptor.height / descriptor.width).round().clamp(16, 200);
    final ui.Image sample = await _decodeFrame(descriptor, kNeonSampleWidth * _kSampleScale, height * _kSampleScale);
    final ByteData? data;
    try {
      data = await sample.toByteData(format: ui.ImageByteFormat.rawRgba);
    } finally {
      sample.dispose();
    }
    if (data == null) return NeonAnalysis.dark;
    return await compute(_analyzeSample, (data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), height));
  } catch (error, stack) {
    recordError('Vibe', error, stack);
    return NeonAnalysis.dark;
  }
}

NeonAnalysis _analyzeSample((Uint8List, int) sample) {
  final (Uint8List large, int height) = sample;
  final Uint8List small = Uint8List(kNeonSampleWidth * height * 4);
  for (int i = 0; i < small.length; i++) {
    final int pixel = i ~/ 4;
    final int left = pixel % kNeonSampleWidth * _kSampleScale;
    final int top = pixel ~/ kNeonSampleWidth * _kSampleScale;
    int sum = 0;
    for (int y = top; y < top + _kSampleScale; y++) {
      for (int x = left; x < left + _kSampleScale; x++) {
        sum += large[(y * kNeonSampleWidth * _kSampleScale + x) * 4 + i % 4];
      }
    }
    small[i] = (sum / (_kSampleScale * _kSampleScale)).round();
  }
  return analyzeNeon(small, kNeonSampleWidth, height) ?? NeonAnalysis.dark;
}
