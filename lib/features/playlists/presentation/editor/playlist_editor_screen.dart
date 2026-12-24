import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/audio_engine/player_controller.dart';
import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/identity/track_search.dart';
import '../../../../core/navigation/open_player.dart';
import '../../../../core/platform/gallery_image_picker.dart';
import '../../../../core/shared/text/french_count.dart';
import '../../../../core/shared/widgets/list_search_field.dart';
import '../../../../core/shared/widgets/local_track_picker_sheet.dart';
import '../../../../core/shared/widgets/mini_player.dart';
import '../../../../core/shared/widgets/state_message.dart';
import '../../../../core/shared/widgets/track_actions_sheet.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/storage/database/track_repository.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../../carousels/data/artist_playlist_providers.dart';
import '../../../carousels/data/artist_playlist_repository.dart';
import '../../../library/data/library_providers.dart';
import '../../../library/presentation/quick_rename/quick_rename_flow.dart';
import '../../data/playlist_providers.dart';
import '../../data/playlist_repository.dart';
import '../../domain/block_reorder.dart';
import '../../domain/editor_order.dart';
import '../../domain/playlist_editor_entry.dart';
import '../export/playlist_export_flow.dart';
import 'add_by_artist_sheet.dart';
import 'editor_artist_tab.dart';
import 'editor_dialogs.dart';
import 'editor_header.dart';
import 'editor_smart_reorder.dart';
import 'editor_track_list.dart';
import 'playlist_actions.dart';

/// Ce que la liste retient du lecteur.
typedef _Playing = ({String? playlist, String? track, bool playing});

/// Page d'édition d'une playlist : en-tête d'actions, titres (lecture, ordre,
/// masqués) et, pour une playlist d'artiste, la page de l'artiste. Le
/// réordonnancement ne touche que l'état local jusqu'à « Enregistrer » ;
/// masquer et réafficher s'écrivent tout de suite.
class PlaylistEditorScreen extends ConsumerStatefulWidget {
  const PlaylistEditorScreen({super.key, required this.playlistId});

  final String playlistId;

  /// Seule façon d'écrire l'adresse d'une page de playlist : un « / », « ? », « # » ou « % » dans un identifiant
  /// venu d'un fichier la casserait.
  static String locationFor(String playlistId, {String page = 'edit'}) =>
      '/space/playlist/${Uri.encodeComponent(playlistId)}/$page';

  @override
  ConsumerState<PlaylistEditorScreen> createState() => _PlaylistEditorScreenState();
}

class _PlaylistEditorScreenState extends ConsumerState<PlaylistEditorScreen> {
  /// Ordre complet, masqués compris à leur place.
  List<PlaylistEditorEntry>? _localOrder;

  /// Clés de la dernière lecture en base : un écart avec [_localOrder] est un
  /// ordre pas encore enregistré.
  List<String> _savedKeys = const [];
  StreamSubscription<List<PlaylistEditorEntry>>? _entries;
  bool _saving = false;
  bool _loadFailed = false;
  bool _exporting = false;

  /// Réorganisation par bloc : cocher ([_selectedKeys]) puis « Déplacer… ».
  bool _smartReorder = false;
  final Set<String> _selectedKeys = {};

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  final ScrollController _scrollController = ScrollController();
  final ScrollController _reorderScrollController = ScrollController();

  /// Le nom écrit dans l'en-tête a défilé hors de vue : la barre le reprend.
  final GlobalKey _headerKey = GlobalKey();
  final GlobalKey _nameKey = GlobalKey();
  final ValueNotifier<bool> _nameGone = ValueNotifier(false);

  String get _id => widget.playlistId;

  static List<String> _keys(List<PlaylistEditorEntry> entries) => [for (final entry in entries) entry.key];

  static bool _isHidden(PlaylistEditorEntry entry) => entry.hidden;

  bool get _reordered => _localOrder != null && !listEquals(_keys(_localOrder!), _savedKeys);

