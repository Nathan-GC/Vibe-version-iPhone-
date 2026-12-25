import 'dart:io';

import '../../diagnostics/error_journal.dart';
import '../../shared/awake_timeout.dart';
import '../database/track_repository.dart';
import '../file_scanner/device_root_resolver.dart';
import '../file_scanner/file_scanner.dart';
import 'library_scan_service.dart';
import 'scanned_track.dart';

/// Étape du scan plein-appareil (Étape 8), pour l'écran d'onboarding.
enum FullDeviceScanPhase { listingFiles, indexing, done }

class FullDeviceScanProgress {
  const FullDeviceScanProgress({
    required this.phase,
    required this.processed,
    required this.total,
    this.skippedIncompleteDownloads = 0,
    this.unreadable = 0,
  });

  final FullDeviceScanPhase phase;
  final int processed;
  final int total;
  // Fichiers reconnus mais non exploitables (ex. ".giga", téléchargement
  // YouTube->audio resté incomplet) — comptés à part pour que l'écran
  // d'onboarding puisse le signaler plutôt que de les faire disparaître sans
  // trace du dossier scanné.
  final int skippedIncompleteDownloads;

  /// Fichiers sautés : illisibles, disparus, sans durée ou refusés à l'écriture.
  final int unreadable;
}

/// Orchestration du scan plein-appareil du premier lancement (Étape 8).
///
/// Un fichier déjà en base avec la même date de modification n'est pas relu :
/// un scan interrompu reprend donc là où il en était.
class FullDeviceScanService {
  // Auparavant restreint à {'.mp3'} : ça écartait silencieusement tous les
  // .m4a/.flac/.aac/.ogg du scan plein-appareil du premier lancement (~30%
  // d'une bibliothèque réelle testée), alors que FileScanner les supporte
  // déjà par défaut et que MetadataExtractor/FilenameSanitizer les traitent
  // très bien. Reprend donc les extensions par défaut de FileScanner.
  FullDeviceScanService({
    LibraryScanService? scanService,
    Future<Directory?> Function()? resolveRoot,
    Duration fileTimeout = const Duration(minutes: 2),
  })  : _scanService = scanService ?? LibraryScanService(),
        _resolveRoot = resolveRoot ?? DeviceRootResolver.resolve,
        _fileTimeout = fileTimeout,
        _fileScanner = FileScanner();

  final LibraryScanService _scanService;
  final Future<Directory?> Function() _resolveRoot;
  final FileScanner _fileScanner;

  /// Au-delà, un fichier compte comme illisible : FFmpeg bloqué sur l'un d'eux
  /// retenait tout l'accueil.
  final Duration _fileTimeout;

  /// Fichiers lus en même temps : au-delà, le téléphone ne va pas plus vite.
  static const int _workers = 4;

  /// Rend chaque titre à [onTrack] dès qu'il est lu, pour qu'il soit enregistré
  /// aussitôt ; la liste rendue à la fin est celle des titres lus et acceptés.
  /// Un fichier qui échoue (lecture ou [onTrack]) est compté et sauté.
  /// Lève une [FileSystemException] si le stockage est illisible en entier.
  Future<List<ScannedTrack>> scan({
    required TrackRepository trackRepository,
    Future<void> Function(ScannedTrack track)? onTrack,
    void Function(FullDeviceScanProgress progress)? onProgress,
  }) async {
    final Directory? root = await _resolveRoot();
    if (root == null) throw const FileSystemException('Stockage inaccessible');
    // FileScanner ignore les dossiers illisibles : sans ce contrôle, une racine
    // illisible passerait pour un téléphone sans musique.
    await root.list().isEmpty;

    onProgress?.call(const FullDeviceScanProgress(phase: FullDeviceScanPhase.listingFiles, processed: 0, total: 0));
    final FileScanResult scanResult = await _fileScanner.scan(root);
    final List<File> candidates = scanResult.audioFiles;

    final List<ScannedTrack> tracks = [];
    int next = 0;
    int processed = 0;
    int unreadable = 0;
    void report(FullDeviceScanPhase phase) => onProgress?.call(
          FullDeviceScanProgress(
            phase: phase,
            processed: processed,
            total: candidates.length,
            skippedIncompleteDownloads: scanResult.incompleteDownloads.length,
            unreadable: unreadable,
          ),
        );

    Future<void> work() async {
      while (next < candidates.length) {
        final File file = candidates[next++];
        try {
          final ScannedTrack? track = await _processOneFile(file, trackRepository).timeoutAwake(_fileTimeout);
          if (track != null) {
            await onTrack?.call(track);
            tracks.add(track);
          }
        } catch (error, stack) {
          recordError('Import', error, stack);
          unreadable++;
        }
        processed++;
        report(FullDeviceScanPhase.indexing);
      }
    }

    report(FullDeviceScanPhase.indexing);
    await Future.wait([for (int i = 0; i < _workers; i++) work()]);
    report(FullDeviceScanPhase.done);
    return tracks;
  }

  /// `null` : rien à enregistrer (liste noire, inchangé, trop court). Lève si le
  /// fichier ne peut pas donner de titre.
  Future<ScannedTrack?> _processOneFile(File file, TrackRepository trackRepository) async {
    // Liste noire : écarté avant toute lecture (ni ffprobe, ni découpage des
    // silences) — upsertTrack le refuserait de toute façon.
    if (await trackRepository.isBlacklisted(filePath: file.path)) return null;

    final FileStat stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) throw FileSystemException('Fichier disparu', file.path);
    final int currentMtime = stat.modified.millisecondsSinceEpoch;

    final existing = await trackRepository.findByFilePath(file.path);
    if (existing != null && existing.lastModifiedEpochMs == currentMtime) {
      // Fichier inchangé depuis le dernier scan : on saute entièrement
      // l'extraction ID3 et le découpage de silence.
      return null;
    }

    // Liste noire par clé (fichier masqué depuis une copie du sélecteur) :
    // reconnu dès que son identité est lue, avant le découpage des silences.
    final ScannedTrack? scanned = await _scanService.processSingleFile(
      file,
      skipKey: (trackKey) => trackRepository.isBlacklisted(filePath: file.path, trackKey: trackKey),
    );
    if (scanned == null) return null;
    // Sans durée lisible (fichier abîmé ou parti pendant la lecture) : pas de
    // titre de 0 s.
    if (scanned.durationMs <= 0 || !await file.exists()) {
      throw FileSystemException('Fichier illisible', file.path);
    }

    return ScannedTrack(
      id: scanned.id,
      title: scanned.title,
      album: scanned.album,
      primaryArtist: scanned.primaryArtist,
      artists: scanned.artists,
      filePath: scanned.filePath,
      durationMs: scanned.durationMs,
      requiresUserReview: scanned.requiresUserReview,
      wasRenamedFromFilename: scanned.wasRenamedFromFilename,
      trimStartMs: scanned.trimStartMs,
      trimEndMs: scanned.trimEndMs,
      genre: scanned.genre,
      bpm: scanned.bpm,
      lastModifiedEpochMs: currentMtime,
      coverArtPath: scanned.coverArtPath,
    );
  }
}
