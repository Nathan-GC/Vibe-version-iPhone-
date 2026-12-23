import 'package:playlist_app/core/storage/database/app_database.dart';

/// Morceau minimal pour les tests de widgets (aucune base nécessaire).
Track fakeTrack({
  String id = 't1',
  String title = 'Titre',
  List<String> artists = const ['Artiste'],
  String album = '',
  String cover = '',
}) =>
    Track(
      id: id,
      title: title,
      album: album,
      releaseYear: 0,
      artists: artists,
      durationSeconds: 180,
      bpm: 120,
      trimStartMs: 0,
      trimEndMs: 0,
      filePath: '/music/$id.mp3',
      coverArtPath: cover,
      tags: const [],
      createdAt: DateTime(2026),
      requiresUserReview: false,
      playCount: 0,
      lastModifiedEpochMs: 0,
      trackNumber: 0,
      discNumber: 0,
      trackCount: 0,
      enrichmentAttempts: 0,
      enrichmentStatus: EnrichmentStatus.pending,
      identityLocked: false,
      overwriteOnEnrich: false,
      releaseDate: '',
    );
