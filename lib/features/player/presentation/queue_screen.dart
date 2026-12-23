import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio_engine/player_controller.dart';
import '../../../core/audio_engine/queue_controller.dart';
import '../../../core/identity/track_search.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/database/app_database.dart';
import '../widgets/waveform_indicator.dart';

/// Après un défilement manuel (doigt ou barre rapide), la liste ne se recale
/// plus sur le titre en cours pendant ce délai : on ne reprend pas la liste
/// sous le doigt de l'utilisateur.
const Duration kQueueManualScrollGrace = Duration(seconds: 5);

/// Durée du recalage animé quand le titre en cours change.
const Duration kQueueFollowDuration = Duration(milliseconds: 300);

/// Page 2 du swipe horizontal (Tab 2) : queue en lecture seule, dans l'ordre
/// de la source (pas de drag-and-drop), tap-to-play, recherche, équaliseur sur
/// la pochette du titre en cours de lecture.
class QueueScreen extends ConsumerStatefulWidget {
  const QueueScreen({super.key, required this.color});

  /// Couleur des boutons du Lecteur : la file s'affiche sur le même fond, où le
  /// texte du thème de l'app peut être illisible (noir sur noir en OLED).
  final Color color;

  @override
  ConsumerState<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends ConsumerState<QueueScreen> {
  // Ici et non dans la liste : elle est démontée à chaque relecture de la file.
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color color = widget.color;
    final AsyncValue<List<Track>> tracks = ref.watch(queueTracksProvider);
    // `value` garde l'ancienne file pendant une relecture : le champ reste là.
    final bool searchable = (tracks.value?.length ?? 0) >= kSearchFieldMinTracks;
    // Champ caché (file raccourcie) : son texte ne doit plus filtrer.
    final String query = searchable ? _search.text.trim() : '';

    // Au-dessus du SafeArea : la hauteur mesurée est celle de la page entière.
    return LayoutBuilder(
      builder: (context, page) => DefaultTextStyle.merge(
        style: TextStyle(color: color),
        child: SafeArea(
          child: _KeyboardSpace(
            pageHeight: page.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Semantics(
                    header: true,
                    child: Text(
                      'Liste de lecture',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color),
                    ),
                  ),
                ),
                if (searchable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: ListSearchField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      hintText: 'Rechercher un titre',
                      color: color,
                    ),
                  ),
                Expanded(
                  child: tracks.when(
                    data: (data) {
                      if (data.isEmpty) return const Center(child: Text("File d'attente vide."));
                      // Une liste neuve par recherche : elle démarre en haut, et
                      // revient sur le titre en cours, sans animation, une fois vidée.
                      return _QueueList(key: ValueKey(query), tracks: data, query: query, color: color);
                    },
                    loading: () => Center(child: CircularProgressIndicator(color: color)),
                    error: (error, _) => Center(child: Text('Erreur : $error')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Réserve la place du clavier sous la liste : l'onglet Lecteur n'est pas
/// redimensionné, pour que le fond animé ne saute pas. Widget à part : seul lui
/// se reconstruit pendant que le clavier monte, pas la liste filtrée.
class _KeyboardSpace extends StatelessWidget {
  const _KeyboardSpace({required this.pageHeight, required this.child});

  final double pageHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Ce qui est déjà sous la page (la barre d'onglets) n'est pas à réserver.
    final double below = MediaQuery.sizeOf(context).height - pageHeight;
    return Padding(
      padding: EdgeInsets.only(bottom: math.max(0, MediaQuery.viewInsetsOf(context).bottom - below)),
      child: child,
    );
  }
}

/// Liste des titres. Montée seulement une fois la file résolue : son
/// contrôleur démarre ainsi directement au bon décalage (titre en cours en 2e
/// ligne), sans flash en haut de liste ni animation.
class _QueueList extends ConsumerStatefulWidget {
  const _QueueList({super.key, required this.tracks, required this.query, required this.color});

  final List<Track> tracks;
  final String query;
  final Color color;

  @override
  ConsumerState<_QueueList> createState() => _QueueListState();
}

class _QueueListState extends ConsumerState<_QueueList> {
  // Contrôleur explicite : partagé par la liste et sa barre de défilement,
  // sans dépendre du PrimaryScrollController, déjà pris par la page Lecteur.
  // Créé au premier layout, quand la hauteur visible (donc la fin de file)
  // est connue.
  ScrollController? _scrollController;
  Timer? _manualScrollTimer;
  bool _recentlyScrolledByUser = false;
  // Vrai pendant nos propres animations : leurs notifications de défilement ne
  // sont pas des gestes de l'utilisateur.
  bool _programmaticScroll = false;
  // Hauteur effective d'une ligne, mise à jour à chaque build.
  double _extent = 0;

  /// Décalage qui met le titre d'index [index] en 2e ligne (le précédent juste
  /// au-dessus), borné à la fin de la file.
  double _offsetFor(int index, double maxExtent) => (math.max(0, index - 1) * _extent).clamp(0.0, maxExtent);

  int _currentIndex() {
    final String? id = ref.read(playerControllerProvider).currentTrack?.id;
    return id == null ? -1 : widget.tracks.indexWhere((t) => t.id == id);
  }

  @override
  void dispose() {
    _manualScrollTimer?.cancel();
    _scrollController?.dispose();
    super.dispose();
  }

  /// Notification d'un défilement qui ne vient pas de nous : doigt, ou barre
  /// de défilement rapide (qui déplace la position sans `dragDetails`).
  bool _onScroll(ScrollNotification notification) {
    if (_programmaticScroll || notification.depth != 0) return false;
    final bool userMoved = notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        (notification is UserScrollNotification && notification.direction != ScrollDirection.idle);
    if (userMoved) {
      _recentlyScrolledByUser = true;
      _manualScrollTimer?.cancel();
      _manualScrollTimer = Timer(kQueueManualScrollGrace, () => _recentlyScrolledByUser = false);
    }
    return false;
  }

  Future<void> _followCurrent() async {
    final ScrollController? controller = _scrollController;
    // Pendant une recherche, la liste ne suit plus le titre en cours.
    if (widget.query.isNotEmpty) return;
    if (_recentlyScrolledByUser || controller == null || !controller.hasClients) return;
    final int index = _currentIndex();
    if (index < 0) return;
    final double target = _offsetFor(index, controller.position.maxScrollExtent);
    if ((target - controller.offset).abs() < 0.5) return;
    _programmaticScroll = true;
    try {
      await controller.animateTo(target, duration: kQueueFollowDuration, curve: Curves.easeOut);
    } finally {
      _programmaticScroll = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final (String? currentId, PlaybackStatus status) = ref.watch(
      playerControllerProvider.select((s) => (s.currentTrack?.id, s.status)),
    );
    ref.listen<String?>(
      playerControllerProvider.select((s) => s.currentTrack?.id),
      (_, __) => _followCurrent(),
    );
    final List<Track> data = widget.tracks;
    final String query = widget.query;
    // Places dans la file COMPLÈTE : c'est d'elle que part la lecture.
    final List<int> shown = [
      for (int i = 0; i < data.length; i++)
        if (trackMatchesSearch(title: data[i].title, artists: data[i].artists, album: data[i].album, query: query)) i,
    ];
    // En haut de la zone : au milieu, le clavier le cacherait.
    if (shown.isEmpty) {
      return const Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('Aucun titre ne correspond à cette recherche.', textAlign: TextAlign.center),
        ),
      );
    }
    _extent = TrackRow.extentOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        _scrollController ??= ScrollController(
          initialScrollOffset: query.isNotEmpty
              ? 0
              : _offsetFor(_currentIndex(), math.max(0.0, data.length * _extent - constraints.maxHeight)),
        );
        return FastScrollbar(
          controller: _scrollController!,
          color: widget.color.withValues(alpha: 0.5),
          child: NotificationListener<ScrollNotification>(
            onNotification: _onScroll,
            child: ListView.builder(
              controller: _scrollController,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              itemExtent: _extent,
              itemCount: shown.length,
              itemBuilder: (context, row) {
                final int index = shown[row];
                final Track track = data[index];
                final bool isCurrent = currentId == track.id;

                return TrackRow.track(
                  track,
                  key: ValueKey(track.id),
                  color: widget.color,
                  isCurrent: isCurrent,
                  // En pause, rien à animer : la pochette reste dégagée.
                  coverOverlay: isCurrent && status == PlaybackStatus.playing
                      ? const WaveformIndicator(isPlaying: true, color: Colors.white)
                      : null,
                  onTap: () {
                    leaveTextField();
                    ref.read(playerControllerProvider.notifier).playTrackAt(index);
                  },
                );
              },
            ),
          ),
        );
      },
    );
  }
}
