import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio_engine/preview_player_controller.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/local_track_file_actions.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/duplicate_track_group.dart';
import '../data/library_providers.dart';
import 'metadata_editor_modal.dart';

/// Alerte "doublons stricts" (même Titre + même Artiste) — pour chaque
/// exemplaire : écoute du fichier, suppression physique de l'appareil, ou
/// éditeur de métadonnées pour le renommer/ré-enrichir, plutôt que de
/// laisser deux fiches concurrentes dans la bibliothèque.
class DuplicateTracksScreen extends ConsumerWidget {
  const DuplicateTracksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<DuplicateTrackGroup>> groups = ref.watch(duplicateTrackGroupsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Doublons détectés')),
      body: groups.when(
        data: (data) {
          if (data.isEmpty) {
            return const Center(
              child:
                  StateMessage(icon: Icons.check_circle_outline, message: 'Aucun doublon : chaque titre est unique.'),
            );
          }
          return FastScrollbar(
            child: ListView.builder(
              itemCount: data.length,
              itemBuilder: (context, index) => _DuplicateGroupCard(group: data[index]),
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(
          child: StateMessage.error(
            'Ta bibliothèque n\'a pas pu être lue.',
            onRetry: () => ref.invalidate(duplicateTrackGroupsProvider),
          ),
        ),
      ),
    );
  }
}

class _DuplicateGroupCard extends StatelessWidget {
  const _DuplicateGroupCard({required this.group});

  final DuplicateTrackGroup group;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        // Avec la marge de la carte : les boutons restent hors de la poignée.
        padding: const EdgeInsets.fromLTRB(12, 12, FastScrollbar.gutter - 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.warning_amber_outlined, color: Theme.of(context).colorScheme.error, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${group.title} — ${group.artist}',
                    style: Theme.of(context).textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${group.tracks.length} exemplaires identiques — écoute-les, supprime le moins bon ou renomme-le.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const Divider(height: 20),
            for (final track in group.tracks) _DuplicateTrackRow(track: track),
          ],
        ),
      ),
    );
  }
}

/// Un exemplaire du doublon : écoute de CE fichier précis (pour comparer
/// qualité/version avant de choisir lequel garder), suppression physique de
/// l'appareil, ou correction des métadonnées.
class _DuplicateTrackRow extends ConsumerWidget {
  const _DuplicateTrackRow({required this.track});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isPreviewingThis = ref.watch(previewPlayerControllerProvider) == track.filePath;
    final int minutes = track.durationSeconds ~/ 60;
    final String seconds = (track.durationSeconds % 60).toString().padLeft(2, '0');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Stack(
            alignment: Alignment.center,
            children: [
              TrackCover(path: track.coverArtPath),
              // Voile sombre, comme sur TrackRow : l'icône se lit sur toute pochette.
              if (isPreviewingThis)
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Icon(Icons.graphic_eq, color: Colors.white),
                ),
            ],
          ),
          title: Text(
            track.album.isEmpty ? '(album inconnu)' : track.album,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          // Durée en gras juste avant le chemin : deux versions d'un même titre
          // (radio edit, slowed, édition d'album…) ont le même titre et le même
          // artiste, seule leur durée les distingue d'un coup d'œil. Lue d'un
          // bloc par les lecteurs d'écran, en toutes lettres.
          subtitle: Semantics(
            label: 'Durée $minutes minutes $seconds secondes, fichier ${track.filePath}',
            excludeSemantics: true,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: '$minutes:$seconds', style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' · ${track.filePath}'),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              icon: Icon(isPreviewingThis ? Icons.stop_circle_outlined : Icons.play_circle_outline, size: 18),
              label: Text(isPreviewingThis ? 'Arrêter l\'écoute' : 'Écouter le titre téléchargé'),
              onPressed: () => toggleLocalTrackPreview(context, ref, track),
            ),
            TextButton.icon(
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('Supprimer de l\'appareil'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              onPressed: () => _delete(context, ref),
            ),
            TextButton.icon(
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Modifier'),
              onPressed: () =>
                  showDialog<void>(context: context, builder: (context) => MetadataEditorModal(track: track)),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TrackFileDeletion outcome = await confirmAndDeleteLocalTrackFile(context, ref, track);
    // Le groupe se met à jour tout seul (flux Drift de
    // duplicateTrackGroupsProvider) : la ligne, voire la carte entière si un
    // seul exemplaire reste, disparaît d'elle-même. Fichier protégé :
    // confirmAndDeleteLocalTrackFile a déjà expliqué la mise en liste noire.
    if (outcome == TrackFileDeletion.deleted) {
      messenger.showSnackBar(SnackBar(content: Text('« ${track.title} » supprimé de l\'appareil.')));
    }
  }
}
