import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/shared/text/french_count.dart';
import '../../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../../core/shared/widgets/track_cover.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../discovery/data/artist_providers.dart';
import '../../../discovery/data/artist_repository.dart';
import '../../../discovery/domain/artist_filter.dart';
import '../../../discovery/domain/artist_sort.dart';
import '../../../discovery/presentation/artist_candidate_list.dart';
import '../../data/playlist_providers.dart';
import '../../data/playlist_track_repository.dart';

/// Feuille "Ajouter par artiste" de l'éditeur de playlist (Feuille de route
/// pt.9) : sélectionner un artiste de la bibliothèque ajoute d'un coup toutes
/// ses musiques déjà téléchargées, triées par ordre chronologique de sortie
/// (le plus ancien en premier — lecture "dans l'ordre" de la discographie de
/// l'artiste, pas l'ordre inverse utilisé par le Profil Artiste pour mettre
/// les nouveautés en avant). Sans recherche, seuls les artistes ayant au moins
/// [kMinTracksForArtistSuggestion] titres dont un absent de la playlist sont
/// listés ; une recherche montre tous les noms correspondants.
class AddByArtistSheet extends ConsumerWidget {
  const AddByArtistSheet({super.key, required this.playlistId});

  final String playlistId;

  static Future<void> show(BuildContext context, String playlistId) {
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
        builder: (context, _) => AddByArtistSheet(playlistId: playlistId),
      ),
    );
  }

  /// Récupère les morceaux de l'artiste en appelant directement
  /// [ArtistRepository] plutôt que `ref.read(artistTracksProvider(...).future)`
  /// : bug réel reproduit avec cette dernière approche — le `Future` ne se
  /// résolvait jamais (observé en conditions réelles : `_addArtist` restait
  /// bloqué indéfiniment sur cet `await`, empêchant tout ajout). L'appel
  /// direct au repository (déjà utilisé ailleurs dans l'app) contourne le
  /// souci sans en changer le comportement fonctionnel.
  Future<void> _addArtist(BuildContext context, WidgetRef ref, String artistName) async {
    // Un second appui pendant la fermeture fermerait la page du dessous.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final ArtistRepository artists = ref.read(artistRepositoryProvider);
    final PlaylistTrackRepository playlistTracks = ref.read(playlistTrackRepositoryProvider);
    // Fermée avant d'écrire : balayée pendant l'écriture, puis fermée par le code, elle emportait la page du dessous.
    Navigator.of(context).pop();

    String message;
    try {
      final List<Track> tracks =
          await artists.watchArtistTracks(artistName, filter: ArtistFilter.all, sort: ArtistSort.chronological).first;
      // `ArtistSort.chronological` trie du plus récent au plus ancien (voir
      // DriftArtistRepository, pensé pour le Profil Artiste) — on veut ici
      // l'inverse : la discographie dans son ordre de parution.
      final int added = await playlistTracks.addTracks(playlistId, [for (final Track t in tracks.reversed) t.id]);
      message = added == 0
          ? 'Tous les titres de $artistName sont déjà dans la playlist.'
          : '$artistName : ${countOf(added, 'titre ajouté')}.';
    } on Object catch (error, stack) {
      recordError('Playlist', error, stack);
      message = 'Ajout impossible, réessaie.';
    }
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ArtistCandidateList(
      title: const Text('Ajouter par artiste', style: TextStyle(fontWeight: FontWeight.bold)),
      candidates: ref.watch(artistsForPlaylistProvider(playlistId)),
      suggestable: (candidate) => candidate.totalTracks >= kMinTracksForArtistSuggestion && candidate.missingTracks > 0,
      noSuggestionLabel: 'Rien à ajouter pour tes artistes de $kMinTracksForArtistSuggestion titres ou plus. '
          'Pour un autre, tape son nom.',
      itemBuilder: (context, candidate) {
        final String artistName = candidate.artistName;
        final bool allAdded = candidate.missingTracks == 0;
        return ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: FastScrollbar.gutter),
          leading: TrackCover(path: candidate.coverArtPath),
          title: Text(artistName),
          subtitle: Text(
            allAdded ? 'Déjà dans la playlist' : '${countOf(candidate.missingTracks, 'titre')} à ajouter',
            style: allAdded ? TextStyle(color: Theme.of(context).disabledColor) : null,
          ),
          onTap: () => _addArtist(context, ref, artistName),
        );
      },
    );
  }
}
