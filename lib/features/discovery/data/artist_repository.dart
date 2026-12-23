import '../../../core/storage/database/app_database.dart';
import '../domain/artist_filter.dart';
import '../domain/artist_sort.dart';
import '../domain/artist_track_count.dart';
import '../domain/playlist_artist_candidate.dart';

abstract class ArtistRepository {
  /// Tous les morceaux crédités à [artistName] (y compris en featuring),
  /// filtrés et triés selon les contrôles de la vue Tab 1.
  Stream<List<Track>> watchArtistTracks(String artistName, {required ArtistFilter filter, required ArtistSort sort});

  /// Noms distincts de tous les artistes crédités sur au moins un morceau
  /// local, triés alphabétiquement — alimente le sélecteur "Ajouter par
  /// artiste" de l'éditeur de playlist (Feuille de route pt.9).
  Future<List<String>> fetchAllArtistNames();

  /// Tous les artistes locaux avec leur nombre de morceaux (crédits
  /// primaires et featurings confondus), triés alphabétiquement — alimente
  /// l'écran de Fusion Manuelle (Section 4).
  Future<List<ArtistTrackCount>> fetchAllArtistsWithTrackCount();

  /// Chaque artiste (nom canonique, triés comme [fetchAllArtistNames]) avec
  /// son nombre total de morceaux et le nombre de ceux absents de la playlist
  /// [playlistId] — alimente le filtre de "Ajouter par artiste". Les titres
  /// grisés de la playlist ne comptent pas. Sans [playlistId], tous les titres
  /// sont « absents » : c'est la liste des carrousels d'artistes.
  Future<List<PlaylistArtistCandidate>> fetchArtistsForPlaylist([String? playlistId]);
}
