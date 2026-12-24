import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/library/data/library_providers.dart';
import '../../identity/track_search.dart';
import '../../storage/database/app_database.dart';
import 'fast_scrollbar.dart';
import 'list_search_field.dart';
import 'state_message.dart';
import 'track_cover.dart';
import 'track_row.dart';

/// Recherche d'un morceau de la bibliothèque locale pour l'associer à un
/// titre importé (fenêtre de matching manuel, titre grisé de l'éditeur).
/// Recherche insensible à la casse et aux accents sur titre, artistes et
/// album ; chaque mot saisi doit être présent.
///
/// [unavailableIds] : morceaux déjà associés à un autre titre de la même
/// playlist — affichés mais non sélectionnables (une playlist ne contient
/// jamais deux fois le même morceau).
class LocalTrackPickerSheet extends ConsumerStatefulWidget {
  const LocalTrackPickerSheet({
    super.key,
    required this.title,
    this.initialQuery = '',
    this.unavailableIds = const {},
    this.unavailableLabel = 'Déjà associé à un autre titre',
  });

  final String title;
  final String initialQuery;
  final Set<String> unavailableIds;
  final String unavailableLabel;

  static Future<Track?> show(
    BuildContext context, {
    required String title,
    String initialQuery = '',
    Set<String> unavailableIds = const {},
    String unavailableLabel = 'Déjà associé à un autre titre',
  }) {
    return showModalBottomSheet<Track>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => LocalTrackPickerSheet(
        title: title,
        initialQuery: initialQuery,
        unavailableIds: unavailableIds,
        unavailableLabel: unavailableLabel,
      ),
    );
  }

  @override
  ConsumerState<LocalTrackPickerSheet> createState() => _LocalTrackPickerSheetState();
}

class _LocalTrackPickerSheetState extends ConsumerState<LocalTrackPickerSheet> {
  static const int _maxResults = 200;

  late final TextEditingController _controller = TextEditingController(text: widget.initialQuery);
  late String _query = widget.initialQuery;
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Résultats gardés : la feuille se redessine à chaque image quand le clavier
  /// s'ouvre.
  List<Track>? _library;
  String _filteredFor = '';
  List<Track> _results = const [];

  List<Track> _filter(List<Track> library) {
    if (!identical(library, _library) || _query != _filteredFor) {
      final matches = trackSearchMatcher(_query);
      _library = library;
      _filteredFor = _query;
      _results = library.where((t) => matches(t.title, t.artists, t.album)).take(_maxResults).toList();
    }
    return _results;
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Track>> library = ref.watch(libraryTracksProvider);

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ListSearchField(
                controller: _controller,
                results: _scrollController,
                hintText: 'Titre, artiste ou album',
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: library.when(
                data: (tracks) {
                  final List<Track> results = _filter(tracks);
                  if (results.isEmpty) {
                    return const Center(
                      child: StateMessage(icon: Icons.search_off, message: 'Aucun titre ne correspond.'),
                    );
                  }
                  return FastScrollbar(
                    controller: _scrollController,
                    child: ListView.builder(
                      controller: _scrollController,
                      itemExtent: TrackRow.extentOf(context),
                      itemCount: results.length,
                      itemBuilder: (context, index) {
                        final Track track = results[index];
                        final bool unavailable = widget.unavailableIds.contains(track.id);
                        return TrackRow(
                          key: ValueKey(track.id),
                          title: track.title,
                          subtitle: unavailable ? widget.unavailableLabel : trackSubtitle(track.artists, track.album),
                          cover: TrackCover(path: track.coverArtPath),
                          dimmed: unavailable,
                          onTap: unavailable ? null : () => Navigator.of(context).pop(track),
                        );
                      },
                    ),
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, __) => Center(
                  child: StateMessage.error(
                    'Ta bibliothèque n\'a pas pu être lue.',
                    onRetry: () => ref.invalidate(libraryTracksProvider),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
