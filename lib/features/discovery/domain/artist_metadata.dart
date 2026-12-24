/// Métadonnées publiques d'un artiste (bio/genre), récupérées via une API
/// publique (iTunes/MusicBrainz) pour décorer l'en-tête du profil artiste.
class ArtistMetadata {
  const ArtistMetadata({this.genre, this.artworkUrl});

  final String? genre;
  final String? artworkUrl;
}
