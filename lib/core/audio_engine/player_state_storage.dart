import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

class PersistedPlayerState {
  const PersistedPlayerState({
    required this.queueTrackIds,
    this.orderedTrackIds = const [],
    this.currentTrackId,
    this.currentPlaylistId,
    this.repeatMode,
  });

  final List<String> queueTrackIds;

  /// Ordre d'origine, en mode Aléatoire seulement.
  final List<String> orderedTrackIds;
  final String? currentTrackId;

  /// Sans elle, le Lecteur retrouvé n'a pas les couleurs de sa playlist.
  final String? currentPlaylistId;
  final String? repeatMode;
}

/// Dernière session (file, titre, playlist, mode), pour la retrouver au
/// lancement. Écrite à chaque titre et non à la fermeture : Android peut
/// arrêter l'app à tout moment.
class PlayerStateStorage {
  @visibleForTesting
  static const String keyQueueIds = 'player.queue_track_ids';
  static const String _keyOrderedIds = 'player.ordered_track_ids';
  static const String _keyTrackId = 'player.current_track_id';
  static const String _keyPlaylistId = 'player.current_playlist_id';
  static const String _keyRepeatMode = 'player.repeat_mode';

  /// Rang du titre, écrit jusqu'à la 1.6.1.
  static const String _legacyKeyIndex = 'player.current_index';

  /// [queueTrackIds] et [orderedTrackIds] : seulement quand la file a changé,
  /// jusqu'à 5 000 identifiants seraient sinon réécrits à chaque titre.
  Future<void> save({
    List<String>? queueTrackIds,
    List<String> orderedTrackIds = const [],
    required String? currentTrackId,
    required String? currentPlaylistId,
    required String repeatMode,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    Future<bool> put(String key, String? value) => value == null ? prefs.remove(key) : prefs.setString(key, value);
    // D'un seul départ : deux enregistrements rapprochés ne se mélangent pas.
    await Future.wait([
      if (queueTrackIds != null) ...[
        prefs.setStringList(keyQueueIds, queueTrackIds),
        prefs.setStringList(_keyOrderedIds, orderedTrackIds),
      ],
      put(_keyTrackId, currentTrackId),
      put(_keyPlaylistId, currentPlaylistId),
      put(_keyRepeatMode, repeatMode),
    ]);
  }

  Future<PersistedPlayerState?> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final List<String>? ids = prefs.getStringList(keyQueueIds);
    if (ids == null || ids.isEmpty) return null;
    return PersistedPlayerState(
      queueTrackIds: ids,
      orderedTrackIds: prefs.getStringList(_keyOrderedIds) ?? const [],
      currentTrackId: prefs.getString(_keyTrackId) ?? ids.elementAtOrNull(prefs.getInt(_legacyKeyIndex) ?? 0),
      currentPlaylistId: prefs.getString(_keyPlaylistId),
      repeatMode: prefs.getString(_keyRepeatMode),
    );
  }
}
