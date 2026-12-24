import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Image de fond personnalisée (Vibe Creator, `VibePreset.custom`) posée
/// sous [child] en semi-transparence : dans le Lecteur et sur la page Vibe.
class VibeBackgroundImage extends StatelessWidget {
  const VibeBackgroundImage({super.key, required this.backgroundImagePath, required this.child});

  final String? backgroundImagePath;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final String? path = backgroundImagePath;
    if (path == null) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        Opacity(
          opacity: 0.35,
          // `errorBuilder` : même garde que PlaylistCoverImage/AlbumArtReactive
          // — un chemin d'image de fond personnalisée supprimé/déplacé/corrompu
          // hors de l'app ne doit pas casser tout l'écran (bug réel reproduit :
          // `Image.file` sans errorBuilder fait planter le rendu du Viewport
          // parent avec "RenderViewport expected a child of type RenderSliver
          // but received a child of type RenderErrorBox").
          // Décodée à la hauteur de l'écran (Lot 1.1) plutôt qu'à celle de la
          // photo importée (12 Mpx ≈ 48 Mo décodés).
          child: Image.file(
            File(path),
            cacheHeight: (MediaQuery.sizeOf(context).longestSide * MediaQuery.devicePixelRatioOf(context)).round(),
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
          ),
        ),
        child,
      ],
    );
  }
}
