import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../storage/storage_manager/storage_manager_service.dart';
import 'crop_geometry.dart';
import 'open_then_crop.dart';
import 'photo_crop_screen.dart';
import 'photo_export.dart';

/// À quoi servira la photo : la forme et la taille du cadre en dépendent.
enum PhotoUse { background, cover }

/// Fait choisir une photo dans la galerie (ou reprend [current], un fond déjà en
/// place, jamais supprimé ici), la fait recadrer, et rend le chemin d'un JPEG
/// neuf dans le cache de l'app. Null si on renonce ; une photo illisible lève.
Future<String?> pickPhoto(NavigatorState navigator, PhotoUse use, {String? current}) async {
  // Sans `imageQuality`, l'original arrive intact. Sans les métadonnées
  // complètes, l'iPhone ne demande pas l'accès à toute la photothèque.
  final String? path =
      current ?? (await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false))?.path;
  if (path == null) return null;
  try {
    return await openThenCrop<OpenedPhoto>(
      navigator,
      open: () => openPhoto(path),
      discard: (photo) => photo.dispose(),
      builder: (context, photo) => PhotoCropScreen(
        photo: photo,
        target: use == PhotoUse.cover ? const Size.square(1200) : screenTarget(context),
        errorPlace: use == PhotoUse.cover ? 'Pochette' : 'Vibe',
      ),
    );
  } finally {
    // La copie laissée par le sélecteur dans le cache ne sert plus.
    if (current == null) await StorageManagerService.discardCachedFile(File(path));
  }
}
