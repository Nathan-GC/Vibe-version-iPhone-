/// Les URLs de vignette renvoyées par l'API iTunes Search se terminent par
/// "100x100bb.jpg" ; remplacer ce segment de taille suffit à demander une
/// résolution plus grande (servie directement par Apple, jusqu'à ~3000x3000
/// selon l'asset source) — aucun second appel réseau n'est nécessaire.
class ItunesArtwork {
  const ItunesArtwork._();

  static String upgrade(String artworkUrl100, {int size = 1000}) {
    return artworkUrl100.replaceFirst('100x100', '${size}x$size');
  }

  /// La même pochette à la taille affichée : une vignette de liste pèse 13 Ko au
  /// lieu de 190. Arrondi à la centaine paire au-dessus, pour que des vignettes
  /// voisines partagent l'image déjà chargée. Adresse d'une autre source : inchangée.
  static String forPixels(String artworkUrl, int pixels) {
    final int size = (pixels / 200).ceil() * 200;
    return artworkUrl.replaceFirst(RegExp(r'/\d+x\d+bb'), '/${size}x${size}bb');
  }
}
