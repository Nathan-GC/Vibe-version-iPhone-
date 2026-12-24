import '../../../core/diagnostics/error_journal.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_enricher.dart';
import '../../../core/storage/database/track_repository.dart';
import 'library_providers.dart';

/// Bilan d'un lancement d'"Enrichir tout".
class LibraryEnrichmentResult {
  const LibraryEnrichmentResult({required this.enriched, required this.targets, this.stoppedForNetwork = false});

  final int enriched;
  final int targets;

  /// Arrêt après [LibraryEnrichmentRunner.maxNetworkFailures] échecs réseau de suite.
  final bool stoppedForNetwork;
}

/// Boucle d'"Enrichir tout" (LibraryScreen._enrichLibrary), sortie de l'UI
/// pour être testable.
///
/// Une passe seule laissait parfois des morceaux non enrichis (timeout ponctuel,
/// coupure brève) : jusqu'à [maxPasses] passes successives, les suivantes ne
/// reprenant que les recherches restées sans réponse. Un titre simplement
/// introuvable n'est pas recherché deux fois.
///
/// Synchronisation (recette QA v1.2) : la liste des morceaux restants est
/// relue DIRECTEMENT en base ([TrackRepository.fetchAllTracks]) après les
/// écritures de la passe, jamais via `libraryTracksProvider.future` — ce
/// dernier renvoie la dernière émission du flux Drift, émise de façon
/// asynchrone après chaque écriture : un morceau tout juste enrichi pouvait y
/// paraître encore "À enrichir" et être retraité aussitôt. Chaque morceau est
/// en outre relu juste avant d'être traité, et sauté s'il n'est plus à
/// enrichir (enrichi entre-temps, changé de catégorie...).
class LibraryEnrichmentRunner {
  LibraryEnrichmentRunner({
    required TrackRepository repository,
    required TrackEnricher enricher,
    this.maxPasses = 3,
    this.only,
  })  : _repository = repository,
        _enricher = enricher;

  final TrackRepository _repository;
  final TrackEnricher _enricher;
  final int maxPasses;

  /// Ids à traiter ; `null` : tous les titres « À enrichir ».
  final Set<String>? only;

  static const int maxNetworkFailures = 3;

  Future<List<Track>> pendingTargets() async => [
        for (final Track track in await _repository.fetchAllTracks())
          if ((only?.contains(track.id) ?? true) && trackNeedsEnrichment(track)) track,
      ];

  /// [onProgress] : passe courante (1-based), index du morceau (1-based) et
  /// taille de la passe. [keepGoing], relu avant chaque morceau, arrête tout
  /// dès qu'il répond `false`.
  Future<LibraryEnrichmentResult> run({
    void Function(int pass, int index, int passSize)? onProgress,
    Future<bool> Function()? keepGoing,
  }) async {
    List<Track> targets = await pendingTargets();
    final int totalTargets = targets.length;
    int totalEnriched = 0;
    int networkFailures = 0;
    LibraryEnrichmentResult result({bool stoppedForNetwork = false}) => LibraryEnrichmentResult(
          enriched: totalEnriched,
          targets: totalTargets,
          stoppedForNetwork: stoppedForNetwork,
        );

    for (int pass = 1; pass <= maxPasses && targets.isNotEmpty; pass++) {
      final List<Track> unanswered = [];
      for (int i = 0; i < targets.length; i++) {
        if (keepGoing != null && !await keepGoing()) return result();
        onProgress?.call(pass, i + 1, targets.length);
        final Track? current = await _repository.findById(targets[i].id);
        if (current == null || !trackNeedsEnrichment(current)) continue;

        // `enrichTrack` n'aboutit qu'une fois ses écritures en base (données
        // + statut du circuit-breaker) terminées — attendu ici avant de
        // passer au morceau suivant.
        final bool ok;
        try {
          ok = await _enricher.enrichTrack(
            trackId: current.id,
            title: current.title,
            artists: current.artists,
          );
        } catch (error, stack) {
          // Un titre qui échoue n'arrête pas les autres.
          recordError('Enrichissement', error, stack);
          continue;
        }
        if (ok) totalEnriched++;
        if (ok || !await _nothingRecorded(current)) {
          networkFailures = 0;
          continue;
        }
        unanswered.add(current);
        if (++networkFailures >= maxNetworkFailures) return result(stoppedForNetwork: true);
      }
      targets = unanswered;
    }

    return result();
  }

  /// Un échec qui n'a rien consigné en base est une recherche qui n'a pas
  /// abouti : les deux enrichisseurs ne comptent jamais une panne réseau.
  Future<bool> _nothingRecorded(Track before) async {
    final Track? after = await _repository.findById(before.id);
    return after != null &&
        after.enrichmentAttempts == before.enrichmentAttempts &&
        after.enrichmentStatus == before.enrichmentStatus;
  }
}
