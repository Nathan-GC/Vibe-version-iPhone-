import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/identity/track_match_key.dart' show foldDiacritics;
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/metadata_extractor/artist_name_normalizer.dart';
import '../../discovery/data/artist_providers.dart';
import '../../discovery/domain/playlist_artist_candidate.dart';
import '../../discovery/presentation/artist_candidate_list.dart';
import '../data/artist_playlist_providers.dart';
import '../data/artist_playlist_repository.dart';
import '../data/carousel_providers.dart';
import '../data/carousel_repository.dart';

/// Le « + » d'un carrousel d'artistes : chaque artiste se coche ou se décoche,
/// la feuille reste ouverte.
Future<void> showArtistPickerSheet(BuildContext context, Carousel carousel) {
  return showModalBottomSheet<void>(
    context: context,
    // Mêmes raisons que la feuille des playlists : au-dessus des onglets.
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _ArtistPickerSheet(carousel: carousel),
  );
}

class _ArtistPickerSheet extends ConsumerStatefulWidget {
  const _ArtistPickerSheet({required this.carousel});

  final Carousel carousel;

  @override
  ConsumerState<_ArtistPickerSheet> createState() => _ArtistPickerSheetState();
}

class _ArtistPickerSheetState extends ConsumerState<_ArtistPickerSheet> {
  /// Clés des artistes en cours d'ajout : cochés tout de suite, et jusqu'à ce
  /// que la base les montre.
  final Set<String> _adding = {};

  /// Artistes rangés ici depuis l'ouverture : proposés même avec un seul titre,
  /// et encore après avoir été décochés (la ligne ne disparaît pas sous le doigt).
  final Set<String> _listed = {};

  Future<void> _add(String artistName, String key) async {
    if (_adding.contains(key)) return;
    // Lus avant d'attendre : la feuille peut se fermer pendant l'ajout.
    final ArtistPlaylistRepository artists = ref.read(artistPlaylistRepositoryProvider);
    final CarouselRepository carousels = ref.read(carouselRepositoryProvider);
    setState(() => _adding.add(key));
    try {
      final Playlist playlist = await artists.ensure(artistName);
      await carousels.add(widget.carousel.id, playlist.id);
      // En arrière-plan : les dates ne servent qu'à l'ordre, un échec ne se signale pas.
      artists.loadReleaseDates(playlist.id).ignore();
    } catch (_) {
      if (mounted) setState(() => _adding.remove(key));
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final String id = widget.carousel.id;
    final List<Playlist>? inCarousel = ref.watch(carouselPlaylistsProvider(id)).value;
    final Map<String, String> playlistIdByKey = {
      for (final Playlist p in inCarousel ?? [])
        if (p.artistKey case final String key) key: p.id,
    };
    _adding.removeAll(playlistIdByKey.keys);
    _listed.addAll(playlistIdByKey.keys);
    final AsyncValue<List<PlaylistArtistCandidate>> candidates = ref.watch(artistsForPlaylistProvider(null)).whenData(
          // Sans les accents, sinon « Éloïse » se range après « Zazie ».
          (all) => [...all]..sort((a, b) => foldDiacritics(a.artistName).compareTo(foldDiacritics(b.artistName))),
        );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      // Hauteur fixe : la feuille ne rétrécit pas à chaque lettre.
      child: FractionallySizedBox(
        heightFactor: 0.9,
        child: ArtistCandidateList(
          title: Semantics(
            header: true,
            child: Text(
              'Ajouter à « ${widget.carousel.title} »',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          candidates: candidates,
          suggestable: (candidate) =>
              candidate.totalTracks >= kMinTracksForArtistSuggestion ||
              _listed.contains(ArtistNameNormalizer.normalizeForGrouping(candidate.artistName)),
          noSuggestionLabel: 'Aucun artiste avec $kMinTracksForArtistSuggestion titres ou plus : tape un nom.',
          itemBuilder: (context, candidate) {
            final String key = ArtistNameNormalizer.normalizeForGrouping(candidate.artistName);
            final String? playlistId = playlistIdByKey[key];
            final int count = candidate.totalTracks;
            return CheckboxListTile(
              key: ValueKey(key),
              value: playlistId != null || _adding.contains(key),
              onChanged: inCarousel == null
                  ? null
                  : (_) => playlistId == null
                      ? _add(candidate.artistName, key)
                      : ref.read(carouselRepositoryProvider).remove(id, playlistId),
              contentPadding: const EdgeInsets.only(left: 16, right: FastScrollbar.gutter),
              secondary: const CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text(candidate.artistName, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('$count titre${count > 1 ? 's' : ''}'),
            );
          },
        ),
      ),
    );
  }
}
