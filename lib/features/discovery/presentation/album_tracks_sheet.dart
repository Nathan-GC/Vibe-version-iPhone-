import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/shared/widgets/add_to_playlist_sheet.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/online_track_row.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/database/app_database.dart';
import '../data/artist_providers.dart';
import '../domain/album_group.dart';
import 'catalog_error.dart';
import 'online_track_actions.dart';

/// Morceaux d'un album de la discographie en ligne (tap sur une vignette
/// d'album, Profil Artiste). L'app étant locale-first, il n'existe pas de
/// mécanisme légal pour télécharger le morceau complet depuis iTunes — cette
/// vue permet d'écouter un extrait 30s et d'ajouter à une playlist les
/// morceaux déjà présents dans la bibliothèque locale (voir
/// online_track_actions.dart), pas d'"importer" l'album au sens strict.
class AlbumTracksSheet extends ConsumerWidget {
  const AlbumTracksSheet({super.key, required this.album, this.scrollController});

  final AlbumGroup album;

  /// Celui de la feuille : faire défiler la liste l'agrandit.
  final ScrollController? scrollController;

  static Future<void> show(BuildContext context, AlbumGroup album) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // iOS : tirée à pleine hauteur, la feuille passerait sous l'encoche/la
      // Dynamic Island — bornée à la zone sûre (Android : inchangé).
      useSafeArea: AppPlatform.isIOS,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, scrollController) => AlbumTracksSheet(album: album, scrollController: scrollController),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int? collectionId = album.collectionId;
    final Color accent = Theme.of(context).colorScheme.primary;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                if (album.artworkUrl != null) ...[
                  TrackCover.online(url: album.artworkUrl),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        album.album,
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: accent),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (album.releaseYear > 0)
                        Text('${album.releaseYear}', style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: collectionId == null
                ? const StateMessage(message: 'Cet album est incomplet dans le catalogue en ligne.')
                : Consumer(
                    builder: (context, ref, _) {
                      final tracks = ref.watch(albumTracksProvider(collectionId));
                      return tracks.when(
                        skipLoadingOnRefresh: !tracks.hasError,
                        data: (data) => data.isEmpty
                            ? const StateMessage(message: 'Aucun titre trouvé pour cet album.')
                            : FastScrollbar(
                                controller: scrollController,
                                child: ListView.builder(
                                  controller: scrollController,
                                  shrinkWrap: true,
                                  itemExtent: TrackRow.extentOf(context),
                                  itemCount: data.length,
                                  itemBuilder: (context, index) => _DiscographyTrackRow(track: data[index]),
                                ),
                              ),
                        loading: () => Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(child: CircularProgressIndicator(color: accent)),
                        ),
                        error: (_, __) => CatalogError(
                          onRetry: () => ref.invalidate(albumTracksProvider(collectionId)),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Titre de la discographie en ligne : le bouton "+" ne s'affiche que si le
/// morceau est déjà présent dans la bibliothèque locale — l'app est
/// locale-first et ne peut télécharger que 30s d'extrait, ajouter un titre
/// non possédé à une playlist n'aurait donc aucun sens.
class _DiscographyTrackRow extends ConsumerWidget {
  const _DiscographyTrackRow({required this.track});

  final OnlineTrackResult track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Track? local = ref.watch(localTrackMatchProvider((title: track.title, artist: track.artist))).value;
    return OnlineTrackRow(
      track: track,
      onAdd: local == null ? null : () => AddToPlaylistSheet.show(context, local.id),
    );
  }
}
