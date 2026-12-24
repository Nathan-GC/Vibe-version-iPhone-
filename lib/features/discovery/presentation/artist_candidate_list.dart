import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/identity/track_search.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../domain/playlist_artist_candidate.dart';

/// Sans recherche, un artiste n'est proposé qu'à partir de ce nombre total de
/// titres dans la bibliothèque : en dessous, la liste serait noyée sous les
/// artistes à un ou deux morceaux (featurings isolés).
const int kMinTracksForArtistSuggestion = 3;

/// Champ de recherche et liste d'artistes, communs à « Ajouter par artiste » et
/// à la feuille d'un carrousel d'artistes. Sans recherche : ceux que
/// [suggestable] retient ; avec : tous les noms correspondants.
class ArtistCandidateList extends StatefulWidget {
  const ArtistCandidateList({
    super.key,
    required this.title,
    required this.candidates,
    required this.itemBuilder,
    required this.suggestable,
    this.noSuggestionLabel = _noMatch,
  });

  static const String _noMatch = 'Aucun artiste trouvé.';

  final Widget title;
  final AsyncValue<List<PlaylistArtistCandidate>> candidates;
  final Widget Function(BuildContext context, PlaylistArtistCandidate candidate) itemBuilder;

  final bool Function(PlaylistArtistCandidate candidate) suggestable;

  /// Affiché sans recherche quand aucun artiste n'est à proposer.
  final String noSuggestionLabel;

  @override
  State<ArtistCandidateList> createState() => _ArtistCandidateListState();
}

class _ArtistCandidateListState extends State<ArtistCandidateList> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Résultats de la dernière recherche : la feuille se redessine à chaque image
  /// quand le clavier s'ouvre.
  List<PlaylistArtistCandidate>? _searched;
  String _searchedQuery = '';
  List<PlaylistArtistCandidate> _found = const [];

  List<PlaylistArtistCandidate> _filter(List<PlaylistArtistCandidate> all) {
    if (_query.isEmpty) return all.where(widget.suggestable).toList();
    if (!identical(all, _searched) || _query != _searchedQuery) {
      final matches = trackSearchMatcher(_query);
      _searched = all;
      _searchedQuery = _query;
      _found = all.where((c) => matches(c.artistName, const [])).toList();
    }
    return _found;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                widget.title,
                const SizedBox(height: 8),
                ListSearchField(
                  controller: _searchController,
                  results: _scrollController,
                  hintText: 'Rechercher un artiste',
                  onChanged: (value) => setState(() => _query = value.trim()),
                ),
              ],
            ),
          ),
          Flexible(
            child: widget.candidates.when(
              data: (data) {
                final List<PlaylistArtistCandidate> filtered = _filter(data);
                if (filtered.isEmpty) {
                  return StateMessage(
                    icon: Icons.people_outline,
                    message:
                        _query.isEmpty && data.isNotEmpty ? widget.noSuggestionLabel : ArtistCandidateList._noMatch,
                  );
                }
                return FastScrollbar(
                  controller: _scrollController,
                  child: ListView.builder(
                    controller: _scrollController,
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (context, index) => widget.itemBuilder(context, filtered[index]),
                  ),
                );
              },
              loading: () =>
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              error: (_, __) => const StateMessage.error('Tes artistes n\'ont pas pu être lus.'),
            ),
          ),
        ],
      ),
    );
  }
}
