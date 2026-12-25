import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../storage/storage_manager/storage_manager_service.dart';
import 'open_then_crop.dart';
import 'video_crop_screen.dart';
import 'video_export.dart';

/// Vidéo de fond choisie dans la galerie, puis recadrée, raccourcie et allégée : chemin d'un MP4 neuf dans le cache, ou
/// `null` si on quitte. Lève une exception si la vidéo est illisible.
///
/// [current] : vidéo déjà en place, à recadrer plutôt que d'en choisir une. Elle n'est jamais supprimée ici.
Future<String?> pickVideo(NavigatorState navigator, {String? current}) async {
  final String? source = current == null ? await chooseVideo() : Uri.file(current).toString();
  if (source == null) return null;
  try {
    return await openThenCrop<VideoPlayerController>(
      navigator,
      open: () => openPreview(source),
      discard: (preview) => preview.dispose(),
      builder: (_, preview) => VideoCropScreen(source: source, preview: preview),
    );
  } finally {
    // Là où le sélecteur copie la vidéo dans le cache (iPhone), elle ne sert plus.
    final Uri uri = Uri.parse(source);
    if (current == null && uri.isScheme('file')) await StorageManagerService.discardCachedFile(File.fromUri(uri));
  }
}

/// [source] prête à être jouée, muette. Lue là où elle est : aucune copie.
Future<VideoPlayerController> openPreview(String source) async {
  final Uri uri = Uri.parse(source);
  // `mixWithOthers` : sans lui, la musique s'arrêterait (voir VibeVideoBackground).
  final VideoPlayerOptions options = VideoPlayerOptions(mixWithOthers: true);
  final VideoPlayerController preview = uri.isScheme('content')
      ? VideoPlayerController.contentUri(uri, videoPlayerOptions: options)
      : VideoPlayerController.file(File.fromUri(uri), videoPlayerOptions: options);
  try {
    await preview.initialize();
    await preview.setVolume(0);
    if (preview.value.size.isEmpty || preview.value.duration <= Duration.zero) {
      throw const FormatException('vidéo sans image ou sans durée');
    }
  } catch (_) {
    await preview.dispose();
    rethrow;
  }
  return preview;
}
