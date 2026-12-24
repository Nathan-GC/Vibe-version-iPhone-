import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/audio_engine/player_controller.dart';
import '../../../core/navigation/active_tab_provider.dart';
import '../../../core/navigation/open_player.dart';
import '../../../core/shared/text/french_count.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/online_track_row.dart';
import '../../../core/shared/widgets/playlist_card.dart';
import '../../../core/shared/widgets/playlist_cover_image.dart';
import '../../../core/shared/widgets/skeleton_loader.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_repository.dart' show kAllImportedPlaylistId;
import '../../../core/theme/design_system/app_spacing.dart';
import '../../../core/theme/design_system/vibe_design_system.dart';
import '../../carousels/data/artist_playlist_providers.dart';
import '../../carousels/presentation/artist_picker_sheet.dart';
import '../../carousels/presentation/carousel_board.dart';
import '../../playlists/data/playlist_providers.dart';
import '../../playlists/data/playlist_repository.dart';
import '../../playlists/domain/playlist_summary.dart';
import '../../playlists/presentation/editor/playlist_editor_screen.dart';
import '../data/autocomplete_providers.dart';
import '../data/search_providers.dart';
import '../domain/search_result.dart';
import 'artist_profile_screen.dart';
import 'catalog_error.dart';
import 'owned_track_row.dart';

/// Délai de debounce avant d'interroger l'autocomplétion — évite une requête
/// iTunes à chaque frappe.
const Duration _autocompleteDebounce = Duration(milliseconds: 300);

const String _carouselHint = 'Ex. : Indie, Rock, Rap français';

/// Tab 1 : recherche unifiée (locale d'abord, repli API publique si aucun
/// résultat local), autocomplétion dynamique pendant la frappe et — quand la
/// recherche est vide — carrousels d'artistes, rangés par l'utilisateur (D15, D16).
class DiscoveryScreen extends ConsumerStatefulWidget {
  const DiscoveryScreen({super.key});

  @override
  ConsumerState<DiscoveryScreen> createState() => _DiscoveryScreenState();
}

