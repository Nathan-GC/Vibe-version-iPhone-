import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/app_platform.dart';
import '../../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../discovery/data/artist_providers.dart';
import '../../../discovery/domain/artist_filter.dart';
import '../../../discovery/domain/artist_sort.dart';
import '../../../discovery/presentation/artist_candidate_list.dart';
import '../../data/playlist_providers.dart';

/// Feuille "Ajouter par artiste" de l'éditeur de playlist (Feuille de route
/// pt.9) : sélectionner un artiste de la bibliothèque ajoute d'un coup toutes
/// ses musiques déjà téléchargées, triées par ordre chronologique de sortie
/// (le plus ancien en premier — lecture "dans l'ordre" de la discographie de
/// l'artiste, pas l'ordre inverse utilisé par le Profil Artiste pour mettre
/// les nouveautés en avant). Sans recherche, seuls les artistes ayant au moins
/// [kMinTracksForArtistSuggestion] titres dont un absent de la playlist sont
/// listés ; une recherche montre tous les noms correspondants.
class AddByArtistSheet extends ConsumerStatefulWidget {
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
        builder: (context, scrollController) => AddByArtistSheet(playlistId: playlistId),
      ),
    );
  }

  @override
  ConsumerState<AddByArtistSheet> createState() => _AddByArtistSheetState();
}

class _AddByArtistSheetState extends ConsumerState<AddByArtistSheet> {
  String? _addingArtist;

  /// Récupère les morceaux de l'artiste en appelant directement
  /// [ArtistRepository] plutôt que `ref.read(artistTracksProvider(...).future)`
  /// : bug réel reproduit avec cette dernière approche — le `Future` ne se
  /// résolvait jamais (observé en conditions réelles : `_addArtist` restait
  /// bloqué indéfiniment sur cet `await`, empêchant tout ajout). L'appel
  /// direct au repository (déjà utilisé ailleurs dans l'app) contourne le
  /// souci sans en changer le comportement fonctionnel.
  Future<void> _addArtist(String artistName) async {
    setState(() => _addingArtist = artistName);

    final List<Track> tracks = await ref
        .read(artistRepositoryProvider)
        .watchArtistTracks(artistName, filter: ArtistFilter.all, sort: ArtistSort.chronological)
        .first;
    // `ArtistSort.chronological` trie du plus récent au plus ancien (voir
    // DriftArtistRepository, pensé pour le Profil Artiste) — on veut ici
    // l'inverse : la discographie dans son ordre de parution.
    final List<Track> chronological = tracks.reversed.toList();

    final int added = await ref
        .read(playlistTrackRepositoryProvider)
        .addTracks(widget.playlistId, chronological.map((t) => t.id).toList());

    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added == 0
              ? 'Tous les morceaux de $artistName sont déjà dans la playlist.'
              : '$added morceau(x) de $artistName ajouté(s).',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ArtistCandidateList(
      title: const Text('Ajouter par artiste', style: TextStyle(fontWeight: FontWeight.bold)),
      candidates: ref.watch(artistsForPlaylistProvider(widget.playlistId)),
      suggestable: (candidate) =>
          candidate.totalTracks >= kMinTracksForArtistSuggestion && candidate.missingTracks > 0,
      noSuggestionLabel: 'Rien à ajouter pour tes artistes de $kMinTracksForArtistSuggestion titres ou plus. '
          'Pour un autre, tape son nom.',
      itemBuilder: (context, candidate) {
        final String artistName = candidate.artistName;
        final bool allAdded = candidate.missingTracks == 0;
        final bool isAdding = _addingArtist == artistName;
        return ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: FastScrollbar.gutter),
          leading: const CircleAvatar(child: Icon(Icons.person_outline)),
          title: Text(artistName),
          subtitle: Text(
            allAdded
                ? 'Déjà dans la playlist'
                : '${candidate.missingTracks} titre${candidate.missingTracks > 1 ? 's' : ''} à ajouter',
            style: allAdded ? TextStyle(color: Theme.of(context).disabledColor) : null,
          ),
          trailing:
              isAdding ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: _addingArtist != null ? null : () => _addArtist(artistName),
        );
      },
    );
  }
}
