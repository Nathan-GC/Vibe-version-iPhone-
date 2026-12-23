import 'package:material_ui/material_ui.dart';

import '../../../../core/storage/database/app_database.dart';

enum LeaveChoice { save, savePartially, discard }

enum MissingAction { link, remove }

/// Sortie avec des changements non enregistrés. Nul (dialogue fermé) : on reste.
Future<LeaveChoice?> askLeaveChoice(BuildContext context) => showDialog<LeaveChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Attention, vous n\'avez pas enregistré'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(LeaveChoice.save), child: const Text('Enregistrer')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(LeaveChoice.savePartially),
            child: const Text('Enregistrer partiellement'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(LeaveChoice.discard),
            child: const Text('Ne pas enregistrer'),
          ),
        ],
      ),
    );

/// Sortie sans enregistrer alors que des titres ont été ajoutés.
Future<bool?> askKeepAddedTracks(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Titres ajoutés'),
        content: const Text('Que faire des titres ajoutés depuis le dernier enregistrement ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Conserver les titres ajoutés'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Ne pas conserver les nouveaux titres'),
          ),
        ],
      ),
    );

/// « Remettre l'ordre chronologique » par-dessus un ordre pas encore enregistré.
Future<bool> confirmOrderReset(BuildContext context) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Remettre l\'ordre chronologique ?'),
      content: const Text('Ton ordre non enregistré sera perdu.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Remettre')),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Titre introuvable (import JSON sans morceau local) : l'associer ou le retirer.
Future<MissingAction?> askMissingAction(BuildContext context, PlaylistMissingTrack missing) =>
    showModalBottomSheet<MissingAction>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(missing.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${missing.artist} · introuvable dans ta bibliothèque'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.link),
                title: const Text('Associer à un morceau de ma bibliothèque'),
                onTap: () => Navigator.of(context).pop(MissingAction.link),
              ),
              ListTile(
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Retirer de la playlist'),
                onTap: () => Navigator.of(context).pop(MissingAction.remove),
              ),
            ],
          ),
        ),
      ),
    );