class _DiscoveryScreenState extends ConsumerState<DiscoveryScreen> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounceTimer;

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    // Le texte change : les résultats affichés ne sont plus les siens, on repasse
    // aux suggestions.
    ref.read(searchQueryProvider.notifier).set('');
    ref.read(liveQueryProvider.notifier).set(value);
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_autocompleteDebounce, () {
      ref.read(debouncedAutocompleteQueryProvider.notifier).set(value);
    });
  }

  /// Valide la recherche et referme l'autocomplétion — [text] permet à une
  /// suggestion tapée de remplir le champ puis soumettre en un seul geste.
  void _submit([String? text]) {
    final String value = text ?? _controller.text;
    if (text != null) {
      _controller.text = text;
      _controller.selection = TextSelection.collapsed(offset: text.length);
    }
    _debounceTimer?.cancel();
    ref.read(liveQueryProvider.notifier).set('');
    ref.read(debouncedAutocompleteQueryProvider.notifier).set('');
    ref.read(searchQueryProvider.notifier).set(value);
    leaveTextField();
  }

  /// Remet la recherche à zéro : champ, clavier, requête soumise (résultats) et
  /// requêtes d'autocomplétion — on retrouve ainsi les carrousels au retour sur
  /// l'onglet. [keepKeyboard] : la croix du champ, pour retaper aussitôt.
  void _resetSearch({bool keepKeyboard = false}) {
    _debounceTimer?.cancel();
    if (!keepKeyboard) leaveTextField();
    _controller.clear();
    ref.read(liveQueryProvider.notifier).set('');
    ref.read(debouncedAutocompleteQueryProvider.notifier).set('');
    ref.read(searchQueryProvider.notifier).set('');
  }

  @override
  Widget build(BuildContext context) {
    // Changement d'onglet (par n'importe quel chemin) : recherche vidée.
    ref.listen<int>(activeTabIndexProvider, (previous, next) => _resetSearch());
    final AsyncValue<List<SearchResult>> results = ref.watch(searchResultsProvider);
    final String activeQuery = ref.watch(searchQueryProvider);
    final String liveQuery = ref.watch(liveQueryProvider);
    final bool showAutocomplete = activeQuery.isEmpty && liveQuery.trim().length >= 2;
    final bool searching = _controller.text.isNotEmpty || activeQuery.isNotEmpty;

    final Widget page = Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Paramètres',
          onPressed: () => context.push('/settings'),
        ),
        titleSpacing: AppSpacing.xs,
        title: TextField(
          controller: _controller,
          textInputAction: TextInputAction.search,
          textAlignVertical: TextAlignVertical.center,
          onChanged: _onChanged,
          onSubmitted: (_) => _submit(),
          onTapOutside: (_) => leaveTextField(),
          decoration: InputDecoration(
            hintText: 'Titre, artiste, playlist...',
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(AppRadii.pill)),
              borderSide: BorderSide.none,
            ),
            isDense: true,
            // En grand texte, le champ grandit sans dépasser la barre.
            contentPadding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _controller.text.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: 'Effacer',
                    onPressed: () => _resetSearch(keepKeyboard: true),
                  ),
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.import_export),
            tooltip: 'Importer / Exporter',
            onPressed: () => context.push('/discovery/import'),
          ),
        ],
      ),
      body: showAutocomplete
          ? _AutocompletePanel(query: liveQuery.trim(), onSelect: _submit)
          : activeQuery.isEmpty
              ? const CarouselBoard(
                  kind: CarouselKind.artists,
                  entriesOf: _artistEntries,
                  onAdd: showArtistPickerSheet,
                  createHint: _carouselHint,
                  emptyState: _NoArtistCarousel(),
                )
              : results.when(
                  // Après « Réessayer » : les squelettes, pas le message d'avant.
                  skipLoadingOnRefresh: !results.hasError,
                  data: (data) => data.isEmpty
                      ? const Center(
                          child: StateMessage(
                            icon: Icons.search_off,
                            title: 'Aucun résultat',
                            message: 'Vérifie l\'orthographe, ou cherche seulement l\'artiste.',
                          ),
                        )
                      : _SearchResults(key: ValueKey(activeQuery), results: data),
                  loading: () => ListView(children: List.generate(6, (_) => const SkeletonLoader())),
                  error: (_, __) => Center(child: CatalogError(onRetry: () => ref.invalidate(searchResultsProvider))),
                ),
    );

    // Retour ferme d'abord la recherche : on retrouve les carrousels.
    return PopScope(
      canPop: !searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && searching) _resetSearch();
      },
      child: page,
    );
  }
}

/// Pendant la frappe : les premiers résultats, avec les mêmes lignes et les mêmes
/// gestes que la recherche validée. Rechercher le texte exact vient en premier :
/// en dernier, l'arrivée des titres en ligne déplacerait cette ligne sous le
/// doigt.
class _AutocompletePanel extends ConsumerWidget {
  const _AutocompletePanel({required this.query, required this.onSelect});

  final String query;

  /// Remplit le champ et lance la recherche.
  final void Function(String text) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Les suggestions d'avant restent affichées jusqu'aux suivantes.
    final (:List<SearchResult> library, :List<SearchResult> online) =
        ref.watch(autocompleteSuggestionsProvider).value ?? (library: const [], online: const []);

    /// Un titre ou une playlist a pu changer de nom, ou disparaître.
    void refresh() {
      if (context.mounted) ref.invalidate(autocompleteSuggestionsProvider);
    }

    Future<void> open(String location) async {
      await context.push(location);
      refresh();
    }

