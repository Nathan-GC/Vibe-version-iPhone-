import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:vibe_power/vibe_power.dart';

import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/platform/app_platform.dart';
import '../../../../core/playlist_manifest/playlist_manifest.dart';
import '../../../../core/playlist_manifest/tune_my_music_csv.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../data/playlist_manifest_service.dart';
import '../../data/playlist_providers.dart';
import 'tune_my_music_steps.dart';

enum _Format {
  json('application/json'),
  csv('text/csv');

  const _Format(this.mimeType);

  final String mimeType;
}

/// Export d'une playlist, système et d'artiste comprises : fichier Vibe ou CSV pour Tune My Music.
class PlaylistExportFlow {
  const PlaylistExportFlow._();

  /// En français, comme l'app : elle cite les libellés du site.
  static const String _tuneMyMusicUrl = 'https://www.tunemymusic.com/fr/transfer';

  /// `false`, avec un message, si rien n'a pu ouvrir l'adresse.
  static Future<bool> openTuneMyMusic(ScaffoldMessengerState messenger) async {
    bool opened = false;
    try {
      opened = await VibePower.openUrl(_tuneMyMusicUrl);
    } catch (error, stack) {
      // Sans module natif, même repli que sans navigateur.
      recordError('Export', error, stack);
    }
    if (!opened) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Impossible d\'ouvrir le navigateur. Adresse : tunemymusic.com')),
      );
    }
    return opened;
  }

  static Future<void> run(BuildContext context, WidgetRef ref, Playlist playlist) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PlaylistManifestService service = ref.read(playlistManifestServiceProvider);
    try {
      await _export(context, messenger, service, playlist);
    } catch (error, stack) {
      // Lecture ou enregistrement refusé. Une annulation n'arrive pas ici : le sélecteur renvoie alors null.
      recordError('Export', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text('Export impossible')));
    }
  }

  static Future<void> _export(
    BuildContext context,
    ScaffoldMessengerState messenger,
    PlaylistManifestService service,
    Playlist playlist,
  ) async {
    // Lue une fois : le compte annoncé et le fichier écrit viennent de la même lecture.
    final PlaylistManifest manifest = await service.buildManifest(playlist.id);
    final int tracks = manifest.tracks.length;
    if (!context.mounted) return;

    final _Format? format = await showModalBottomSheet<_Format>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _FormatSheet(playlistTitle: playlist.title, trackCount: tracks),
    );
    if (format == null) return;
    if (format == _Format.csv && tracks == 0) {
      messenger.showSnackBar(const SnackBar(content: Text('Cette playlist est vide.')));
      return;
    }

    final List<String> contents = format == _Format.csv
        ? PlaylistManifestService.tuneMyMusicCsv(manifest)
        : [PlaylistManifestService.manifestJson(manifest)];
    final List<(String, Uint8List)> files = [
      for (final (int i, String content) in contents.indexed)
        (
          PlaylistManifestService.exportFileNameFor(playlist.title,
              extension: format.name, part: i + 1, parts: contents.length),
          utf8.encode(content),
        ),
    ];

    int saved = 0;
    for (final (String name, Uint8List bytes) in files) {
      final Uri? uri;
      try {
        uri = await FilePicker.saveFile(
          fileName: name,
          bytes: bytes,
          mimeType: format.mimeType,
          dialogTitle: 'Exporter « ${playlist.title} »',
        );
      } catch (error, stack) {
        if (!AppPlatform.isIOS) rethrow;
        recordError('Export', error, stack);
        await _saveToFilesApp(messenger, files);
        return;
      }
      if (uri == null) {
        if (saved > 0) {
          messenger.showSnackBar(SnackBar(
            content: Text('$saved ${saved > 1 ? 'fichiers' : 'fichier'} sur ${files.length} '
                '${saved > 1 ? 'enregistrés' : 'enregistré'}.'),
          ));
        }
        return;
      }
      saved++;
    }
    if (format == _Format.csv && context.mounted) {
      // Sans attendre sa fermeture : l'export est fini, la page ne doit plus se dire occupée.
      unawaited(showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _SiteStepsSheet(playlistTitle: playlist.title, files: files.length),
      ));
    } else {
      messenger.showSnackBar(SnackBar(content: Text('« ${playlist.title} » exportée.')));
    }
  }

  /// iOS : le dossier Documents de l'app se voit dans l'app Fichiers
  /// (`UIFileSharingEnabled`). Quand la fenêtre d'enregistrement échoue, l'export y
  /// va, et le message dit où plutôt que de donner le chemin interne de l'app.
  static Future<void> _saveToFilesApp(ScaffoldMessengerState messenger, List<(String, Uint8List)> files) async {
    final Directory documents = await getApplicationDocumentsDirectory();
    final Directory exports = await Directory(p.join(documents.path, 'exports')).create(recursive: true);
    for (final (String name, Uint8List bytes) in files) {
      await File(p.join(exports.path, name)).writeAsBytes(bytes);
    }
    messenger.showSnackBar(SnackBar(
      content: Text('Exportée dans Fichiers › Sur mon iPhone › Vibe › exports'
          '${files.length > 1 ? '' : ' › ${files.single.$1}'}'),
    ));
  }
}

class _FormatSheet extends StatelessWidget {
  const _FormatSheet({required this.playlistTitle, required this.trackCount});

  final String playlistTitle;
  final int trackCount;

  @override
  Widget build(BuildContext context) {
    final int files = (trackCount / kTuneMyMusicMaxTracks).ceil();
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Exporter « $playlistTitle »', style: Theme.of(context).textTheme.titleLarge),
            ),
            ListTile(
              leading: const Icon(Icons.save_alt),
              title: const Text('Fichier Vibe (.json)'),
              subtitle: const Text('Pour un ami qui a l\'app, ou comme copie de sauvegarde.'),
              onTap: () => Navigator.of(context).pop(_Format.json),
            ),
            ListTile(
              leading: const Icon(Icons.table_chart_outlined),
              title: const Text('Tune My Music (.csv)'),
              subtitle: Text(
                'Pour l\'envoyer vers Spotify, Deezer, Apple Music…'
                '${files > 1 ? '\n$files fichiers : le site accepte $kTuneMyMusicMaxTracks titres à la fois '
                    'gratuitement.' : ''}',
              ),
              onTap: () => Navigator.of(context).pop(_Format.csv),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ce qu'il reste à faire après un export pour Tune My Music. Elle reste ouverte pendant qu'on est sur le site :
/// on y revient entre deux étapes.
class _SiteStepsSheet extends StatelessWidget {
  const _SiteStepsSheet({required this.playlistTitle, required this.files});

  final String playlistTitle;
  final int files;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '« $playlistTitle » est exportée${files > 1 ? ' en $files fichiers' : ''}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Pour l\'envoyer vers Spotify, Deezer… :'),
            ),
            NumberedSteps([...kFromVibeSteps, if (files > 1) 'Recommence avec chaque fichier.']),
            const SizedBox(height: 8),
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('Ouvrir Tune My Music'),
              onPressed: () async {
                final bool opened = await PlaylistExportFlow.openTuneMyMusic(ScaffoldMessenger.of(context));
                // La feuille cacherait le message.
                if (!opened && context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ),
    );
  }
}
