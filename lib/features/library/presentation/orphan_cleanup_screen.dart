import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio_engine/player_controller.dart';
import '../../../core/diagnostics/error_journal.dart';
import '../../../core/purge/orphan_detector_service.dart';
import '../../../core/purge/orphan_purge_service.dart';
import '../../../core/purge/orphan_track.dart';
import '../../../core/purge/purge_providers.dart';
import '../../../core/shared/text/french_count.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/local_track_file_actions.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/database/app_database.dart';
import 'orphan_cleanup_providers.dart';

/// Assistant de purge mensuelle (Étape 7.2) : morceaux orphelins (0 playlist),
/// sélection multiple, taille sur disque, dernière écoute, suppression
/// définitive (fichier + ligne `tracks`).
class OrphanCleanupScreen extends ConsumerStatefulWidget {
  const OrphanCleanupScreen({super.key});

  @override
  ConsumerState<OrphanCleanupScreen> createState() => _OrphanCleanupScreenState();
}

class _OrphanCleanupScreenState extends ConsumerState<OrphanCleanupScreen> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<OrphanTrack>> orphans = ref.watch(orphanTracksProvider);
    final Set<String> selected = ref.watch(selectedOrphanIdsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Nettoyage'),
        actions: [
          orphans.maybeWhen(
            data: (data) {
              if (data.isEmpty) return const SizedBox.shrink();
              final bool allSelected = selected.length == data.length;
              final String label = allSelected ? 'Tout désélectionner' : 'Tout sélectionner';
              void toggleAll() => ref
                  .read(selectedOrphanIdsProvider.notifier)
                  .set(allSelected ? {} : data.map((o) => o.track.id).toSet());
              // Très grand texte : le libellé déborderait de la barre de titre.
              if (MediaQuery.textScalerOf(context).scale(14) > 20) {
                return IconButton(
                  icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
                  tooltip: label,
                  onPressed: toggleAll,
                );
              }
              return TextButton(onPressed: toggleAll, child: Text(label));
            },
            orElse: () => const SizedBox.shrink(),
          ),
        ],
      ),
      body: orphans.when(
        data: (data) {
          if (data.isEmpty) {
            return const Center(
              child: StateMessage(
                icon: Icons.check_circle_outline,
                title: 'Rien à nettoyer',
                message: 'Tous tes titres sont dans une de tes playlists.',
              ),
            );
          }
          return FastScrollbar(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, FastScrollbar.gutter, 8),
                    child: Text(
                      'Ces titres ne sont dans aucune playlist, à part « Tous les titres importés » et celles des '
                      'artistes.',
                      style: Theme.of(context)
                          .textTheme
                          .bodyLarge
                          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ),
                ),
                SliverSafeArea(
                  top: false,
                  sliver: SliverFixedExtentList.builder(
                    itemExtent: TrackRow.extentOf(context),
                    itemCount: data.length,
                    itemBuilder: (context, index) => _OrphanTile(orphan: data[index]),
                  ),
                ),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, __) => Center(
          child: StateMessage.error(
            'Ta bibliothèque n\'a pas pu être lue.',
            onRetry: () => ref.invalidate(orphanTracksProvider),
          ),
        ),
      ),
      bottomNavigationBar: selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  style: _destructive(context),
                  icon: const Icon(Icons.delete_outline),
                  label: Text('Supprimer ${countOf(selected.length, 'titre')}'),
                  onPressed: _busy ? null : () => _confirmAndDelete(orphans.value ?? const [], selected),
                ),
              ),
            ),
    );
  }

  Future<void> _confirmAndDelete(List<OrphanTrack> allOrphans, Set<String> selectedIds) async {
    if (_busy) return;
    // Tout est lu avant le premier `await` : la page peut être quittée entre-temps.
    final List<OrphanTrack> toDelete = allOrphans.where((o) => selectedIds.contains(o.track.id)).toList();
    final double totalMb = toDelete.fold(0.0, (sum, o) => sum + o.fileSizeMb);
    final PlayerController player = ref.read(playerControllerProvider.notifier);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final OrphanDetectorService detector = ref.read(orphanDetectorServiceProvider);
    final OrphanPurgeService purge = ref.read(orphanPurgeServiceProvider);
    setState(() => _busy = true);

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer définitivement ?'),
        content: Text(
          '${countOf(toDelete.length, 'titre')} ${toDelete.length > 1 ? 'seront supprimés' : 'sera supprimé'} '
          'du téléphone et de la bibliothèque (${_megabytes(totalMb)} libérés). Cette action est irréversible.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
          FilledButton(
            style: _destructive(context),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    try {
      if (confirmed != true) return;
      // Relue juste avant d'effacer : un titre rangé dans une playlist depuis reste.
      final Set<String> wanted = {for (final OrphanTrack o in toDelete) o.track.id};
      final List<Track> still = [
        for (final Track t in await detector.findOrphanTracks())
          if (wanted.contains(t.id)) t,
      ];
      final PurgeResult result = await purge.deleteTracks(still);
      await player.removeTracks(result.removedIds);

      final int kept = wanted.length - still.length;
      if (kept > 0) {
        messenger.showSnackBar(
          SnackBar(content: Text('${countOf(kept, 'titre gardé')} : maintenant dans une playlist.')),
        );
      }
      // Fichiers protégés par le système : retirés quand même, en liste noire.
      final int protected = result.blacklisted.length;
      if (protected > 0) {
        messenger.showSnackBar(SnackBar(
          content: Text(protected == 1
              ? kProtectedFileBlacklistedMessage
              : '$protected fichiers physiques protégés par le système : les titres ont été retirés et ajoutés '
                  'à la liste noire de Vibe.'),
        ));
      }
    } catch (error, stack) {
      recordError('Nettoyage', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text('Suppression impossible. La liste a été relue.')));
    } finally {
      // Page quittée : ses fournisseurs sont déjà libérés.
      if (mounted) {
        if (confirmed == true) {
          ref.read(selectedOrphanIdsProvider.notifier).set({});
          ref.invalidate(orphanTracksProvider);
        }
        setState(() => _busy = false);
      }
    }
  }
}

ButtonStyle _destructive(BuildContext context) {
  final ColorScheme scheme = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError);
}

String _megabytes(double mb) => '${mb.toStringAsFixed(1).replaceAll('.', ',')} Mo';

class _OrphanTile extends ConsumerWidget {
  const _OrphanTile({required this.orphan});

  final OrphanTrack orphan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Track track = orphan.track;
    final Set<String> selected = ref.watch(selectedOrphanIdsProvider);
    final bool isSelected = selected.contains(track.id);

    void toggle() {
      final Set<String> updated = {...selected};
      isSelected ? updated.remove(track.id) : updated.add(track.id);
      ref.read(selectedOrphanIdsProvider.notifier).set(updated);
    }

    return TrackRow(
      title: track.title,
      subtitle: '${track.artists.join(', ')} · ${_megabytes(orphan.fileSizeMb)} · '
          '${_lastPlayedLabel(track.lastPlayedAt)}',
      cover: TrackCover(path: track.coverArtPath),
      leading: Checkbox(
        value: isSelected,
        semanticLabel: 'Sélectionner ${track.title}',
        onChanged: (_) => toggle(),
      ),
      onTap: toggle,
    );
  }

  String _lastPlayedLabel(DateTime? date) {
    if (date == null) return 'Jamais écouté';
    return 'Écouté le ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }
}