    Widget row(SearchResult result) => switch (result) {
          ArtistSearchResult(:final artistName) =>
            _ArtistResult(name: artistName, onOpen: () => open(ArtistProfileScreen.locationFor(artistName))),
          PlaylistSearchResult(:final playlist) =>
            _PlaylistResult(playlist: playlist, onEdit: () => open(PlaylistEditorScreen.locationFor(playlist.id))),
          TrackSearchResult(:final track) =>
            OwnedTrackRow(track: track, onTap: () => _playFromImported(context, ref, track), onChanged: refresh),
          // Avec l'artiste : le titre seul ne montrerait que les homonymes possédés.
          OnlineTrackSearchResult(:final track) =>
            OnlineTrackRow(track: track, onTap: () => onSelect('${track.title} ${track.artist}')),
        };

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        ListTile(
          leading: const SizedBox(width: 48, child: Icon(Icons.search)),
          title: Text('Rechercher « $query »', maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: () => onSelect(query),
        ),
        for (final (int i, SearchResult result) in library.indexed) ...[
          if (i == 0 || _sectionOf(library[i - 1]) != _sectionOf(result)) _SectionHeader(_sectionOf(result)),
          row(result),
        ],
        if (online.isNotEmpty) const _SectionHeader('Trouvé en ligne'),
        for (final SearchResult result in online) row(result),
      ],
    );
  }

  static String _sectionOf(SearchResult result) => switch (result) {
        ArtistSearchResult() => 'Artistes',
        PlaylistSearchResult() => 'Playlists',
        TrackSearchResult() || OnlineTrackSearchResult() => 'Titres',
      };
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.m, AppSpacing.m, AppSpacing.xs),
      child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
    );
  }
}

/// Cartes d'un carrousel d'artistes. Un artiste sans titre ne se montre qu'en
/// modification, pour pouvoir le retirer (D20).
AsyncValue<List<CarouselEntry>> _artistEntries(WidgetRef ref, String carouselId, {required bool editing}) {
  return ref.watch(artistCarouselProvider(carouselId)).whenData(
        (cards) => [
          for (final ArtistCard card in cards)
            if (card.trackCount > 0)
              (playlist: card.playlist, subtitle: countOf(card.visibleCount, 'titre'))
            else if (editing)
              (playlist: card.playlist, subtitle: 'Aucun titre'),
        ],
      );
}

/// Aucun carrousel d'artistes : on dit quoi faire plutôt que de laisser une page
/// blanche. Bibliothèque vide : importer d'abord.
class _NoArtistCarousel extends ConsumerWidget {
  const _NoArtistCarousel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final bool noTracks = ref.watch(artistTrackCountsProvider).value?.isEmpty ?? false;
    Future<void> create() => createCarousel(context, ref, CarouselKind.artists, hint: _carouselHint);

    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.l, AppSpacing.l * 2, AppSpacing.l, 0),
      child: Column(
        children: [
          Icon(Icons.groups_outlined, size: 56, color: theme.colorScheme.primary),
          const SizedBox(height: AppSpacing.m),
          Semantics(
            header: true,
            child: Text('Range tes artistes', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
          ),
          const SizedBox(height: AppSpacing.s),
          Text(
            noTracks
                ? 'Importe d\'abord des titres, puis crée un carrousel par genre ou par ambiance pour y ranger '
                    'tes artistes.'
                : 'Crée un carrousel par genre ou par ambiance, puis ajoutes-y tes artistes.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.l),
          if (noTracks) ...[
            FilledButton(onPressed: () => context.push('/space/library'), child: const Text('Importer des titres')),
            const SizedBox(height: AppSpacing.s),
            TextButton(onPressed: create, child: const Text('Créer un carrousel')),
          ] else
            FilledButton(onPressed: create, child: const Text('Créer un carrousel')),
        ],
      ),
    );
  }
}

/// Appui sur un titre trouvé : ce titre, puis la suite de « Tous les titres
/// importés » (D28). Masqué là-bas, ou absent : il est lu quand même, en premier.
Future<void> _playFromImported(BuildContext context, WidgetRef ref, Track track) async {
  final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
  final PlayerController player = ref.read(playerControllerProvider.notifier);
  List<Track> tracks = await playlists.fetchOrderedTracks(kAllImportedPlaylistId);
  int start = tracks.indexWhere((t) => t.id == track.id);
  if (start < 0) {
    tracks = [track, ...tracks];
    start = 0;
  }
  // Sans attendre le chargement du fichier : le lecteur montre déjà le titre.
  unawaited(player.playPlaylist(kAllImportedPlaylistId, tracks, startIndex: start));
  if (context.mounted) openPlayer(context, ref);
}

