import '../database/track_repository.dart';
import 'full_device_scan_service.dart';

/// Bilan d'une synchronisation du dossier Documents (iOS).
class DocumentsSyncResult {
  const DocumentsSyncResult({required this.added, this.unreadable = 0, this.skippedIncompleteDownloads = 0});

  /// Morceaux nouveaux (ou modifiés depuis le dernier passage) indexés.
  final int added;

  /// Fichiers sautés parce qu'illisibles (voir FullDeviceScanProgress.unreadable).
  final int unreadable;

  /// Fichiers reconnus mais inexploitables (voir FileScanner, `.giga`).
  final int skippedIncompleteDownloads;
}

/// iOS : indexation incrémentale des fichiers audio que l'utilisateur dépose
/// dans le dossier Documents de l'app — app Fichiers (« Sur mon iPhone >
/// Vibe ») ou Finder/iTunes (partage de fichiers, `UIFileSharingEnabled`).
///
/// Pendant iOS des scans incrémentaux de [FullDeviceScanService] : sur
/// Android, le scan plein-appareil du premier lancement voit d'emblée toute
/// la musique déjà présente sur le téléphone ; sur iOS, ce dossier est
/// forcément vide à l'installation — sans cette synchronisation relancée au
/// démarrage, au retour au premier plan et à la demande (Bibliothèque), un
/// morceau déposé plus tard ne serait jamais indexé.
///
/// Même enchaînement que le premier scan (OnboardingScanController.start) :
/// chaque titre est enregistré dès qu'il est lu, puis ceux qui n'avaient pas
/// d'étiquettes sont confiés à [enrichRenamed]. Les fichiers inchangés sont
/// ignorés sans être relus (test `lastModified`, voir FullDeviceScanService).
class DocumentsLibrarySync {
  DocumentsLibrarySync({
    required FullDeviceScanService scanService,
    required TrackRepository repository,
    required void Function(Set<String> trackIds) enrichRenamed,
  })  : _scanService = scanService,
        _repository = repository,
        _enrichRenamed = enrichRenamed;

  final FullDeviceScanService _scanService;
  final TrackRepository _repository;

  /// Titres nommés d'après leur fichier, à chercher en ligne : pas attendu ici.
  final void Function(Set<String> trackIds) _enrichRenamed;

  Future<DocumentsSyncResult> run({void Function(FullDeviceScanProgress progress)? onProgress}) async {
    FullDeviceScanProgress? last;
    int added = 0;
    final Set<String> renamed = {};
    await _scanService.scan(
      trackRepository: _repository,
      onTrack: (track) async {
        // Id effectif (voir TrackRepository.upsertTrack) : deux fichiers de même
        // identité sont tous deux gardés sous des ids distincts (`<id>~N`) ;
        // `null` : refusé par la liste noire, ni compté ni enrichi.
        final String? id = await _repository.upsertTrack(track);
        if (id == null) return;
        added++;
        if (track.wasRenamedFromFilename) renamed.add(id);
      },
      onProgress: (progress) {
        last = progress;
        onProgress?.call(progress);
      },
    );
    if (renamed.isNotEmpty) _enrichRenamed(renamed);

    return DocumentsSyncResult(
      added: added,
      unreadable: last?.unreadable ?? 0,
      skippedIncompleteDownloads: last?.skippedIncompleteDownloads ?? 0,
    );
  }
}
