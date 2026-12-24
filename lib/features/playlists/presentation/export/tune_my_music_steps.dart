import 'package:material_ui/material_ui.dart';

/// Étapes sur tunemymusic.com, une fois la playlist exportée. Entre guillemets, les libellés du site en français
/// et les colonnes de tuneMyMusicCsvFiles.
const List<String> kFromVibeSteps = [
  'Sur le site, cherche la source « Fichier » et donne-lui le fichier exporté.',
  'Vérifie les champs : « Title », « Artist » et « Playlist name ». Touche « Continuer ».',
  'Laisse ta playlist cochée et passe à la suite.',
  'Choisis la destination, Spotify par exemple, et connecte-toi.',
  'Touche « Démarrer le transfert ».',
];

const List<String> kToVibeSteps = [
  'Sur le site, choisis ton service comme source et connecte-toi.',
  'Coche les playlists à transférer.',
  'Comme destination, choisis « Exporter vers un fichier », au format CSV.',
  'Reviens dans Vibe, touche « Choisir un fichier » et donne le fichier reçu.',
];

/// Marche à suivre numérotée.
class NumberedSteps extends StatelessWidget {
  const NumberedSteps(this.steps, {super.key});

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final TextStyle number = TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w700);
    // Largeur commune : les chiffres n'ont pas tous la même.
    final double numberWidth = MediaQuery.textScalerOf(context).scale(20);
    return Column(
      children: [
        for (final (int i, String step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: numberWidth, child: Text('${i + 1}.', style: number)),
                  Expanded(child: Text(step)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
