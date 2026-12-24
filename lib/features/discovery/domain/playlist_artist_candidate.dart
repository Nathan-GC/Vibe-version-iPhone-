/// Un artiste proposé par la feuille "Ajouter par artiste" d'une playlist, ou
/// par celle d'un carrousel d'artistes (alors sans playlist), avec de quoi
/// décider s'il vaut la peine de l'afficher : [totalTracks] (bibliothèque
/// entière, featurings compris) et [missingTracks] (ceux qui ne sont pas encore
/// dans la playlist). Les deux comptent exactement les morceaux que l'ajout
/// insérerait (voir DriftArtistRepository).
class PlaylistArtistCandidate {
  const PlaylistArtistCandidate({
    required this.artistName,
    required this.totalTracks,
    required this.missingTracks,
    this.coverArtPath = '',
  });

  /// Nom canonique (une seule graphie par artiste, casse ignorée).
  final String artistName;
  final int totalTracks;
  final int missingTracks;

  /// Pochette de son titre le plus récemment ajouté qui en a une.
  final String coverArtPath;
}
