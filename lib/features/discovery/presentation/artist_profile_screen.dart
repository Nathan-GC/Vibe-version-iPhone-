import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio_engine/player_controller.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart' show songTitleKey;
import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/networking/metadata_api_client/track_match_confidence.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/mini_player.dart';
import '../../../core/shared/widgets/online_track_row.dart';
import '../../../core/shared/widgets/skeleton_loader.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/storage/database/app_database.dart';
import '../../carousels/data/artist_playlist_providers.dart';
import '../../carousels/data/artist_playlist_repository.dart';
import '../../playlists/data/playlist_providers.dart';
import '../../playlists/data/playlist_repository.dart';
import '../data/artist_providers.dart';
import '../domain/album_group.dart';
import '../domain/artist_filter.dart';
import '../domain/artist_metadata.dart';
import '../domain/artist_sort.dart';
import 'album_tracks_sheet.dart';
import 'catalog_error.dart';
import 'owned_track_row.dart';

/// Tab 1 : profil d'un artiste — agrège tous les morceaux où il est crédité
/// (y compris en featuring), avec filtres/tri et shimmer de chargement.
class ArtistProfileScreen extends StatelessWidget {
  const ArtistProfileScreen({super.key, required this.artistName});

  final String artistName;

  /// Seule façon d'écrire l'adresse de la fiche : un « / », « ? », « # » ou
  /// « % » dans un nom la casserait (P12).
  static String locationFor(String artistName) => '/discovery/artist/${Uri.encodeComponent(artistName)}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(artistName)),
      body: ArtistProfileView(artistName: artistName),
      bottomNavigationBar: const MiniPlayer(),
    );
  }
}

const EdgeInsets _inset = EdgeInsets.symmetric(horizontal: 16);

/// Contenu de la fiche artiste, sans `Scaffold` : sert aussi à la page
/// « Artiste » d'une playlist d'artiste.
class ArtistProfileView extends ConsumerStatefulWidget {
  const ArtistProfileView({super.key, required this.artistName});

  final String artistName;

  @override
  ConsumerState<ArtistProfileView> createState() => _ArtistProfileViewState();
}

class _ArtistProfileViewState extends ConsumerState<ArtistProfileView> {
  ArtistFilter _filter = ArtistFilter.all;
  ArtistSort _sort = ArtistSort.chronological;
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// Lecture entière d'un titre possédé, dans la playlist de l'artiste (sa Vibe,
  /// ses titres masqués). [order] : la liste affichée, sinon l'ordre de la
  /// playlist. Un titre masqué touché ici est lu quand même, en premier.
  Future<void> _play(Track track, {List<Track>? order}) async {
    final ArtistPlaylistRepository artists = ref.read(artistPlaylistRepositoryProvider);
    final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
    final PlayerController player = ref.read(playerControllerProvider.notifier);
    final Playlist playlist = await artists.ensure(widget.artistName);
    final List<Track> playable = await playlists.fetchOrderedTracks(playlist.id);
    final Set<String> playableIds = {for (final Track t in playable) t.id};
    final List<Track> queue = order?.where((t) => playableIds.contains(t.id)).toList() ?? playable;
    int index = queue.indexWhere((t) => t.id == track.id);
    if (index < 0) {
      queue.insert(0, track);
      index = 0;
    }
    await player.playPlaylist(playlist.id, queue, startIndex: index);
  }

  void _retryCatalog() {
    ref.invalidate(artistTopTracksProvider(widget.artistName));
    ref.invalidate(artistDiscographyProvider(widget.artistName));
    ref.invalidate(artistMetadataProvider(widget.artistName));
  }

  Widget _row(Track track, {List<Track>? order}) =>
      OwnedTrackRow(track: track, onTap: () => _play(track, order: order));

