import 'package:material_ui/material_ui.dart';

import '../../../core/playlist_manifest/manifest_track_ref.dart';
import '../../../core/shared/text/french_count.dart';
import '../domain/diff_result.dart';

/// Ce que l'utilisateur fait d'un fichier déjà importé ; « Annuler » ne renvoie rien.
enum DiffChoice { update, copy }

/// Comparaison côte à côte avant de remplacer le contenu d'une playlist : +Ajoutés en vert, -Retirés en rouge.
class DiffModal extends StatelessWidget {
  const DiffModal({super.key, required this.playlistTitle, required this.diff});

  final String playlistTitle;
  final DiffResult diff;

  @override
  Widget build(BuildContext context) {
    // Teintes par thème : le vert et le rouge purs sont illisibles sur fond clair.
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    final Color added = dark ? Colors.green.shade300 : Colors.green.shade800;
    final Color removed = dark ? Colors.red.shade300 : Colors.red.shade800;

    return AlertDialog(
      scrollable: true,
      title: Text('Mettre à jour « $playlistTitle » ?'),
      content: SizedBox(
        width: double.maxFinite,
        child: diff.hasChanges
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _DiffColumn(title: '+ Ajoutés', color: added, tracks: diff.added)),
                      const SizedBox(width: 12),
                      Expanded(child: _DiffColumn(title: '- Retirés', color: removed, tracks: diff.removed)),
                    ],
                  ),
                  if (diff.orderChanged) ...[
                    const SizedBox(height: 12),
                    const Text("L'ordre des titres change aussi."),
                  ],
                ],
              )
            : const Text('Mêmes titres, dans un nouvel ordre.'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        TextButton(
          onPressed: () => Navigator.of(context).pop(DiffChoice.copy),
          child: const Text('Créer une autre playlist'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(DiffChoice.update),
          child: const Text('Mettre à jour'),
        ),
      ],
    );
  }
}

/// Au-delà, le dialogue construisait des milliers de lignes d'un coup.
const int _kShownPerColumn = 50;

class _DiffColumn extends StatelessWidget {
  const _DiffColumn({required this.title, required this.color, required this.tracks});

  final String title;
  final Color color;
  final List<ManifestTrackRef> tracks;

  @override
  Widget build(BuildContext context) {
    final int more = tracks.length - _kShownPerColumn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: TextStyle(color: color, fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        if (tracks.isEmpty) const Text('—'),
        ...tracks.take(_kShownPerColumn).map(
              (t) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                // Deux lignes : dans une demi-fenêtre, une seule cachait l'artiste.
                child: Text(
                  '${t.title} — ${t.artist}',
                  style: TextStyle(color: color),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
        if (more > 0) Text('et ${countOf(more, 'autre')}', style: TextStyle(color: color)),
      ],
    );
  }
}
