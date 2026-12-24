import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/name_dialog.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../carousels/data/carousel_providers.dart';
import '../../carousels/presentation/carousel_board.dart';
import '../../carousels/presentation/playlist_picker_sheet.dart';
import '../data/playlist_providers.dart';
import '../data/playlist_repository.dart';
import 'editor/playlist_editor_screen.dart';
import 'import/playlist_import_flow.dart';

const String _carouselHint = 'Ex. : Pour la route';

/// Tab 3 : les playlists, rangées dans des carrousels. Accès à la bibliothèque,
/// au nettoyage et aux paramètres.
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
          IconButton(
            icon: const Icon(Icons.folder_outlined),
            tooltip: 'Bibliothèque',
            onPressed: () => context.push('/space/library'),
          ),
          IconButton(
            icon: const Icon(Icons.cleaning_services_outlined),
            tooltip: 'Nettoyage du stockage',
            onPressed: () => context.push('/space/cleanup'),
          ),
        ],
      ),
      body: const CarouselBoard(
        kind: CarouselKind.playlists,
        entriesOf: _entries,
        onAdd: showPlaylistPickerSheet,
        createHint: _carouselHint,
      ),
    );
  }
}

enum _AddAction { playlist, importFile, carousel }
