import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/shared/text/french_count.dart';
import '../../../core/shared/widgets/name_dialog.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import '../../../core/theme/design_system/app_spacing.dart';
import '../../../core/theme/design_system/vibe_design_system.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../carousels/data/carousel_providers.dart';
import '../../carousels/presentation/carousel_board.dart';
import '../../carousels/presentation/playlist_picker_sheet.dart';
import '../data/playlist_providers.dart';
import '../data/playlist_repository.dart';
import 'editor/playlist_editor_screen.dart';
import 'import/playlist_import_flow.dart';

const String _carouselHint = 'Ex. : Pour la route';

/// Nombre de titres de la bibliothèque, compté en base sans les charger.
final libraryTrackCountProvider = StreamProvider.autoDispose<int>((ref) {
  final AppDatabase db = ref.watch(appDatabaseProvider);
  return db
      .customSelect('SELECT COUNT(*) AS n FROM tracks', readsFrom: {db.tracks})
      .map((row) => row.read<int>('n'))
      .watchSingle();
});

/// Tab 3 : les playlists, rangées dans des carrousels. Accès à la bibliothèque,
/// au nettoyage (deux tuiles) et aux paramètres.
class PersonalSpaceScreen extends ConsumerWidget {
  const PersonalSpaceScreen({super.key});

  Future<void> _createPlaylist(BuildContext context, WidgetRef ref) async {
    final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
    final String? title =
        await askName(context, title: 'Nouvelle playlist', confirmLabel: 'Créer', hint: 'Nom de la playlist');
    if (title == null) return;
    final Playlist created = await playlists.createEmpty(title: title, vibeStyle: VibePreset.newOled);
    if (context.mounted) context.push(PlaylistEditorScreen.locationFor(created.id));
  }

  static AsyncValue<List<CarouselEntry>> _entries(WidgetRef ref, String carouselId, {required bool editing}) =>
      ref.watch(carouselPlaylistsProvider(carouselId)).whenData(
            (playlists) => [for (final Playlist p in playlists) (playlist: p, subtitle: null)],
          );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: 'Paramètres',
          onPressed: () => context.push('/settings'),
        ),
        title: const Text('Mon espace'),
        actions: [
          PopupMenuButton<_AddAction>(
            icon: const Icon(Icons.add),
            tooltip: 'Ajouter',
            onSelected: (action) => switch (action) {
              _AddAction.playlist => _createPlaylist(context, ref),
              _AddAction.importFile => PlaylistImportFlow.pickAndImport(context, ref),
              _AddAction.carousel => createCarousel(context, ref, CarouselKind.playlists, hint: _carouselHint),
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _AddAction.playlist,
                child: ListTile(leading: Icon(Icons.playlist_add), title: Text('Nouvelle playlist')),
              ),
              PopupMenuItem(
                value: _AddAction.importFile,
                child: ListTile(leading: Icon(Icons.file_open_outlined), title: Text('Importer une playlist')),
              ),
              PopupMenuItem(
                value: _AddAction.carousel,
                child: ListTile(leading: Icon(Icons.view_carousel_outlined), title: Text('Nouveau carrousel')),
              ),
            ],
          ),
        ],
      ),
      body: const CarouselBoard(
        kind: CarouselKind.playlists,
        entriesOf: _entries,
        onAdd: showPlaylistPickerSheet,
        createHint: _carouselHint,
        header: _Shortcuts(),
      ),
    );
  }
}

enum _AddAction { playlist, importFile, carousel }

/// « Bibliothèque » et « Nettoyage », en haut de la page.
class _Shortcuts extends ConsumerWidget {
  const _Shortcuts();

  static const double _iconSize = 24;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int? count = ref.watch(libraryTrackCountProvider).value;
    final Widget library = _ShortcutTile(
      icon: Icons.folder_outlined,
      title: 'Bibliothèque',
      subtitle: count == null ? '' : countOf(count, 'titre'),
      onTap: () => context.push('/space/library'),
    );
    final Widget cleanup = _ShortcutTile(
      icon: Icons.cleaning_services_outlined,
      title: 'Nettoyage',
      subtitle: 'Titres sans playlist',
      onTap: () => context.push('/space/cleanup'),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.m, 0, AppSpacing.m, AppSpacing.s),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Empilées dès qu'un nom ne tiendrait plus sur la moitié de la page.
          final double room = (constraints.maxWidth - AppSpacing.s) / 2 - _iconSize - AppSpacing.s * 3;
          final TextPainter painter = TextPainter(
            textDirection: TextDirection.ltr,
            textScaler: MediaQuery.textScalerOf(context),
          );
          bool fits(String word) {
            painter
              ..text = TextSpan(text: word, style: Theme.of(context).textTheme.titleMedium)
              ..layout();
            return painter.width <= room;
          }

          final bool sideBySide = fits('Bibliothèque') && fits('Nettoyage');
          painter.dispose();
          if (!sideBySide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [library, const SizedBox(height: AppSpacing.s), cleanup],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: library),
                const SizedBox(width: AppSpacing.s),
                Expanded(child: cleanup),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ShortcutTile extends StatelessWidget {
  const _ShortcutTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;

  /// Vide tant qu'il n'est pas connu : sa ligne reste, la tuile ne bouge pas.
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      button: true,
      label: subtitle.isEmpty ? title : '$title, $subtitle',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.card)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.s),
              child: Row(
                children: [
                  Icon(icon, size: _Shortcuts._iconSize),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleMedium),
                        Text(subtitle, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
