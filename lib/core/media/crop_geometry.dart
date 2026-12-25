/// Géométrie du recadrage : la zone gardée d'une image ou d'une vidéo, en
/// coordonnées de 0 à 1, et la taille du fichier qui en sort.
library;

import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:material_ui/material_ui.dart';

/// La plus grande zone au rapport [aspectRatio] (largeur / hauteur), centrée dans
/// [media].
Rect centeredCrop(Size media, double aspectRatio) {
  final double relative = aspectRatio / media.aspectRatio;
  final double width = math.min(1, relative);
  final double height = math.min(1, 1 / relative);
  return Rect.fromLTWH((1 - width) / 2, (1 - height) / 2, width, height);
}

/// La taille de sortie : celle de [target], sans jamais dépasser les pixels
/// gardés (un agrandissement ne ferait que peser plus lourd). Côtés pairs : les
/// encodeurs vidéo et JPEG les attendent.
Size exportSize({required Size media, required Rect crop, required Size target}) {
  final double scale = [
    1.0,
    crop.width * media.width / target.width,
    crop.height * media.height / target.height,
  ].reduce(math.min);
  // La marge absorbe les arrondis : 1 199,9999 pixels en font 1 200.
  double even(double side) => math.max(2, (side * scale + 1e-6) ~/ 2 * 2).toDouble();
  return Size(even(target.width), even(target.height));
}

/// L'écran du téléphone tenu en portrait, en pixels. L'écran et non la fenêtre :
/// en écran partagé, le fond enregistré servira aussi en plein écran.
Size screenTarget(BuildContext context) {
  final FlutterView view = View.of(context);
  // Android n'annonce l'écran qu'après un changement de fenêtre (rotation, écran
  // partagé). Avant, sa taille vaut -1 × -1, et l'app occupe tout l'écran.
  final Size screen = view.display.size.width > 0 ? view.display.size : view.physicalSize;
  return Size(screen.shortestSide, screen.longestSide);
}
