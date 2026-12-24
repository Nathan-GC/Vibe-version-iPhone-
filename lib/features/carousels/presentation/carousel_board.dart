import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/name_dialog.dart';
import '../../../core/shared/widgets/playlist_card.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/theme/design_system/app_spacing.dart';
import '../../../core/theme/design_system/vibe_design_system.dart';
import '../../playlists/presentation/editor/playlist_editor_screen.dart';
import '../data/carousel_providers.dart';
import '../data/carousel_repository.dart';

/// Une carte d'un carrousel. [subtitle] nul : le nombre de titres.
typedef CarouselEntry = ({Playlist playlist, String? subtitle});

/// Carrousel en cours de modification (un seul par onglet), hors du tableau pour
/// qu'un menu puisse en créer un et l'ouvrir aussitôt.
class CarouselEditing extends Notifier<String?> {
  CarouselEditing(this.kind);

  final CarouselKind kind;

  /// Carrousel à amener à l'écran dès qu'il est affiché.
  String? reveal;

  @override
  String? build() => null;

  void edit(String? carouselId) => state = carouselId;
}

final editingCarouselProvider = NotifierProvider.family<CarouselEditing, String?, CarouselKind>(CarouselEditing.new);

/// Demande un nom, crée le carrousel en dernier et l'ouvre en modification.
Future<void> createCarousel(BuildContext context, WidgetRef ref, CarouselKind kind, {required String hint}) async {
  final CarouselRepository repository = ref.read(carouselRepositoryProvider);
  final CarouselEditing editing = ref.read(editingCarouselProvider(kind).notifier);
  final String? title = await askName(context, title: 'Nouveau carrousel', confirmLabel: 'Créer', hint: hint);
  if (title == null) return;
  final Carousel created = await repository.create(kind: kind, title: title);
  editing.reveal = created.id;
  editing.edit(created.id);
}

/// Tableau vertical des carrousels d'une nature, commun à Espace et Découverte.
///
/// Appui = lecture, appui long = page d'édition, engrenage = modification d'un
/// carrousel (renommer, déplacer, supprimer, glisser ou retirer les cartes,
/// carré « + »).
class CarouselBoard extends ConsumerStatefulWidget {
  const CarouselBoard({
    super.key,
    required this.kind,
    required this.entriesOf,
    required this.onAdd,
    required this.createHint,
    this.emptyState,
    this.header,
  });

  final CarouselKind kind;

  /// Cartes d'un carrousel. Appelée pendant la construction : elle peut observer
  /// des providers. [editing] permet de montrer des cartes cachées sinon.
  final AsyncValue<List<CarouselEntry>> Function(WidgetRef ref, String carouselId, {required bool editing}) entriesOf;

  /// Le carré « + ».
  final Future<void> Function(BuildContext context, Carousel carousel) onAdd;

  /// Exemple affiché dans la boîte de création.
  final String createHint;

  /// Affiché quand aucun carrousel de cette nature n'existe. Il porte alors son
  /// propre bouton de création : celui du bas disparaît.
  final Widget? emptyState;

  /// Avant les carrousels, et qui défile avec eux. Il reste là quand ils ne sont
  /// pas lus : ce qu'il ouvre ne dépend pas d'eux.
  final Widget? header;

  @override
  ConsumerState<CarouselBoard> createState() => _CarouselBoardState();
}

class _CarouselBoardState extends ConsumerState<CarouselBoard> {
  final Map<String, GlobalKey> _keys = {};