/// Résultats groupés : artistes, playlists puis titres de la bibliothèque, ou à
/// défaut les titres trouvés en ligne.
class _SearchResults extends ConsumerStatefulWidget {
  const _SearchResults({super.key, required this.results});

  final List<SearchResult> results;

  @override
  ConsumerState<_SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends ConsumerState<_SearchResults> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Un titre ou une playlist a pu changer de nom, ou disparaître.
  void _refresh() {
    if (mounted) ref.invalidate(searchResultsProvider);
  }

  Future<void> _open(String location) async {
    await context.push(location);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final List<ArtistSearchResult> artists = widget.results.whereType<ArtistSearchResult>().toList();
    final List<PlaylistSearchResult> playlists = widget.results.whereType<PlaylistSearchResult>().toList();
    final List<TrackSearchResult> tracks = widget.results.whereType<TrackSearchResult>().toList();
    final List<OnlineTrackSearchResult> online = widget.results.whereType<OnlineTrackSearchResult>().toList();
    final double extent = TrackRow.extentOf(context);

    return FastScrollbar(
      controller: _scroll,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          if (artists.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionHeader('Artistes')),
            SliverList.builder(
              itemCount: artists.length,
              itemBuilder: (context, index) {
                final String name = artists[index].artistName;
                return _ArtistResult(name: name, onOpen: () => _open(ArtistProfileScreen.locationFor(name)));
              },
            ),
          ],
          if (playlists.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionHeader('Playlists')),
            SliverFixedExtentList.builder(
              itemExtent: extent,
              itemCount: playlists.length,
              itemBuilder: (context, index) {
                final Playlist playlist = playlists[index].playlist;
                return _PlaylistResult(
                  playlist: playlist,
                  onEdit: () => _open(PlaylistEditorScreen.locationFor(playlist.id)),
                );
              },
            ),
          ],
          if (tracks.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionHeader('Titres')),
            SliverFixedExtentList.builder(
              itemExtent: extent,
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final Track track = tracks[index].track;
                return OwnedTrackRow(
                  track: track,
                  onTap: () => _playFromImported(context, ref, track),
                  onChanged: _refresh,
                );
              },
            ),
          ],
          if (online.isNotEmpty) ...[
            const SliverToBoxAdapter(child: _SectionHeader('Titres trouvés en ligne')),
            SliverFixedExtentList.builder(
              itemExtent: extent,
              itemCount: online.length,
              itemBuilder: (context, index) => OnlineTrackRow(track: online[index].track),
            ),
          ],
          const SliverPadding(padding: EdgeInsets.only(bottom: AppSpacing.m)),
        ],
      ),
    );
  }
}

class _ArtistResult extends StatelessWidget {
  const _ArtistResult({required this.name, required this.onOpen});

  final String name;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const SizedBox.square(dimension: 48, child: CircleAvatar(child: Icon(Icons.person_outline))),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: onOpen,
      onLongPress: onOpen,
    );
  }
}

class _PlaylistResult extends ConsumerWidget {
  const _PlaylistResult({required this.playlist, required this.onEdit});

  final Playlist playlist;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlaylistSummary? summary = ref.watch(playlistSummary(playlist.id));
    return TrackRow(
      title: playlist.title,
      subtitle: summary == null ? '' : playlistSummaryLabel(summary),
      cover: SizedBox.square(
        dimension: 48,
        child: PlaylistCoverImage(playlist: playlist, borderRadius: const BorderRadius.all(Radius.circular(4))),
      ),
      onTap: () => playPlaylistAndNavigate(context, ref, playlist),
      onLongPress: onEdit,
    );
  }
}
