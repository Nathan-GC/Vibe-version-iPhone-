import 'track_match_key.dart';

final RegExp _punctuation = RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true);
final RegExp _spaces = RegExp(r'\s+');

/// Filtrage en temps réel d'une liste de morceaux sur le TITRE, les NOMS
/// D'ARTISTES (featurings compris) et l'[album] s'il est donné, insensible à la
/// casse, aux accents et à la ponctuation ("beyonce" trouve "Beyoncé", "acdc"
/// trouve "AC/DC", "dont" trouve "Don't").
/// Chaque mot saisi doit apparaître dans l'un de ces champs, dans n'importe quel
/// ordre ("punk one more" trouve "One More Time" de Daft Punk). Une recherche
/// vide ou composée uniquement d'espaces correspond à tout.
///
/// Sur une liste, préparer la requête une fois avec [trackSearchMatcher].
bool trackMatchesSearch({
  required String title,
  required List<String> artists,
  required String query,
  String album = '',
}) =>
    trackSearchMatcher(query)(title, artists, album);

/// La règle de [trackMatchesSearch] pour une boucle : [query] n'est découpée et
/// repliée qu'une fois.
bool Function(String title, List<String> artists, [String album]) trackSearchMatcher(String query) {
  final List<String> words = foldDiacritics(query).split(_spaces).where((w) => w.isNotEmpty).toList();
  final List<String> bareWords = [for (final String word in words) word.replaceAll(_punctuation, '')];
  return (String title, List<String> artists, [String album = '']) {
    if (words.isEmpty) return true;
    final String haystack = foldDiacritics('$title ${artists.join(' ')} $album');
    if (words.every(haystack.contains)) return true;
    final String bare = haystack.replaceAll(_punctuation, '');
    for (int i = 0; i < words.length; i++) {
      // Que de la ponctuation (« !!! ») : à trouver telle quelle.
      if (!(bareWords[i].isEmpty ? haystack.contains(words[i]) : bare.contains(bareWords[i]))) return false;
    }
    return true;
  };
}

/// Trie sans tenir compte de la casse ni des accents (« Émilie » avec les E) ;
/// la clé de chaque élément n'est calculée qu'une fois.
List<T> sortedFolded<T>(Iterable<T> items, String Function(T item) label) {
  final List<(String, T)> keyed = [for (final T item in items) (foldDiacritics(label(item)), item)];
  keyed.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, T item) in keyed) item];
}
