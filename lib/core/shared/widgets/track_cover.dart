import 'package:material_ui/material_ui.dart';

import '../../networking/metadata_api_client/itunes_artwork.dart';
import 'local_cover_image.dart';

/// Pochette carrée d'un titre. Décorative : le titre est lu à côté.
class TrackCover extends StatelessWidget {
  const TrackCover({super.key, required this.path, this.size = 48}) : _online = false;

  /// Pochette d'un titre trouvé en ligne, chargée depuis Internet.
  const TrackCover.online({super.key, required String? url, this.size = 48})
      : path = url ?? '',
        _online = true;

  final String path;
  final bool _online;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Widget placeholder = ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(child: Icon(Icons.music_note, size: size / 2, color: scheme.onSurfaceVariant)),
    );
    // Seule la hauteur est contrainte : une miniature 16:9 recadrée en `cover`
    // deviendrait floue avec une largeur de décodage réduite.
    final int decodeHeight = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final ImageProvider? image = _online
        ? (path.isEmpty ? null : NetworkImage(ItunesArtwork.forPixels(path, decodeHeight)))
        : localCoverImage(path);

    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: const BorderRadius.all(Radius.circular(4)),
        child: SizedBox.square(
          dimension: size,
          child: image == null
              ? placeholder
              : Image(
                  image: ResizeImage.resizeIfNeeded(null, decodeHeight, image),
                  fit: BoxFit.cover,
                  // Repli aussi pendant le décodage : jamais de case vide.
                  frameBuilder: (context, child, frame, wasSynchronous) =>
                      frame == null && !wasSynchronous ? placeholder : SizedBox.expand(child: child),
                  errorBuilder: (context, error, stackTrace) => placeholder,
                ),
        ),
      ),
    );
  }
}
