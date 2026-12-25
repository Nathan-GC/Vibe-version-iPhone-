import '../../diagnostics/error_journal.dart';
import '../../networking/metadata_api_client/online_track_result.dart';
import '../../networking/metadata_api_client/track_match_confidence.dart';
import '../../networking/musicbrainz/musicbrainz_client.dart';
import '../../shared/text/encoding_fixer.dart';
import 'track_enricher.dart';
import 'track_repository.dart';

/// Enrichissement MusicBrainz + Cover Art Archive — même circuit-breaker et
/// même filtre de confiance que l'iTunes ([TrackRepository.
/// shouldAttemptEnrichment], [TrackMatchConfidence]) : les deux sources
/// renvoient un Titre/Artiste structuré, comparable au morceau local.
/// Utilisé seul (source "MusicBrainz" choisie pour "Enrichir tout") ou en
/// repli de TrackAutoEnricher quand iTunes ne trouve rien.
class MusicBrainzAutoEnricher implements TrackEnricher {
  MusicBrainzAutoEnricher({required MusicBrainzClient client, required TrackRepository trackRepository})
      : _client = client,
        _trackRepository = trackRepository;

  final MusicBrainzClient _client;
  final TrackRepository _trackRepository;

  @override
  Future<bool?> enrichTrack({required String trackId, required String title, required List<String> artists}) async {
    if (!await _trackRepository.shouldAttemptEnrichment(trackId)) return false;

    final bool? found = await tryMatch(trackId: trackId, title: title, artists: artists);
    // Erreur réseau (503 de limitation compris) : ne consomme pas de
    // tentative, comme pour l'iTunes.
    if (found == null) return null;
    await _trackRepository.recordEnrichmentOutcome(trackId, success: found, source: EnrichmentSource.musicBrainz);
    return found;
  }

  /// Recherche et applique la meilleure correspondance, SANS toucher au
  /// circuit-breaker (laissé à l'appelant) : `true` appliquée, `false`
  /// recherche aboutie sans correspondance fiable, `null` erreur réseau.
  Future<bool?> tryMatch({required String trackId, required String title, required List<String> artists}) async {
    final String artist = artists.isNotEmpty ? artists.first : '';
    Future<OnlineTrackResult?> best(String searchArtist, String searchTitle) async =>
        TrackMatchConfidence.pickBestMatch(
          localTitle: title,
          localArtists: artists,
          candidates: await _client.searchRecordings(artist: searchArtist, title: searchTitle, verifyCovers: false),
        );

    OnlineTrackResult? match;
    try {
      match = await best(artist, title);
      // Le texte d'origine d'abord, réparé seulement si rien n'est trouvé.
      final List<String> repaired = EncodingFixer.fix('$artist\n$title').split('\n');
      if (match == null && (repaired.first != artist || repaired.last != title)) {
        match = await best(repaired.first, repaired.last);
      }
      // La seule pochette vérifiée est celle qui va servir.
      if (match != null) match = await _client.verifyCover(match);
    } catch (error, stack) {
      recordError('Enrichissement', error, stack);
      return null;
    }
    if (match == null) return false;
    return _trackRepository.enrichFromOnlineMetadata(trackId, match);
  }
}
