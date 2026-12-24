import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';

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

/// Playlist minimale, dans les mêmes tests. [bgColors] et [accent] (AARRGGBB) ne
/// servent qu'à la Vibe « Personnalisé ».
Playlist fakePlaylist(String id, VibePreset vibe, {List<String> bgColors = const [], String accent = ''}) => Playlist(
      id: id,
      title: id,
      description: '',
      version: 1,
      tags: const [],
      vibeStyle: vibe,
      bgColors: bgColors,
      customBackgroundImagePath: '',
      customAccentColor: accent,
      coverImagePath: '',
      createdAt: DateTime(2026),
      customEffect: VibeCustomEffect.fluid,
      customBackgroundVideoPath: '',
      showCoverImage: true,
      windowBackgroundImagePath: '',
      manualOrder: false,
      windowAnimation: WindowAnimation.neon,
      windowRain: true,
    );