  /// Ordre modifié, titre au contour coloré (placement en attente) ou ajouté
  /// depuis le dernier enregistrement.
  bool get _hasUnsaved =>
      _reordered || (_localOrder?.any((entry) => entry.isPendingPlacement || entry.addedSinceSave) ?? false);

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _entries?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    _reorderScrollController.dispose();
    _nameGone.dispose();
    super.dispose();
  }

  /// Abonnement direct au dépôt, jamais `ref.watch` sur le flux de l'éditeur :
  /// bug réel reproduit, ce `StreamProvider` restait en vie entre deux visites
  /// (première valeur périmée) et ne réémettait pas après une écriture, même
  /// invalidé — les titres ajoutés restaient invisibles.
  Future<void> _open() async {
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final ArtistPlaylistRepository artists = ref.read(artistPlaylistRepositoryProvider);
    // Playlist d'artiste : contenu à jour avant l'affichage, dates ensuite.
    // Sans effet sur les autres.
    try {
      await artists.sync(_id);
    } on Object catch (error, stack) {
      // La page montre alors ce que la base contient.
      recordError('Playlist', error, stack);
    }
    if (!mounted) return;
    _entries = repository.watchEditorEntries(_id).listen(
      (fresh) => _apply(fresh, keepOrder: _reordered),
      onError: (Object error, StackTrace stack) {
        recordError('Playlist', error, stack);
        // Une liste déjà affichée reste.
        if (mounted && _localOrder == null) setState(() => _loadFailed = true);
      },
    );
    try {
      await artists.loadReleaseDates(_id);
    } on Object catch (error, stack) {
      // Les dates seront redemandées à la prochaine visite.
      recordError('Playlist', error, stack);
    }
  }

  void _retry() {
    _entries?.cancel();
    setState(() => _loadFailed = false);
    _open();
  }

  /// Reprend la base ; avec [keepOrder], l'ordre de l'utilisateur est conservé.
  void _apply(List<PlaylistEditorEntry> fresh, {required bool keepOrder}) {
    if (!mounted) return;
    setState(() {
      _localOrder = keepOrder ? mergeKeepingOrder(_localOrder!, fresh, (entry) => entry.key) : fresh;
      _savedKeys = _keys(fresh);
      // Sous le seuil, le champ disparaît : sa saisie avec lui.
      if (fresh.length < kSearchFieldMinTracks) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  // --- Ordre et enregistrement ---------------------------------------------

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      _localOrder = reorderVisible(_localOrder!, _isHidden, (visible) {
        final List<PlaylistEditorEntry> moved = [...visible];
        final PlaylistEditorEntry entry = moved.removeAt(oldIndex);
        return moved..insert(newIndex, entry);
      });
    });
  }

  /// Faux : rien n'est enregistré, c'est dit, et l'ordre reste à l'écran. [reload] relit la base tout de suite,
  /// sans attendre le flux, qui porterait encore l'ancien ordre au prochain affichage.
  Future<bool> _save({bool keepPending = false, bool reload = false}) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    setState(() => _saving = true);
    try {
      // Titres grisés et masqués compris : une seule numérotation, une seule transaction.
      await repository.commitOrder(_id, _localOrder!, keepPending: keepPending);
      if (reload) _apply(await repository.watchEditorEntries(_id).first, keepOrder: false);
      return true;
    } on Object catch (error, stack) {
      recordError('Playlist', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text('Enregistrement impossible, réessaie.')));
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _commit({String message = 'Playlist enregistrée'}) async {
    if (_localOrder == null || !await _save(reload: true) || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Sortie avec des changements non enregistrés : flèche ou Retour Android,
  /// qui ferment la page, ou mini-lecteur, qui mène ailleurs ([leave]).
  Future<void> _confirmLeave({VoidCallback? leave}) async {
    leave ??= _leave;
    if (_saving) return;
    final LeaveChoice? choice = await askLeaveChoice(context);
    if (choice == null || !mounted) return;

    switch (choice) {
      case LeaveChoice.save:
        await _saveAndLeave(leave, keepPending: false);
      case LeaveChoice.savePartially:
        await _saveAndLeave(leave, keepPending: true);
      case LeaveChoice.discard:
        // Rien à départager : « Tous les titres importés » contient toujours
        // toute la bibliothèque, et sans titre ajouté depuis le dernier
        // enregistrement seul l'ordre avait changé.
        if (_id == kAllImportedPlaylistId || !_localOrder!.any((entry) => entry.addedSinceSave)) {
          leave();
          return;
        }
        final bool? keepAdded = await askKeepAddedTracks(context);
        if (keepAdded == null || !mounted) return;
        if (!keepAdded) await ref.read(playlistRepositoryProvider).discardAdditionsSinceSave(_id);
        if (mounted) leave();
    }
  }

  /// Complet (les titres entourés sont considérés bien placés) ou partiel (ils le
  /// restent), puis sortie.
  Future<void> _saveAndLeave(VoidCallback leave, {required bool keepPending}) async {
    if (await _save(keepPending: keepPending) && mounted) leave();
  }

  /// `pop` direct : `maybePop` repasserait par le [PopScope] qui a justement
  /// intercepté la sortie.
  void _leave() => Navigator.of(context).pop();

  /// Aller au lecteur ferme la page sans passer par le [PopScope] : la question
  /// de Retour se pose donc ici.
  void _goToPlayer() {
    void go() => openPlayer(context, ref);
    _hasUnsaved ? _confirmLeave(leave: go) : go();
  }

  /// Le renommage finit dans la Bibliothèque, d'où l'on part au lecteur sans
  /// repasser par ici : l'ordre choisi y serait perdu sans question.
  void _quickRename() {
    void go() => QuickRenameFlow.run(context, ref);
    _reordered ? _confirmLeave(leave: go) : go();
  }

  // --- Gestes sur un titre ---------------------------------------------------

  /// La playlist à partir de ce titre, dans l'ordre affiché, même non
  /// enregistré. La page reste ouverte.
  Future<void> _playFrom(PlaylistEditorEntry tapped) async {
    final List<Track> tracks = [
      for (final PlaylistEditorEntry entry in _localOrder!)
        if (entry.track != null && !entry.hidden) entry.track!,
    ];
    final int index = tracks.indexWhere((track) => track.id == tapped.track!.id);
    if (index < 0) return;
    await ref.read(playerControllerProvider.notifier).playPlaylist(_id, tracks, startIndex: index);
  }

  Future<void> _setHidden(PlaylistEditorEntry entry, bool hidden) async {
    final String trackId = entry.track!.id;
    final PlayerSnapshot playing = ref.read(playerControllerProvider);
    final PlayerController player = ref.read(playerControllerProvider.notifier);
    await ref.read(playlistRepositoryProvider).setHidden(_id, trackId, hidden: hidden);
    // Sorti de la file de cette playlist, sauf s'il est en train de jouer.
    if (hidden && playing.currentPlaylistId == _id && playing.currentTrack?.id != trackId) {
      await player.removeTracks({trackId});
    }
  }

  void _openActions(PlaylistEditorEntry entry, {required bool isArtist}) {
    final Track? track = entry.track;
    if (track == null) {
      _openMissingActions(entry.missing!);
      return;
    }
    final ArtistPlaylistRepository artists = ref.read(artistPlaylistRepositoryProvider);
    TrackActionsSheet.show(
      context,
      track,
      // Une playlist d'artiste se recalcule : un titre retiré reviendrait.
      currentPlaylistId: isArtist ? null : _id,
      isHidden: entry.hidden,
      onToggleHidden: () => _setHidden(entry, !entry.hidden),
      // Un titre dont l'artiste vient d'être corrigé quitte sa playlist.
      onChanged: () => artists.sync(_id),
    );
  }

  /// Titre grisé (import JSON sans morceau local).
  Future<void> _openMissingActions(PlaylistMissingTrack missing) async {
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final MissingAction? action = await askMissingAction(context, missing);
    if (action == null || !mounted) return;

    switch (action) {
      case MissingAction.link:
        final Track? picked = await LocalTrackPickerSheet.show(
          context,
          title: 'Associer « ${missing.title} »',
          initialQuery: missing.title,
          unavailableIds: {
            for (final PlaylistEditorEntry entry in _localOrder ?? const [])
              if (entry.track != null) entry.track!.id,
          },
          unavailableLabel: 'Déjà dans la playlist',
        );
        if (picked != null) await repository.linkMissingEntry(missing.id, picked.id);
      case MissingAction.remove:
        await repository.removeMissingEntry(missing.id);
    }
  }

  // --- Actions de l'en-tête --------------------------------------------------

  /// Pochette de la playlist, distincte du fond choisi dans la page Vibe.
  Future<void> _pickCoverImage() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final XFile? picked = await pickGalleryImage();
      if (picked == null || !mounted) return;

      final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
      await ref.read(storageManagerServiceProvider).importPlaylistCoverImage(
            File(picked.path),
            _id,
            save: (path) => repository.updateCoverImagePath(_id, path),
          );
    } on Object catch (error, stack) {
      recordError('Pochette', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text("Impossible d'importer l'image")));
    }
  }

  /// L'export lit la base : un ordre affiché mais pas enregistré est d'abord proposé à l'enregistrement. « Ne pas
  /// enregistrer » exporte l'ordre enregistré et laisse l'écran tel quel.
  Future<void> _export(Playlist playlist) async {
    // Un second appui ouvrirait un second dialogue ou une seconde feuille.
    if (_exporting || _saving) return;
    _exporting = true;
    try {
      if (_reordered) {
        final LeaveChoice? choice = await askLeaveChoice(context);
        if (choice == null || !mounted) return;
        if (choice != LeaveChoice.discard &&
            !await _save(keepPending: choice == LeaveChoice.savePartially, reload: true)) {
          return;
        }
      }
      if (mounted) await PlaylistExportFlow.run(context, ref, playlist);
    } finally {
      _exporting = false;
    }
  }

  Future<void> _delete(Playlist playlist) async {
    if (await confirmAndDeletePlaylist(context, ref, playlist) && mounted) _leave();
  }

  Future<void> _resetOrder() async {
    if (_reordered && !await confirmOrderReset(context)) return;
    if (!mounted) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final ArtistPlaylistRepository artists = ref.read(artistPlaylistRepositoryProvider);
    // Ordre local abandonné d'abord : si la base est déjà dans l'ordre
    // chronologique, le flux ne réémet rien.
    _apply(await repository.watchEditorEntries(_id).first, keepOrder: false);
    if (!await artists.resetOrder(_id)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Hors ligne : ordre établi avec les dates déjà connues.')),
      );
    }
  }

  void _toggleSmartReorder() {
    setState(() {
      _smartReorder = !_smartReorder;
      _selectedKeys.clear();
      // L'ordre complet, jamais un sous-ensemble filtré.
      _searchController.clear();
      _query = '';
    });
  }

  void _toggleSelected(PlaylistEditorEntry entry) {
    setState(() {
      if (!_selectedKeys.remove(entry.key)) _selectedKeys.add(entry.key);
    });
  }

  /// La position choisie est celle du premier titre du bloc parmi les titres
  /// visibles ; l'ordre est ensuite enregistré d'un coup.
  Future<void> _moveSelection() async {
    final List<PlaylistEditorEntry> visible = _localOrder!.where((entry) => !entry.hidden).toList();
    final int count = visible.where((entry) => _selectedKeys.contains(entry.key)).length;
    final int? position = await askBlockPosition(context, count: count, maxPosition: visible.length - count + 1);
    if (position == null || !mounted) return;

    setState(() {
      _localOrder = reorderVisible(_localOrder!, _isHidden, (shown) {
        final Set<int> selected = {
          for (int i = 0; i < shown.length; i++)
            if (_selectedKeys.contains(shown[i].key)) i,
        };
        return moveAsBlock(shown, selected, position - 1);
      });
      _selectedKeys.clear();
    });
    await _commit(
      message: count > 1
          ? '$count titres regroupés en positions $position à ${position + count - 1}'
          : 'Titre déplacé en position $position',
    );
  }

  // --- Affichage ---------------------------------------------------------

  /// Seule la liste compte, pas la ligne d'actions qu'elle contient.
  bool _trackScroll(ScrollMetrics metrics, int depth) {
    final RenderBox? header = _headerKey.currentContext?.findRenderObject() as RenderBox?;
    final RenderBox? name = _nameKey.currentContext?.findRenderObject() as RenderBox?;
    if (depth == 0 && header != null && name != null && name.hasSize) {
      _nameGone.value = metrics.pixels >= name.localToGlobal(Offset(0, name.size.height), ancestor: header).dy;
    }
    return false;
  }

  /// Le nom dans la barre : seulement quand l'en-tête ne le montre pas.
  Widget _barTitle(Playlist? playlist, {required bool tabbed}) {
    if (_smartReorder) return const Text('Réorganisation');
    // Sous [DefaultTabController] : le contexte de l'écran ne le voit pas.
    return Builder(
      builder: (context) {
        final TabController tabs = DefaultTabController.of(context);
        return ListenableBuilder(
          listenable: Listenable.merge([_nameGone, tabs]),
          builder: (context, _) {
            final bool headerShown = _localOrder != null && _query.trim().isEmpty && !(tabbed && tabs.index == 1);
            // Pendant le chargement, rien : le nom n'apparaîtrait qu'un instant.
            final bool shown = (_localOrder != null || _loadFailed) && (!headerShown || _nameGone.value);
            return AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: Text(playlist?.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
            );
          },
        );
      },
    );
  }

  Widget _header(Playlist playlist, List<PlaylistEditorEntry> list) {
    final bool isArtist = playlist.artistKey != null;
    final bool system = isSystemPlaylist(playlist);
    final int hidden = list.where(_isHidden).length;
    final int missing = list.where((entry) => entry.isMissing).length;
    final List<Track> readable = [
      for (final PlaylistEditorEntry entry in list)
        if (entry.track != null && !entry.hidden) entry.track!,
    ];
    final int seconds = readable.fold(0, (sum, track) => sum + track.durationSeconds);
    final String s = missing > 1 ? 's' : '';
    return Column(
      key: _headerKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlaylistEditorHeader(
          playlist: playlist,
          nameKey: _nameKey,
          countLabel: [
            countOf(readable.length, 'titre'),
            if (seconds > 0) _durationLabel(seconds),
            if (hidden > 0) countOf(hidden, 'masqué'),
            if (missing > 0) countOf(missing, 'introuvable'),
          ].join(' · '),
          onVibe: () => context.push(PlaylistEditorScreen.locationFor(_id, page: 'vibe')),
          onChangeCover: _pickCoverImage,
          onExport: () => _export(playlist),
          onReorganize: _saving || list.length == hidden ? null : _toggleSmartReorder,
          onRename: system || isArtist ? null : () => renamePlaylist(context, ref, playlist),
          onAddByArtist: isArtist ? null : () => AddByArtistSheet.show(context, _id),
          onQuickRename: _id == kAllImportedPlaylistId ? _quickRename : null,
          onResetOrder: isArtist && playlist.manualOrder ? _resetOrder : null,
          onDelete: system || isArtist ? null : () => _delete(playlist),
        ),
        if (missing > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.m, 0, AppSpacing.m, AppSpacing.s),
            child: Text(
              '$missing titre$s introuvable$s (grisé$s) : sauté$s à la lecture, associé$s automatiquement dès '
              'l\'ajout du fichier à ta bibliothèque.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  /// « 48 min », « 1 h 05 ».
  static String _durationLabel(int seconds) {
    final int minutes = (seconds / 60).ceil();
    return minutes < 60 ? '$minutes min' : '${minutes ~/ 60} h ${'${minutes % 60}'.padLeft(2, '0')}';
  }

  String _emptyMessage({required bool searching, required bool isArtist}) {
    if (searching) return 'Aucun titre ne correspond à cette recherche.';
    if (isArtist) return 'Aucun titre de cet artiste dans ta bibliothèque.';
    if (_id == kAllImportedPlaylistId) return 'Aucun titre pour l\'instant : ta musique importée arrivera ici.';
    return 'Playlist vide : ajoute-lui des titres avec « Ajouter par artiste ».';
  }

  Widget _trackList(Playlist? playlist, List<PlaylistEditorEntry> list, _Playing playing) {
    final bool isArtist = playlist?.artistKey != null;
    final bool searching = _query.trim().isNotEmpty;
    final search = trackSearchMatcher(_query);
    bool matches(PlaylistEditorEntry entry) =>
        search(entry.title, entry.track?.artists ?? [entry.missing!.artist], entry.track?.album ?? '');

    final Widget page = EditorTrackList(
      controller: _scrollController,
      // Replié pendant une recherche : clavier ouvert, il ne laissait voir que
      // trois résultats.
      header: playlist == null || searching ? null : _header(playlist, list),
      searchField: list.length < kSearchFieldMinTracks
          ? null
          : ListSearchField(
              controller: _searchController,
              hintText: 'Rechercher un titre ou un artiste',
              results: _scrollController,
              onChanged: (value) => setState(() => _query = value),
            ),
      visible: list.where((entry) => !entry.hidden && matches(entry)).toList(),
      hidden: list.where((entry) => entry.hidden && matches(entry)).toList(),
      reorderable: !searching,
      emptyMessage: _emptyMessage(searching: searching, isArtist: isArtist),
      currentTrackId: playing.playlist == _id ? playing.track : null,
      isPlaying: playing.playing,
      onReorder: _reorder,
      onTap: (entry) => entry.track == null ? _openMissingActions(entry.missing!) : _playFrom(entry),
      onLongPress: (entry) => _openActions(entry, isArtist: isArtist),
      onShow: (entry) => _setHidden(entry, false),
    );
    // Les deux : au défilement, et quand la liste change de taille ou revient à
    // l'écran sans avoir bougé (onglet, recherche).
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) => _trackScroll(notification.metrics, notification.depth),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) => _trackScroll(notification.metrics, notification.depth),
        child: page,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Playlist? playlist = ref.watch(playlistByIdProvider(_id)).value;
    final String? artistName = playlist?.artistKey == null ? null : playlist!.title;
    final List<PlaylistEditorEntry>? list = _localOrder;
    final bool tabbed = artistName != null && !_smartReorder;
    // Observé ici, dans tous les modes : sans observateur, le contrôleur serait
    // libéré pendant la réorganisation.
    final _Playing playing = ref.watch(
      playerControllerProvider.select(
        (s) => (playlist: s.currentPlaylistId, track: s.currentTrack?.id, playing: s.status == PlaybackStatus.playing),
      ),
    );

    final Widget body;
    if (list == null) {
      body = _loadFailed
          ? Center(child: StateMessage.error('Impossible de lire cette playlist.', onRetry: _retry))
          : const Center(child: CircularProgressIndicator());
    } else if (_smartReorder) {
      body = EditorSmartReorder(
        controller: _reorderScrollController,
        entries: list.where((entry) => !entry.hidden).toList(),
        selectedKeys: _selectedKeys,
        onToggle: _toggleSelected,
        onLongPress: (entry) => _openActions(entry, isArtist: artistName != null),
        onMove: _saving ? null : _moveSelection,
      );
    } else if (tabbed) {
      body = TabBarView(
        children: [
          _trackList(playlist, list, playing),
          EditorArtistTab(playlistId: _id, artistName: artistName),
        ],
      );
    } else {
      body = _trackList(playlist, list, playing);
    }

    return PopScope(
      canPop: !_hasUnsaved && !_smartReorder,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // La réorganisation se présente comme une page : le retour la quitte.
        _smartReorder ? _toggleSmartReorder() : _confirmLeave();
      },
      child: DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            title: _barTitle(playlist, tabbed: tabbed),
            actions: [
              // Texte plafonné comme le titre de la barre : à 200 %, le bouton
              // poussait la barre hors de l'écran.
              MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.34,
                child: TextButton(
                  onPressed: _hasUnsaved && !_saving ? _commit : null,
                  child: _saving
                      ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Enregistrer'),
                ),
              ),
            ],
            bottom: tabbed ? const TabBar(tabs: [Tab(text: 'Titres'), Tab(text: 'Artiste')]) : null,
          ),
          body: body,
          bottomNavigationBar: MiniPlayer(onOpen: _goToPlayer),
        ),
      ),
    );
  }
}
