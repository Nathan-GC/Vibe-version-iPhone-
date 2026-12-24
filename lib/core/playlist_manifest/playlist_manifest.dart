import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'manifest_track_ref.dart';

/// Empreinte d'un titre de playlist, casse ignorée : `[0-9a-f]` seulement, donc utilisable dans une adresse.
String playlistTitleDigest(String title) => sha1.convert(utf8.encode(title.toLowerCase())).toString().substring(0, 16);

/// Manifeste JSON léger (métadonnées uniquement) d'une playlist : format des
/// fichiers Vibe, auquel tout fichier importé est ramené (voir readPlaylistFile).
class PlaylistManifest {
  const PlaylistManifest({
    required this.id,
    required this.title,
    required this.description,
    required this.version,
    required this.tags,
    required this.vibeStyle,
    required this.tracks,
  });

  final String id;
  final String title;
  final String description;
  final int version;
  final List<String> tags;
  final String vibeStyle;
  final List<ManifestTrackRef> tracks;

  // Clés d'auteur gardées à null : le format ne change pas pour les anciennes
  // versions, qui les lisent encore. Les fichiers lus avec ces clés les ignorent.
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': null,
        'description': description,
        'version': version,
        'tags': tags,
        'vibeStyle': vibeStyle,
        'creatorHandle': null,
        'originalCreator': null,
        'tracks': tracks.map((t) => t.toJson()).toList(),
      };

  /// Tolérant aux JSON produits ailleurs : seul `title` est indispensable.
  /// Sans `id`, un identifiant stable est dérivé du titre (un réimport du
  /// même fichier est alors reconnu comme une mise à jour, pas un doublon).
  factory PlaylistManifest.fromJson(Map<String, dynamic> json) {
    final String title = (json['title'] as String?)?.trim() ?? '';
    if (title.isEmpty) throw const FormatException('Titre de playlist manquant');

    return PlaylistManifest(
      id: _nonEmpty(json['id']) ?? _derivedId(title),
      title: title,
      description: json['description'] as String? ?? '',
      version: json['version'] as int? ?? 1,
      tags: (json['tags'] as List<dynamic>? ?? const []).whereType<String>().toList(),
      vibeStyle: json['vibeStyle'] as String? ?? 'newOled',
      tracks: (json['tracks'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ManifestTrackRef.fromJson)
          .where((t) => t.title.trim().isNotEmpty)
          .toList(),
    );
  }

  /// Sans lettre latine ni chiffre, tous les titres donnaient « manifest-- » : « 朝 » proposait d'écraser « 夜 ».
  /// Les autres identifiants ne changent pas, des playlists déjà importées s'y réfèrent.
  static String _derivedId(String title) {
    final String id = 'manifest-${title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-')}';
    return id == 'manifest--' ? '$id${playlistTitleDigest(title)}' : id;
  }

  static String? _nonEmpty(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
