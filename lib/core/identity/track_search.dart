import 'track_match_key.dart';

final RegExp _punctuation = RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true);

/// Filtrage en temps réel d'une liste de morceaux sur le TITRE, les NOMS
/// D'ARTISTES (featurings compris) et l'[album] s'il est donné, insensible à la
/// casse, aux accents et à la ponctuation ("beyonce" trouve "Beyoncé", "acdc"
/// trouve "AC/DC", "dont" trouve "Don't").
/// Chaque mot saisi doit apparaître dans l'un de ces champs, dans n'importe quel
/// ordre ("punk one more" trouve "One More Time" de Daft Punk). Une recherche
/// vide ou composée uniquement d'espaces correspond à tout.
bool trackMatchesSearch({
  required String title,
  required List<String> artists,
  required String query,
  String album = '',
}) {
  final List<String> words = foldDiacritics(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return true;
  final String haystack = foldDiacritics('$title ${artists.join(' ')} $album');
  if (words.every(haystack.contains)) return true;
  final String bare = haystack.replaceAll(_punctuation, '');
  return words.every((word) {
    final String bareWord = word.replaceAll(_punctuation, '');
    // Que de la ponctuation (« !!! ») : à trouver telle quelle.
    return bareWord.isEmpty ? haystack.contains(word) : bare.contains(bareWord);
  });
}