  List<Widget> _libraryRows(List<Track> tracks) {
    if (_filter != ArtistFilter.albums) {
      if (tracks.isEmpty) return const [Padding(padding: _inset, child: Text('Aucun morceau.'))];
      return [for (final Track track in tracks) _row(track, order: tracks)];
    }
    final List<AlbumGroup> groups = groupTracksByAlbum(tracks);
    if (groups.isEmpty) return const [Padding(padding: _inset, child: Text('Aucun album.'))];
    // L'ordre affiché est celui des albums, pas celui de la liste reçue.
    final List<Track> shown = [for (final AlbumGroup group in groups) ...group.tracks];
    return [
      for (final AlbumGroup group in groups) ...[
        Padding(
          padding: _inset,
          child: Text(
            group.releaseYear > 0 ? '${group.album} (${group.releaseYear})' : group.album,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final Track track in group.tracks) _row(track, order: shown),
        const SizedBox(height: 16),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<ArtistMetadata?> metadata = ref.watch(artistMetadataProvider(widget.artistName));
    final AsyncValue<List<OnlineTrackResult>> topTracks = ref.watch(artistTopTracksProvider(widget.artistName));
    final AsyncValue<List<AlbumGroup>> albums = ref.watch(artistDiscographyProvider(widget.artistName));
    // Hors ligne : une phrase, plutôt que trois rubriques qui disparaissent.
    final bool noAnswer = [topTracks, albums].every((section) => section.hasError && !section.isLoading);
    final AsyncValue<List<Track>> tracks = ref.watch(
      artistTracksProvider((artistName: widget.artistName, filter: _filter, sort: _sort)),
    );
    // Tous les titres possédés, quels que soient le filtre et le tri choisis :
    // ils servent à les reconnaître parmi les plus connus.
    final AsyncValue<List<Track>> owned = ref.watch(
      artistTracksProvider((artistName: widget.artistName, filter: ArtistFilter.all, sort: ArtistSort.chronological)),
    );

    return FastScrollbar(
      controller: _scrollController,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          if (noAnswer)
            CatalogError(onRetry: _retryCatalog)
          else ...[
            Padding(padding: _inset, child: _ArtistHeader(metadata: metadata)),
            const SizedBox(height: 20),
            _TopTracksSection(topTracks: topTracks, owned: owned.value ?? const [], ownedRow: _row),
            const SizedBox(height: 20),
            Padding(padding: _inset, child: _DiscographySection(albums: albums)),
            const SizedBox(height: 20),
          ],
          Padding(
            padding: _inset,
            child: Text('Dans ta bibliothèque', style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: _inset,
            child: _FilterChips(selected: _filter, onChanged: (f) => setState(() => _filter = f)),
          ),
          const SizedBox(height: 12),
          Padding(padding: _inset, child: _SortDropdown(selected: _sort, onChanged: (s) => setState(() => _sort = s))),
          const SizedBox(height: 16),
          ...tracks.when(
            data: _libraryRows,
            loading: () => [for (int i = 0; i < 6; i++) const Padding(padding: _inset, child: SkeletonLoader())],
            error: (error, _) => [Padding(padding: _inset, child: Text('Erreur de chargement : $error'))],
          ),
        ],
      ),
    );
  }
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({required this.metadata});

  final AsyncValue<ArtistMetadata?> metadata;

  @override
  Widget build(BuildContext context) {
    return metadata.when(
      data: (data) {
        if (data == null) return const SizedBox.shrink();
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (data.artworkUrl != null) ...[
              TrackCover.online(url: data.artworkUrl, size: 64),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (data.genre != null) Chip(label: Text(data.genre!)),
                  if (data.label != null)
                    Text(
                      data.label!,
                      style: Theme.of(context).textTheme.bodySmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        );
      },
      loading: () => const SkeletonLoader(height: 64),
      error: (_, __) => const SizedBox.shrink(),
    );
  }
}

/// « Titres les plus connus » : les premiers titres iTunes de l'artiste, dans
/// cet ordre. Un titre possédé se lit en entier ; les autres, en extrait.
class _TopTracksSection extends StatelessWidget {
  const _TopTracksSection({required this.topTracks, required this.owned, required this.ownedRow});

  final AsyncValue<List<OnlineTrackResult>> topTracks;
  final List<Track> owned;
  final Widget Function(Track track) ownedRow;

  /// Même titre sans mention d'édition ni invité, et même version : « Under
  /// Pressure (feat. David Bowie) » est « Under Pressure », un live non.
  Track? _ownedVersionOf(OnlineTrackResult online) {
    final String key = songTitleKey(online.title);
    for (final Track track in owned) {
      if (songTitleKey(track.title) == key && TrackMatchConfidence.sameVersionKeywords(track.title, online.title)) {
        return track;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final Color accent = Theme.of(context).colorScheme.primary;

    return topTracks.when(
      skipLoadingOnRefresh: !topTracks.hasError,
      data: (data) {
        if (data.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: _inset,
              child: Text(
                'Titres les plus connus',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(color: accent),
              ),
            ),
            const SizedBox(height: 8),
            for (final OnlineTrackResult online in data)
              switch (_ownedVersionOf(online)) {
                final Track local => ownedRow(local),
                null => OnlineTrackRow(track: online),
              },
          ],
        );
      },
      loading: () => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: LinearProgressIndicator(color: accent),
      ),
      // Discret : cette section est un bonus de découverte, pas une donnée
      // essentielle — inutile d'alarmer l'utilisateur si iTunes est indisponible.
      error: (_, __) => const SizedBox.shrink(),
    );
  }
}

/// "Discographie & Albums" — carrousel horizontal des albums officiels de
/// l'artiste (iTunes), au tap ouvre [AlbumTracksSheet].
class _DiscographySection extends StatelessWidget {
  const _DiscographySection({required this.albums});

  final AsyncValue<List<AlbumGroup>> albums;

  @override
  Widget build(BuildContext context) {
    final Color accent = Theme.of(context).colorScheme.primary;

    return albums.when(
      skipLoadingOnRefresh: !albums.hasError,
      data: (data) {
        if (data.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Discographie', style: Theme.of(context).textTheme.titleMedium?.copyWith(color: accent)),
            const SizedBox(height: 8),
            SizedBox(
              // Suit la taille du texte : en dur, les légendes débordaient.
              height: 146 + MediaQuery.textScalerOf(context).scale(44),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: data.length,
                separatorBuilder: (context, index) => const SizedBox(width: 12),
                itemBuilder: (context, index) => _AlbumTile(album: data[index]),
              ),
            ),
          ],
        );
      },
      loading: () => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(color: accent),
      ),
      error: (_, __) => const SizedBox.shrink(),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({required this.album});

  final AlbumGroup album;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 140,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => AlbumTracksSheet.show(context, album),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TrackCover.online(url: album.artworkUrl, size: 140),
            const SizedBox(height: 6),
            Text(album.album,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyMedium),
            Text(
              [if (album.releaseYear > 0) '${album.releaseYear}', if (album.label != null) album.label!].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.selected, required this.onChanged});

  final ArtistFilter selected;
  final ValueChanged<ArtistFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: ArtistFilter.values
          .map((filter) => ChoiceChip(
                label: Text(filter.label),
                selected: filter == selected,
                onSelected: (_) => onChanged(filter),
              ))
          .toList(),
    );
  }
}

class _SortDropdown extends StatelessWidget {
  const _SortDropdown({required this.selected, required this.onChanged});

  final ArtistSort selected;
  final ValueChanged<ArtistSort> onChanged;

  @override
  Widget build(BuildContext context) {
    // Passe à la ligne en grand texte.
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('Trier par : '),
        // Large comme son plus long choix, sans dépasser l'écran en grand texte.
        IntrinsicWidth(
          child: DropdownButton<ArtistSort>(
            isExpanded: true,
            itemHeight: null,
            value: selected,
            items: ArtistSort.values.map((sort) => DropdownMenuItem(value: sort, child: Text(sort.label))).toList(),
            onChanged: (value) {
              if (value != null) onChanged(value);
            },
          ),
        ),
      ],
    );
  }
}
