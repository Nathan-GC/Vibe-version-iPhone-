import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../../core/shared/widgets/track_row.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../domain/playlist_editor_entry.dart';
import 'editor_hidden_tracks.dart';
import 'editor_track_row.dart';

/// Saisit la ligne dès que le doigt se pose. Le geste d'origine attend un
/// mouvement : tenir la poignée sans bouger laissait gagner l'appui long de la
/// ligne, qui ouvrait les actions du titre.
class _DragHandle extends ReorderableDragStartListener {
  const _DragHandle({required super.index, required super.child});

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      DelayedMultiDragGestureRecognizer(delay: Duration.zero, debugOwner: this);
}

/// La page des titres, en un seul défilement : en-tête, recherche, titres
/// déplaçables, puis titres masqués. L'état reste dans l'écran.
class EditorTrackList extends StatelessWidget {
  const EditorTrackList({
    super.key,
    required this.controller,
    required this.header,
    required this.searchField,
    required this.visible,
    required this.hidden,
    required this.reorderable,
    required this.emptyMessage,
    required this.currentTrackId,
    required this.isPlaying,
    required this.onReorder,
    required this.onTap,
    required this.onLongPress,
    required this.onShow,
  });

  final ScrollController controller;
  final Widget? header;
  final Widget? searchField;
  final List<PlaylistEditorEntry> visible;
  final List<PlaylistEditorEntry> hidden;

  /// Faux pendant une recherche : déplacer dans une liste filtrée n'aurait pas
  /// de sens dans la playlist complète.
  final bool reorderable;

  /// Affiché quand [visible] et [hidden] sont vides.
  final String emptyMessage;
  final String? currentTrackId;
  final bool isPlaying;

  /// Indices dans [visible], le second après retrait de l'élément.
  final void Function(int oldIndex, int newIndex) onReorder;
  final ValueChanged<PlaylistEditorEntry> onTap;
  final ValueChanged<PlaylistEditorEntry> onLongPress;
  final ValueChanged<PlaylistEditorEntry> onShow;

  Widget _row(PlaylistEditorEntry entry, {Widget? trailing}) => EditorTrackRow(
        key: ValueKey(entry.key),
        entry: entry,
        isCurrent: entry.track != null && entry.track!.id == currentTrackId,
        isPlaying: isPlaying,
        onTap: () => onTap(entry),
        onLongPress: () => onLongPress(entry),
        trailing: trailing,
      );

  /// Poignée dédiée : l'appui long de la ligne ouvre déjà les actions. Les
  /// actions « Monter » / « Descendre » remplacent le glissé avec un lecteur
  /// d'écran.
  Widget _handle(int index) => _DragHandle(
        index: index,
        child: Semantics(
          label: 'Déplacer « ${visible[index].title} »',
          customSemanticsActions: {
            if (index > 0) const CustomSemanticsAction(label: 'Monter'): () => onReorder(index, index - 1),
            if (index < visible.length - 1)
              const CustomSemanticsAction(label: 'Descendre'): () => onReorder(index, index + 1),
          },
          // Fond transparent : toute la zone de 48 dp saisit, pas la seule icône.
          child: const ColoredBox(
            color: Colors.transparent,
            child: SizedBox.square(dimension: 48, child: Icon(Icons.drag_handle)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final double extent = TrackRow.extentOf(context);
    final Color dragged = Theme.of(context).colorScheme.surfaceContainerHigh;
    return FastScrollbar(
      controller: controller,
      child: CustomScrollView(
        controller: controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(child: header),
          if (searchField != null)
            SliverToBoxAdapter(
              child: Padding(
                padding:
                    EdgeInsets.fromLTRB(AppSpacing.m, header == null ? AppSpacing.s : 0, AppSpacing.m, AppSpacing.s),
                child: searchField,
              ),
            ),
          if (visible.isEmpty && hidden.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Text(emptyMessage, textAlign: TextAlign.center),
              ),
            )
          else if (reorderable)
            SliverReorderableList(
              itemCount: visible.length,
              itemExtent: extent,
              onReorderItem: onReorder,
              proxyDecorator: (child, index, animation) => Material(elevation: 4, color: dragged, child: child),
              itemBuilder: (context, index) => _row(visible[index], trailing: _handle(index)),
            )
          else
            SliverFixedExtentList.builder(
              itemCount: visible.length,
              itemExtent: extent,
              itemBuilder: (context, index) => _row(visible[index]),
            ),
          if (hidden.isNotEmpty) EditorHiddenTracksSliver(entries: hidden, onShow: onShow, onLongPress: onLongPress),
          SliverPadding(padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.s)),
        ],
      ),
    );
  }
}
