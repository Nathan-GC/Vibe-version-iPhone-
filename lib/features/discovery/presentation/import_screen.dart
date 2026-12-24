import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/shared/widgets/mini_player.dart';
import '../../../core/shared/widgets/playlist_list_sheet.dart';
import '../../../core/storage/database/app_database.dart';
import '../../playlists/data/playlist_providers.dart';
import '../../playlists/data/playlist_repository.dart';
import '../../playlists/presentation/export/playlist_export_flow.dart';
import '../../playlists/presentation/export/tune_my_music_steps.dart';
import '../../playlists/presentation/import/playlist_import_flow.dart';
import 'imported_tracks_tab.dart';

enum _Operation { file, export }

/// Page « Import / Export » : fichiers de titres, export et Tune My Music (onglet « Playlists ») ;
/// titres importés et liste noire (onglet « Titres », voir [ImportedTracksTab]).
class ImportScreen extends ConsumerStatefulWidget {
  const ImportScreen({super.key});

  @override
  ConsumerState<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends ConsumerState<ImportScreen> {
  _Operation? _running;

  Future<void> _run(_Operation operation, Future<void> Function() action) async {
    setState(() => _running = operation);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> _export() async {
    final Playlist? picked = await showModalBottomSheet<Playlist>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => const _ExportChoiceSheet(),
    );
    if (picked == null || !mounted) return;
    await PlaylistExportFlow.run(context, ref, picked);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Import / Export'),
          bottom: const TabBar(tabs: [Tab(text: 'Playlists'), Tab(text: 'Titres')]),
        ),
        body: TabBarView(children: [_playlists(context), const _VisibleTab(index: 1, child: ImportedTracksTab())]),
        bottomNavigationBar: const MiniPlayer(),
      ),
    );
  }

  Widget _icon(_Operation operation, IconData icon) => _running == operation
      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
      : Icon(icon);

  Widget _playlists(BuildContext context) {
    final TextTheme texts = Theme.of(context).textTheme;
    final bool busy = _running != null;
    Widget title(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(text, style: texts.titleMedium),
        );
    Widget paragraph(String text, {TextStyle? style}) =>
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(text, style: style));
    const Widget divider = Divider(height: 32);
    Widget guide(String title, List<String> steps) => ExpansionTile(
          key: PageStorageKey(title),
          title: Text(title),
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          children: [NumberedSteps(steps)],
        );

    return AbsorbPointer(
      absorbing: busy,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          title('Importer une playlist'),
          paragraph(
            'Choisis un fichier qui contient des titres : l\'app en fait une playlist. Les titres absents de ton '
            'téléphone restent grisés, puis rejoignent la playlist quand tu ajoutes leur fichier.',
          ),
          FilledButton.icon(
            icon: _icon(_Operation.file, Icons.file_open_outlined),
            label: const Text('Choisir un fichier'),
            onPressed: busy ? null : () => _run(_Operation.file, () => PlaylistImportFlow.pickAndImport(context, ref)),
          ),
          const SizedBox(height: 8),
          Text('Vibe (.json), spotDL (.spotdl), Tune My Music et tableurs (.csv), .m3u, .m3u8, .txt',
              style: texts.bodySmall),
          divider,
          title('Exporter une playlist'),
          paragraph('Pour un ami qui a Vibe, ou vers Spotify, Deezer, Apple Music… avec Tune My Music.'),
          OutlinedButton.icon(
            icon: _icon(_Operation.export, Icons.ios_share),
            label: const Text('Choisir une playlist'),
            onPressed: busy ? null : () => _run(_Operation.export, _export),
          ),
          divider,
          title('Tune My Music'),
          paragraph('Ce site transfère les playlists d\'un service à l\'autre, gratuitement jusqu\'à 500 titres.'),
          guide('De Vibe vers Spotify, Deezer…', const [
            'Exporte ta playlist avec le bouton au-dessus, au format « Tune My Music (.csv) ».',
            ...kFromVibeSteps,
          ]),
          guide('De Spotify, Deezer… vers Vibe', kToVibeSteps),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('Ouvrir Tune My Music'),
            onPressed: busy ? null : () => PlaylistExportFlow.openTuneMyMusic(ScaffoldMessenger.of(context)),
          ),
        ],
      ),
    );
  }
}

/// Onglet gardé en mémoire : caché, ses flux sont mis en pause (Riverpod suit [TickerMode]).
class _VisibleTab extends StatelessWidget {
  const _VisibleTab({required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Animation<double> position = DefaultTabController.of(context).animation!;
    return AnimatedBuilder(
      animation: position,
      // Visible dès que le glissement commence.
      builder: (_, child) => TickerMode(enabled: (position.value - index).abs() < 1, child: child!),
      child: child,
    );
  }
}

/// Toutes les playlists : celles de l'app, celles de l'utilisateur, celles d'artiste.
class _ExportChoiceSheet extends ConsumerWidget {
  const _ExportChoiceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    String key(Playlist p) {
      final int group = isSystemPlaylist(p) ? 0 : (p.artistKey == null ? 1 : 2);
      return '$group${p.title.toLowerCase()}';
    }

    final List<Playlist>? all = ref.watch(allPlaylistsProvider).value;
    return PlaylistListSheet(
      title: 'Exporter une playlist',
      playlists: all == null ? null : ([...all]..sort((a, b) => key(a).compareTo(key(b)))),
      itemBuilder: (playlist) => PlaylistRow(
        key: ValueKey(playlist.id),
        playlist: playlist,
        note: playlist.artistKey == null ? null : 'Artiste',
        onTap: () => Navigator.of(context).pop(playlist),
      ),
    );
  }
}
