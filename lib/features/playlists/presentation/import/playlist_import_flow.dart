import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/diagnostics/error_journal.dart';
import '../../../../core/playlist_manifest/playlist_file_reader.dart';
import '../../../../core/playlist_manifest/playlist_manifest.dart';
import '../../../../core/storage/database/app_database.dart';
import '../../../../core/storage/storage_manager/picked_file_cache.dart';
import '../../../diff/domain/diff_result.dart';
import '../../../diff/presentation/diff_modal.dart';
import '../../data/import_track_matcher.dart';
import '../../data/playlist_manifest_service.dart';
import '../../data/playlist_providers.dart';
import '../../data/playlist_repository.dart';
import '../../domain/import_match_plan.dart';
import '../editor/playlist_editor_screen.dart';
import 'import_matching_screen.dart';

/// Au-delà, c'est sans doute une vidéo choisie par erreur : la lire saturerait la mémoire.
const int _maxFileBytes = 20 * 1024 * 1024;

/// Ce qu'est devenue une playlist importée ; [linked] et [missing] ne comptent que pour [_Kind.added].
typedef _Outcome = ({_Kind kind, Playlist? playlist, int linked, int missing});

enum _Kind { added, updated, upToDate, skipped, abandoned, failed }

const _Outcome _skipped = (kind: _Kind.skipped, playlist: null, linked: 0, missing: 0);
const _Outcome _abandoned = (kind: _Kind.abandoned, playlist: null, linked: 0, missing: 0);
const _Outcome _failed = (kind: _Kind.failed, playlist: null, linked: 0, missing: 0);

const String _importImpossible = 'Import impossible, réessaie.';

String _count(int n, String noun) => '$n $noun${n > 1 ? 's' : ''}';

/// Parcours d'import d'un fichier de titres, partagé par la page Import / Export et le « + » de Mon espace :
///  1. lecture du fichier, quel que soit son format ;
///  2. playlist déjà importée (voir PlaylistRepository.findImportTarget) : comparaison puis choix ;
///  3. association automatique, puis manuelle quand le fichier ne contient qu'une playlist ;
///  4. la playlist apparaît dans « Mes playlists », titres non associés grisés.
class PlaylistImportFlow {
  PlaylistImportFlow._(BuildContext context, WidgetRef ref)
      : _messenger = ScaffoldMessenger.of(context),
        _router = GoRouter.of(context),
        _playlists = ref.read(playlistRepositoryProvider),
        _service = ref.read(playlistManifestServiceProvider);

  final ScaffoldMessengerState _messenger;
  final GoRouter _router;
  final PlaylistRepository _playlists;
  final PlaylistManifestService _service;

  static Future<void> pickAndImport(BuildContext context, WidgetRef ref) async {
    final PlaylistImportFlow flow = PlaylistImportFlow._(context, ref);
    // Android ne sait pas filtrer « .spotdl ».
    final PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(type: FileType.any);
    } catch (error, stack) {
      recordError('Import', error, stack);
      flow._show('Impossible de lire ce fichier.');
      return;
    }
    if (picked == null) return;

