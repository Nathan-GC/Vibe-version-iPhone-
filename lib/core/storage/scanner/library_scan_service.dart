import 'dart:io';

import 'package:path/path.dart' as p;

import '../../identity/track_key.dart';
import '../../shared/constants/app_constants.dart';
import '../filename_sanitizer/filename_sanitizer.dart';
import '../metadata_extractor/embedded_cover_extractor.dart';
import '../metadata_extractor/metadata_extractor.dart';
import '../metadata_extractor/raw_track_metadata.dart';
import '../silence_trimmer/silence_trimmer.dart';
import '../storage_manager/imported_audio_file.dart';
import 'scanned_track.dart';

/// Lecture ID3 avec repli sur le nom de fichier (MetadataExtractor +
/// FilenameSanitizer), filtre de durée < 30s, puis découpage des silences
/// (SilenceTrimmerService). Produit des [ScannedTrack] prêts à insérer en base
/// — pour un fichier importé (StorageManagerService) ou déjà connu
/// (FullDeviceScanService, assistant de morceaux manquants).
class LibraryScanService {
  LibraryScanService({
    MetadataExtractor? metadataExtractor,
    FilenameSanitizer? filenameSanitizer,
    SilenceTrimmerService? silenceTrimmer,
    EmbeddedCoverExtractor? coverExtractor,
  })  : _metadataExtractor = metadataExtractor ?? MetadataExtractor(),
        _filenameSanitizer = filenameSanitizer ?? FilenameSanitizer(),
        _silenceTrimmer = silenceTrimmer ?? SilenceTrimmerService(),
        _coverExtractor = coverExtractor ?? EmbeddedCoverExtractor();

  final MetadataExtractor _metadataExtractor;
  final FilenameSanitizer _filenameSanitizer;
  final SilenceTrimmerService _silenceTrimmer;
  final EmbeddedCoverExtractor _coverExtractor;

  /// Traite un fichier déjà connu (hors scan de dossier) — le repli sans-ID3
  /// reparse son propre nom de fichier sur disque. [skipKey] : écarte le
  /// fichier (`null`) dès sa clé connue, avant le découpage des silences.
  Future<ScannedTrack?> processSingleFile(File file, {Future<bool> Function(String trackKey)? skipKey}) {
    return _process(file, () => _filenameSanitizer.sanitizeFilename(p.basename(file.path)), skipKey: skipKey);
  }

  /// Identité seule (clé `tracks.id`, titre, artistes, durée), sans
  /// découpage des silences : de quoi reconnaître un titre en liste noire
  /// avant tout import ou masquer un fichier choisi. `null` si trop court.
  Future<ScannedTrack?> identify(File file) {
    return _process(
      file,
      () => _filenameSanitizer.sanitizeFilename(p.basename(file.path)),
      detectSilence: false,
      extractCover: false,
    );
  }

  /// Traite un fichier tout juste importé via StorageManagerService (Étape 6 —
  /// assistant de morceaux manquants, Bibliothèque). Le repli sans-ID3 réutilise
  /// le résultat de sanitization déjà calculé sur le nom *original* plutôt que
  /// de reparser le nom déjà renommé en `{artist}-{title}` (voir
  /// ImportedAudioFile).
  Future<ScannedTrack?> processImportedFile(ImportedAudioFile imported) {
    return _process(imported.file, () => imported.sanitizedFromOriginalName);
  }

  Future<ScannedTrack?> _process(
    File file,
    SanitizedFilename Function() fallbackSanitize, {
    bool detectSilence = true,
    bool extractCover = true,
    Future<bool> Function(String trackKey)? skipKey,
  }) async {
    final RawTrackMetadata metadata = await _metadataExtractor.extract(file);
    final int durationMs = metadata.durationMs ?? 0;

    if (durationMs > 0 && durationMs < AppConstants.minTrackDuration.inMilliseconds) {
      return null;
    }

    late final String title;
    late final List<String> artists;
    late final bool requiresUserReview;
    late final bool wasRenamedFromFilename;

    if (metadata.hasTitleAndArtist) {
      title = metadata.title!.trim();
      artists = metadata.artists;
      requiresUserReview = false;
      wasRenamedFromFilename = false;
    } else {
      final SanitizedFilename sanitized = fallbackSanitize();
      title = sanitized.title;
      artists = [sanitized.artist, ...sanitized.featuringArtists];
      requiresUserReview = sanitized.requiresUserReview;
      wasRenamedFromFilename = true;
    }

    final String primaryArtist = artists.isNotEmpty ? artists.first : 'Unknown';
    final String id = buildSanitizedKey(title: title, album: metadata.album, primaryArtist: primaryArtist);
    if (skipKey != null && await skipKey(id)) return null;

    final trim = detectSilence && durationMs > 0
        ? await _silenceTrimmer.detect(file.path, durationMs: durationMs)
        : const TrimResult(trimStartMs: 0, trimEndMs: 0);

    // Après le contrôle de `skipKey` : un fichier écarté ne laisse aucune image
    // sur disque. `identify` ne fait que reconnaître le fichier, il n'écrit rien.
    final String? codec = metadata.embeddedCoverCodec;
    final String? coverArtPath =
        extractCover && codec != null ? await _coverExtractor.extract(file, trackId: id, codec: codec) : null;

    return ScannedTrack(
      id: id,
      title: title,
      album: metadata.album ?? '',
      primaryArtist: primaryArtist,
      artists: artists,
      filePath: file.path,
      durationMs: durationMs,
      genre: metadata.genre,
      bpm: metadata.bpm,
      requiresUserReview: requiresUserReview,
      wasRenamedFromFilename: wasRenamedFromFilename,
      trimStartMs: trim.trimStartMs,
      trimEndMs: trim.trimEndMs,
      coverArtPath: coverArtPath,
      releaseDate: metadata.releaseDate,
      trackNumber: metadata.trackNumber,
      discNumber: metadata.discNumber,
    );
  }
}
