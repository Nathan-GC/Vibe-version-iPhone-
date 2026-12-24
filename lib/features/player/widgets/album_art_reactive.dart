import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/local_cover_image.dart';

/// Cover art : s'agrandit avec drop-shadow au Play, rétrécit de 5% au Pause.
/// `imagePath` est double-usage (voir Tracks.coverArtPath) : chemin fichier
/// local extrait des tags ID3, ou URL HD renvoyée par l'enrichissement iTunes.
///
/// Stabilité d'affichage (bug QA "pochette qui clignote") :
///  - l'[ImageProvider] est mis en cache dans le `State` et n'est recréé que
///    si le chemin change réellement — jamais sur un simple rebuild lié au
///    PlayerState (play/pause, position, boutons) ;
///  - `gaplessPlayback` garde l'image précédente affichée pendant le
///    décodage d'une nouvelle, au lieu d'un cadre vide intermédiaire ;
///  - l'image elle-même vit dans un `RepaintBoundary` : l'animation d'échelle
///    ou d'ombre au play/pause ne la repeint pas ;
///  - décodée à sa taille affichée (Lot 1.1), pas à celle du fichier : une
///    pochette HD (1000 px via iTunes, jusqu'à 3000 px intégrée au fichier)
///    pèse 4 à 36 Mo décodée, pour quelques centaines de dp à l'écran.
class AlbumArtReactive extends StatefulWidget {
  const AlbumArtReactive({
    super.key,
    required this.imagePath,
    required this.size,
    this.isPlaying = false,
    this.semanticLabel,
  });

  final String? imagePath;

  /// Côté du carré, en dp (voir `playerCoverSize`).
  final double size;

  /// Lu par les lecteurs d'écran (TalkBack), ex. « Pochette de Halo ».
  final String? semanticLabel;
  final bool isPlaying;

  @override
  State<AlbumArtReactive> createState() => _AlbumArtReactiveState();
}

class _AlbumArtReactiveState extends State<AlbumArtReactive> {
  String? _cachedPath;
  int? _cachedWidth;
  ImageProvider? _cachedImage;

  ImageProvider? _imageFor(String? path, int decodeWidth) {
    if (path == _cachedPath && decodeWidth == _cachedWidth) return _cachedImage;
    _cachedPath = path;
    _cachedWidth = decodeWidth;
    final ImageProvider? local = path == null ? null : localCoverImage(path);
    _cachedImage = local == null ? null : ResizeImage.resizeIfNeeded(decodeWidth, null, local);
    return _cachedImage;
  }

  @override
  Widget build(BuildContext context) {
    final ImageProvider? image =
        _imageFor(widget.imagePath, (widget.size * MediaQuery.devicePixelRatioOf(context)).round());
    final bool isPlaying = widget.isPlaying;
    final ColorScheme colors = Theme.of(context).colorScheme;
    // Pas de pochette, ou échec de chargement (hors-ligne, fichier absent) :
    // nommé pour TalkBack plutôt qu'un élément muet.
    final Widget placeholder = Icon(
      Icons.music_note,
      size: 96,
      color: colors.onSurfaceVariant,
      semanticLabel: 'Pochette indisponible',
    );

    return AnimatedScale(
      scale: isPlaying ? 1.0 : 0.95,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      child: DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: isPlaying
              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 24, offset: const Offset(0, 12))]
              : [],
          borderRadius: BorderRadius.circular(16),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: RepaintBoundary(
            child: Container(
              width: widget.size,
              height: widget.size,
              color: colors.surfaceContainerHighest,
              child: image == null
                  ? placeholder
                  : Image(
                      image: image,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      semanticLabel: widget.semanticLabel,
                      errorBuilder: (context, error, stackTrace) => placeholder,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