    final List<PlaylistManifest> manifests;
    try {
      if (await picked.length() > _maxFileBytes) {
        flow._show('Ce fichier est trop gros pour une liste de titres.');
        return;
      }
      final Uint8List bytes = await picked.readAsBytes();
      manifests = readPlaylistFile(fileName: picked.name, bytes: bytes);
    } on FormatException catch (error) {
      flow._show(error.message);
      return;
    } catch (error, stack) {
      recordError('Import', error, stack);
      flow._show('Impossible de lire ce fichier.');
      return;
    } finally {
      await clearPickedFileCache();
    }
    if (!context.mounted) return;
    if (manifests.length == 1) {
      await flow._importOne(context, manifests.single);
    } else {
      await flow._importSeveral(context, manifests);
    }
  }

  /// [open] : la playlist que le message propose d'ouvrir.
  void _show(String message, {Playlist? open}) => _messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          action: open == null
              ? null
              : SnackBarAction(
                  label: 'Ouvrir', onPressed: () => _router.push(PlaylistEditorScreen.locationFor(open.id))),
          // Un SnackBar à action reste sinon affiché indéfiniment et recouvrait la légende du mode Focus.
          persist: false,
          duration: Duration(seconds: open == null ? 4 : 6),
        ),
      );

  Future<void> _importOne(BuildContext context, PlaylistManifest manifest) async {
    final _Outcome outcome;
    try {
      final ImportTrackMatcher matcher = await _service.loadMatcher();
      if (!context.mounted) return;
      outcome = await _import(context, manifest, matcher, review: true);
    } catch (error, stack) {
      recordError('Import', error, stack);
      _show(_importImpossible);
      return;
    }
    final Playlist? playlist = outcome.playlist;
    switch (outcome.kind) {
      case _Kind.added:
        _show(
          '« ${playlist!.title} » ajoutée à Mes playlists — ${_count(outcome.linked, 'titre')}'
          '${outcome.missing > 0 ? ', ${_count(outcome.missing, 'grisé')}' : ''}.',
          open: playlist,
        );
      case _Kind.updated:
        _show('« ${playlist!.title} » mise à jour.', open: playlist);
      case _Kind.upToDate:
        _show('« ${playlist!.title} » est déjà à jour.', open: playlist);
      case _Kind.abandoned:
        _show('Import annulé.');
      case _Kind.skipped || _Kind.failed:
        break;
    }
  }

  /// Sans écran d'association : dix de suite seraient pénibles, et un titre grisé s'associe depuis la page d'édition.
  Future<void> _importSeveral(BuildContext context, List<PlaylistManifest> manifests) async {
    final List<PlaylistManifest>? selection = await showDialog<List<PlaylistManifest>>(
      context: context,
      builder: (context) => _PlaylistPickDialog(manifests: manifests),
    );
    if (selection == null) return;
    // Depuis Mon espace, rien d'autre ne montre que l'import a commencé.
    _show('Import en cours…');

    final ImportTrackMatcher matcher;
    try {
      matcher = await _service.loadMatcher();
    } catch (error, stack) {
      recordError('Import', error, stack);
      _messenger.hideCurrentSnackBar();
      _show(_importImpossible);
      return;
    }
    final List<_Outcome> outcomes = [];
    for (final PlaylistManifest manifest in selection) {
      try {
        // Page quittée entre-temps : les créations continuent, et `_import` vérifie `mounted` avant de demander.
        // ignore: use_build_context_synchronously
        outcomes.add(await _import(context, manifest, matcher, review: false));
      } catch (error, stack) {
        // Les autres continuent ; le bilan la compte.
        recordError('Import', error, stack);
        outcomes.add(_failed);
      }
    }

    Iterable<_Outcome> of(_Kind kind) => outcomes.where((o) => o.kind == kind);
    final int linked = of(_Kind.added).fold(0, (sum, o) => sum + o.linked);
    final int missing = of(_Kind.added).fold(0, (sum, o) => sum + o.missing);
    final List<String> parts = [];
    // Le mot « playlist » n'est écrit qu'une fois, dans la première phrase.
    void sentence(_Kind kind, String one, String many) {
      final int n = of(kind).length;
      if (n > 0) parts.add('${parts.isEmpty ? _count(n, 'playlist') : n} ${n > 1 ? many : one}.');
    }

    final String titles = '${_count(linked, 'titre')}${missing > 0 ? ', ${_count(missing, 'grisé')}' : ''}';
    sentence(_Kind.added, 'ajoutée — $titles', 'ajoutées — $titles');
    sentence(_Kind.updated, 'mise à jour', 'mises à jour');
    sentence(_Kind.upToDate, 'déjà à jour', 'déjà à jour');
    sentence(_Kind.failed, 'non importée', 'non importées');
    _messenger.hideCurrentSnackBar();
    _show(parts.isEmpty ? 'Aucune playlist ajoutée.' : parts.join(' '));
  }

  /// [review] : montrer l'écran d'association quand des titres restent à vérifier.
  Future<_Outcome> _import(
    BuildContext context,
    PlaylistManifest manifest,
    ImportTrackMatcher matcher, {
    required bool review,
  }) async {
    final Playlist? existing = await _playlists.findImportTarget(manifest.id);
    DiffChoice choice = DiffChoice.copy;
    if (existing != null) {
      final DiffResult diff = await _service.computeDiff(existing.id, manifest);
      // Sans aucun titre, une mise à jour viderait la playlist.
      if (!diff.contentChanged || manifest.tracks.isEmpty) {
        return (kind: _Kind.upToDate, playlist: existing, linked: 0, missing: 0);
      }
      if (!context.mounted) return _skipped;
      final DiffChoice? answer = await showDialog<DiffChoice>(
        context: context,
        builder: (context) => DiffModal(playlistTitle: existing.title, diff: diff),
      );
      if (answer == null) return _skipped;
      choice = answer;
    }

    final ImportMatchPlan plan = matcher.plan(manifest.tracks);
    final List<String?>? resolution;
    if (!review) {
      resolution = plan.defaultResolution;
    } else if (!plan.requiresManualReview) {
      resolution = plan.autoResolution;
    } else {
      resolution =
          context.mounted ? await ImportMatchingScreen.show(context, playlistTitle: manifest.title, plan: plan) : null;
    }
    if (resolution == null) return _abandoned;

    if (existing != null && choice == DiffChoice.update) {
      final Playlist updated = await _service.applyUpdate(existing.id, manifest, resolution);
      return (kind: _Kind.updated, playlist: updated, linked: 0, missing: 0);
    }
    final Playlist created = await _service.importAsNewPlaylist(manifest, resolution);
    final int missing = resolution.where((id) => id == null).length;
    return (kind: _Kind.added, playlist: created, linked: resolution.length - missing, missing: missing);
  }
}

class _PlaylistPickDialog extends StatefulWidget {
  const _PlaylistPickDialog({required this.manifests});

  final List<PlaylistManifest> manifests;

  @override
  State<_PlaylistPickDialog> createState() => _PlaylistPickDialogState();
}

class _PlaylistPickDialogState extends State<_PlaylistPickDialog> {
  late final Set<PlaylistManifest> _checked = {...widget.manifests};

  @override
  Widget build(BuildContext context) {
    final bool all = _checked.length == widget.manifests.length;
    return AlertDialog(
      scrollable: true,
      title: Text('${widget.manifests.length} playlists dans ce fichier'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton(
            onPressed: () => setState(() => all ? _checked.clear() : _checked.addAll(widget.manifests)),
            child: Text(all ? 'Tout décocher' : 'Tout cocher'),
          ),
          for (final PlaylistManifest manifest in widget.manifests)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(manifest.title),
              subtitle: Text(_count(manifest.tracks.length, 'titre')),
              value: _checked.contains(manifest),
              onChanged: (value) => setState(() => value == true ? _checked.add(manifest) : _checked.remove(manifest)),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        FilledButton(
          onPressed: _checked.isEmpty
              ? null
              : () => Navigator.of(context).pop([
                    for (final PlaylistManifest manifest in widget.manifests)
                      if (_checked.contains(manifest)) manifest,
                  ]),
          child: const Text('Importer'),
        ),
      ],
    );
  }
}