  void _revealIfAsked(List<Carousel> carousels) {
    final CarouselEditing editing = ref.read(editingCarouselProvider(widget.kind).notifier);
    final String? id = editing.reveal;
    if (id == null || !carousels.any((c) => c.id == id)) return;
    editing.reveal = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final BuildContext? target = _keys[id]?.currentContext;
      if (target == null || !target.mounted) return;
      Scrollable.ensureVisible(target, alignment: 0.5, duration: const Duration(milliseconds: 250));
    });
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<Carousel>> carousels = ref.watch(carouselsProvider(widget.kind));
    final String? asked = ref.watch(editingCarouselProvider(widget.kind));
    final List<Carousel>? list = carousels.value;
    if (list == null) {
      final Widget state = Center(
        child: carousels.hasError
            ? StateMessage.error(
                'Tes carrousels n\'ont pas pu être lus.',
                onRetry: () => ref.invalidate(carouselsProvider(widget.kind)),
              )
            : const CircularProgressIndicator(),
      );
      if (widget.header == null) return state;
      return Column(
        children: [
          const SizedBox(height: AppSpacing.s),
          widget.header!,
          Expanded(child: state),
        ],
      );
    }
    _revealIfAsked(list);
    // Carrousel supprimé : plus rien n'est en modification.
    final String? editing = list.any((c) => c.id == asked) ? asked : null;

    return PopScope(
      canPop: editing == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(editingCarouselProvider(widget.kind).notifier).edit(null);
      },
      // Seuls les carrousels proches de l'écran sont construits. En
      // modification ils le sont tous : un carrousel créé ou déplacé doit être
      // atteint même loin de l'écran.
      child: ListView(
        padding: const EdgeInsets.only(top: AppSpacing.s, bottom: AppSpacing.l),
        scrollCacheExtent: editing == null ? null : const ScrollCacheExtent.pixels(1e6),
        children: [
          if (widget.header != null) widget.header!,
          if (list.isEmpty && widget.emptyState != null) widget.emptyState!,
          for (int i = 0; i < list.length; i++)
            KeyedSubtree(
              key: _keys.putIfAbsent(list[i].id, GlobalKey.new),
              child: _CarouselSection(
                key: ValueKey('carousel-${list[i].id}'),
                board: widget,
                carousel: list[i],
                editing: list[i].id == editing,
                index: i,
                isLast: i == list.length - 1,
              ),
            ),
          if (list.isNotEmpty || widget.emptyState == null) ...[
            const SizedBox(height: AppSpacing.m),
            Center(
              child: OutlinedButton.icon(
                onPressed: () => createCarousel(context, ref, widget.kind, hint: widget.createHint),
                icon: const Icon(Icons.add),
                label: const Text('Créer un carrousel'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum _Action { rename, delete }

class _CarouselSection extends ConsumerStatefulWidget {
  const _CarouselSection({
    super.key,
    required this.board,
    required this.carousel,
    required this.editing,
    required this.index,
    required this.isLast,
  });

  final CarouselBoard board;
  final Carousel carousel;
  final bool editing;
  final int index;
  final bool isLast;

  @override
  ConsumerState<_CarouselSection> createState() => _CarouselSectionState();
}

class _CarouselSectionState extends ConsumerState<_CarouselSection> {
  /// Partagé par les deux listes (normale et modification) : la position de
  /// défilement survit au passage de l'une à l'autre, avec la clé de stockage.
  final ScrollController _scroll = ScrollController();

  /// Ordre déposé, affiché tout de suite : sans lui, la carte revenait à son
  /// ancienne place le temps que le flux Drift réémette après l'écriture.
  List<String>? _droppedIds;

  /// Monté ou descendu : l'écran suit, sinon ses boutons sortent de la vue.
  @override
  void didUpdateWidget(_CarouselSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.editing || widget.index == oldWidget.index) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 0.5, duration: const Duration(milliseconds: 250));
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Carousel get _carousel => widget.carousel;
  bool get _isDefault => _carousel.id == kMyPlaylistsCarouselId;
  CarouselRepository get _repository => ref.read(carouselRepositoryProvider);

  List<CarouselEntry> _ordered(List<CarouselEntry> fromDb) {
    final List<String>? dropped = _droppedIds;
    if (dropped == null) return fromDb;
    final Map<String, CarouselEntry> byId = {for (final CarouselEntry e in fromDb) e.playlist.id: e};
    // Base rattrapée, ou carte ajoutée / retirée entre-temps : la base fait foi.
    if (dropped.length != fromDb.length ||
        !dropped.every(byId.containsKey) ||
        listEquals(dropped, byId.keys.toList())) {
      _droppedIds = null;
      return fromDb;
    }
    return [for (final String id in dropped) byId[id]!];
  }

  Future<void> _run(_Action action) async {
    final CarouselRepository repository = _repository;
    switch (action) {
      case _Action.rename:
        final String? title = await askName(context,
            title: 'Renommer le carrousel',
            confirmLabel: 'Enregistrer',
            hint: widget.board.createHint,
            initial: _carousel.title);
        if (title != null) await repository.rename(_carousel.id, title);
      case _Action.delete:
        final String kept = widget.board.kind == CarouselKind.playlists
            ? 'Tes playlists ne sont pas supprimées : celles qui ne sont rangées nulle part ailleurs retournent '
                'dans « Mes playlists ».'
            : 'Tes artistes et leurs titres restent dans ta bibliothèque.';
        final bool? confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Supprimer « ${_carousel.title} » ?'),
            content: Text(kept),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
              TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Supprimer')),
            ],
          ),
        );
        if (confirmed == true) await repository.delete(_carousel.id);
    }
  }

  /// Marge du bloc plus retrait intérieur = 16 dp dans les deux cas : entrer en
  /// modification ne décale rien, seul le fond apparaît. Hors modification, les
  /// cartes défilent jusqu'au bord de l'écran.
  double get _margin => widget.editing ? AppSpacing.s : 0;
  double get _inset => AppSpacing.m - _margin;

  Widget _header(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(left: _inset, right: AppSpacing.s - _margin),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(_carousel.title,
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
              ),
            ),
            if (!widget.editing)
              IconButton(
                icon: const Icon(Icons.settings_outlined, size: 20),
                color: theme.colorScheme.onSurfaceVariant,
                tooltip: 'Modifier le carrousel ${_carousel.title}',
                onPressed: () => ref.read(editingCarouselProvider(widget.board.kind).notifier).edit(_carousel.id),
              ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    return Padding(
      // À droite, « Terminé » s'aligne avec les cartes, pas avec le bord du bloc.
      padding: const EdgeInsets.only(right: AppSpacing.s, bottom: AppSpacing.s),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: AppSpacing.xs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Renommer le carrousel',
                onPressed: () => _run(_Action.rename),
              ),
              IconButton(
                icon: const Icon(Icons.arrow_upward),
                tooltip: 'Monter le carrousel',
                onPressed: widget.index == 0 ? null : () => _repository.move(_carousel.id, up: true),
              ),
              IconButton(
                icon: const Icon(Icons.arrow_downward),
                tooltip: 'Descendre le carrousel',
                onPressed: widget.isLast ? null : () => _repository.move(_carousel.id, up: false),
              ),
              if (!_isDefault)
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Supprimer le carrousel',
                  onPressed: () => _run(_Action.delete),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: AppSpacing.s),
            child: FilledButton(
              onPressed: () => ref.read(editingCarouselProvider(widget.board.kind).notifier).edit(null),
              child: const Text('Terminé'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, CarouselEntry entry) {
    final Playlist playlist = entry.playlist;
    return PlaylistCard(
      playlist: playlist,
      subtitle: entry.subtitle,
      onTap: widget.editing ? null : () => playPlaylistAndNavigate(context, ref, playlist),
      onLongPress: widget.editing ? null : () => context.push(PlaylistEditorScreen.locationFor(playlist.id)),
    );
  }

  Widget _editableCard(BuildContext context, CarouselEntry entry, {required int? dragIndex, required bool removable}) {
    Widget card = _card(context, entry);
    if (dragIndex != null) card = ReorderableDelayedDragStartListener(index: dragIndex, child: card);
    return Stack(
      children: [
        card,
        if (removable)
          Positioned(
            top: 0,
            right: 0,
            child: _RemoveButton(
              title: entry.playlist.title,
              onPressed: () => _repository.remove(_carousel.id, entry.playlist.id),
            ),
          ),
      ],
    );
  }

  Widget _addTile() => _AddTile(
        carouselTitle: _carousel.title,
        onTap: () => widget.board.onAdd(context, _carousel),
      );

  Widget _row(BuildContext context, List<CarouselEntry> entries) {
    final bool editing = widget.editing;
    // « Mes playlists » reprend d'office ce qui n'est rangé nulle part : la
    // croix n'y a de sens que pour une playlist aussi rangée ailleurs.
    final Set<String>? elsewhere =
        editing && _isDefault ? ref.watch(carouselIdsElsewhereProvider(_carousel.id)).value ?? const {} : null;
    bool removable(CarouselEntry e) => elsewhere == null || elsewhere.contains(e.playlist.id);
    final EdgeInsets padding = EdgeInsets.symmetric(horizontal: _inset);
    const EdgeInsets gap = EdgeInsets.only(right: AppSpacing.m);

    // L'ordre des artistes est calculé : rien à glisser.
    if (editing && widget.board.kind == CarouselKind.playlists && entries.isNotEmpty) {
      return ReorderableListView.builder(
        scrollController: _scroll,
        scrollDirection: Axis.horizontal,
        padding: padding,
        buildDefaultDragHandles: false,
        // Sans fond : l'aperçu par défaut pose un rectangle opaque derrière la carte.
        proxyDecorator: (child, _, __) =>
            Material(type: MaterialType.transparency, child: Transform.scale(scale: 1.04, child: child)),
        itemCount: entries.length,
        footer: _addTile(),
        onReorderItem: (oldIndex, newIndex) {
          final List<String> ids = [for (final CarouselEntry e in entries) e.playlist.id];
          ids.insert(newIndex, ids.removeAt(oldIndex));
          setState(() => _droppedIds = ids);
          _repository.reorder(_carousel.id, ids);
        },
        itemBuilder: (context, index) => Padding(
          key: ValueKey(entries[index].playlist.id),
          padding: gap,
          child: _editableCard(context, entries[index], dragIndex: index, removable: removable(entries[index])),
        ),
      );
    }
    final bool withAddTile = editing || entries.isEmpty;
    return ListView.builder(
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      padding: padding,
      itemCount: entries.length + (withAddTile ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == entries.length) return _addTile();
        final CarouselEntry entry = entries[index];
        return Padding(
          key: ValueKey(entry.playlist.id),
          padding: gap,
          child: editing
              ? _editableCard(context, entry, dragIndex: null, removable: removable(entry))
              : _card(context, entry),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<CarouselEntry>? entries = widget.board.entriesOf(ref, _carousel.id, editing: widget.editing).value;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: _margin, vertical: AppSpacing.xs),
      child: Material(
        color: widget.editing ? scheme.surfaceContainerHigh : Colors.transparent,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.card)),
        clipBehavior: widget.editing ? Clip.antiAlias : Clip.none,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context),
              if (widget.editing) _actions(context),
              const SizedBox(height: AppSpacing.xs),
              SizedBox(
                height: PlaylistCard.heightOf(context),
                // Pas encore lu : la place reste, sans carré « + » qui clignote.
                child: entries == null
                    ? null
                    : KeyedSubtree(
                        key: PageStorageKey<String>('carousel-row-${_carousel.id}'),
                        child: _row(context, _ordered(entries)),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Croix d'une carte en modification : pastille de 28 dp, cible de 48 dp.
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({required this.title, required this.onPressed});

  final String title;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: 'Retirer $title du carrousel',
      padding: const EdgeInsets.all(10),
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      onPressed: onPressed,
      icon: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: scheme.surface.withValues(alpha: 0.92),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: SizedBox.square(dimension: 28, child: Icon(Icons.close, size: 16, color: scheme.onSurface)),
      ),
    );
  }
}

/// Carré noir « + », au format d'une pochette.
class _AddTile extends StatelessWidget {
  const _AddTile({required this.carouselTitle, required this.onTap});

  final String carouselTitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    const BorderRadius radius = BorderRadius.all(Radius.circular(AppRadii.card));
    return Align(
      alignment: Alignment.topLeft,
      child: Semantics(
        button: true,
        label: 'Ajouter au carrousel $carouselTitle',
        excludeSemantics: true,
        onTap: onTap,
        child: SizedBox(
          width: PlaylistCard.defaultWidth,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: PlaylistCard.defaultWidth,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: radius,
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: const Center(child: Icon(Icons.add, color: Colors.white, size: 36)),
                ),
                const SizedBox(height: AppSpacing.s),
                Text('Ajouter', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
