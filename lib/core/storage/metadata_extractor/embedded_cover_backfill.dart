import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../diagnostics/error_journal.dart';
import '../../shared/onboarding_storage.dart';
import '../database/app_database.dart';
import '../database/track_repository.dart';
import 'embedded_cover_extractor.dart';
import 'metadata_extractor.dart';
import 'raw_track_metadata.dart';

/// Rattrapage UNIQUE, pour les titres déjà scannés, de ce que leur fichier
/// contient et que l'app ne lisait pas encore : pochette intégrée, puis année et
/// numéros de piste et de disque (v2). Le scan incrémental ne relit pas un
/// fichier inchangé : une bibliothèque déjà installée ne les recevrait jamais.
/// 100 % local (aucun réseau, donc indépendant de l'interrupteur d'enrichissement).
class EmbeddedCoverBackfill {
  EmbeddedCoverBackfill({
    required TrackRepository repository,
    MetadataExtractor? metadataExtractor,
    EmbeddedCoverExtractor? coverExtractor,
    Future<bool> Function()? isFirstLaunch,
  })  : _repository = repository,
        _metadataExtractor = metadataExtractor ?? MetadataExtractor(),
        _coverExtractor = coverExtractor ?? EmbeddedCoverExtractor(),
        _isFirstLaunch = isFirstLaunch ?? OnboardingStorage().isFirstLaunch;

  static const String doneFlagKey = 'covers.embedded_backfill_v2_done';

  /// Fin de l'accueil : les titres d'une installation neuve viennent d'être lus
  /// avec leur pochette, il n'y a rien à rattraper.
  static Future<void> markDone() async => (await SharedPreferences.getInstance()).setBool(doneFlagKey, true);

  final TrackRepository _repository;
  final MetadataExtractor _metadataExtractor;
  final EmbeddedCoverExtractor _coverExtractor;
  final Future<bool> Function() _isFirstLaunch;
  bool _running = false;

  /// Une seule passe par installation : le drapeau n'est posé qu'une fois tous
  /// les titres parcourus (une passe interrompue reprend au lancement suivant,
  /// les titres déjà pourvus étant ignorés). Rien au premier lancement : le scan
  /// d'onboarding extrait déjà les pochettes.
  Future<void> runOnce() async {
    if (_running) return;
    _running = true;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(doneFlagKey) ?? false) return;
      if (await _isFirstLaunch()) return;

      final List<Track> tracks = await _repository.fetchAllTracks();
      // Séquentiel : un ffprobe/ffmpeg à la fois pour ne pas saturer le téléphone.
      for (final Track track in tracks) {
        if (track.coverArtPath.isNotEmpty && track.releaseYear > 0) continue;
        await _backfill(track);
      }
      await prefs.setBool(doneFlagKey, true);
    } finally {
      _running = false;
    }
  }

  Future<void> _backfill(Track track) async {
    try {
      final File file = File(track.filePath);
      if (!await file.exists()) return;
      final RawTrackMetadata metadata = await _metadataExtractor.extract(file);
      await _repository.applyFilePlace(
        track.id,
        releaseDate: metadata.releaseDate,
        trackNumber: metadata.trackNumber,
        discNumber: metadata.discNumber,
      );
      final String? codec = metadata.embeddedCoverCodec;
      if (codec == null || track.coverArtPath.isNotEmpty) return;
      final String? cover = await _coverExtractor.extract(file, trackId: track.id, codec: codec);
      await _repository.applyExtractedCover(track.id, cover);
    } catch (error, stack) {
      // Un fichier illisible n'arrête pas la passe : son titre reste tel quel.
      recordError('Pochette', error, stack);
    }
  }
}

final Provider<EmbeddedCoverBackfill> embeddedCoverBackfillProvider = Provider<EmbeddedCoverBackfill>((ref) {
  return EmbeddedCoverBackfill(repository: ref.watch(trackRepositoryProvider));
});
