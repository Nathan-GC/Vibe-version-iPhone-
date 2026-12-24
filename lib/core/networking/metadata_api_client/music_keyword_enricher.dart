/// Construit la liste de mots-clés stockée dans `tracks.tags` /
/// `playlists.tags` : le genre iTunes, sans doublons. Aucune autre étiquette
/// n'est écrite : un titre sans genre reste sans genre.
class MusicKeywordEnricher {
  const MusicKeywordEnricher._();

  /// Fusionne le genre avec les mots-clés déjà présents, sans doublons. Les
  /// entrées existantes (tags manuels, genre ID3 déjà scanné) sont préservées.
  static List<String> buildKeywords({String? genre, List<String> existing = const []}) {
    final Set<String> merged = {...existing};
    if (genre != null && genre.trim().isNotEmpty) merged.add(genre.trim());
    return merged.toList();
  }
}
