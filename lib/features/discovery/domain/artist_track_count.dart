/// Un artiste de la bibliothèque et son nombre de titres, featurings compris :
/// ce que liste l'écran de fusion d'artistes.
class ArtistTrackCount {
  const ArtistTrackCount({required this.artistName, required this.trackCount, this.coverArtPath = ''});

  final String artistName;
  final int trackCount;

  /// Pochette de son titre le plus récemment ajouté qui en a une.
  final String coverArtPath;
}
