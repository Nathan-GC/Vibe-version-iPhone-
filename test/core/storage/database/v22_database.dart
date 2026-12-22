import 'dart:io';

import 'package:drift/native.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:sqlite3/sqlite3.dart';

/// Vraie base de la version livrée (1.6.1, user_version 22), construite depuis
/// `fixtures/schema_v22.sql` puis remplie en SQL brut — jamais avec les classes
/// Drift courantes, qui ne connaissent que le schéma d'aujourd'hui.
void createV22Database(File file, {void Function(Database raw)? fill}) {
  final Database raw = sqlite3.open(file.path);
  // La 1.6.1 laissait déjà son fichier en journal WAL.
  raw.execute('PRAGMA journal_mode = WAL');
  raw.execute(File('test/core/storage/database/fixtures/schema_v22.sql').readAsStringSync());
  fill?.call(raw);
  raw.execute('PRAGMA user_version = 22');
  raw.close();
}

/// Ouverture comme en production (copie avant mise à jour comprise).
AppDatabase openDatabase(File file) =>
    AppDatabase.forTesting(NativeDatabase(file, setup: AppDatabase.configureConnection));

void insertPlaylist(
  Database raw,
  String id, {
  String vibe = 'minimal',
  int? position,
  String? sourceManifestId,
  String? originalCreator,
  String bgColors = '[]',
}) {
  raw.execute(
    'INSERT INTO playlists (id, title, vibe_style, carousel_position, source_manifest_id, original_creator, '
    'bg_colors, description, version, custom_accent_color, cover_image_path) '
    "VALUES (?, ?, ?, ?, ?, ?, ?, 'desc', 3, 'FF112233', '/covers/c.jpg')",
    [id, 'Titre $id', vibe, position, sourceManifestId, originalCreator, bgColors],
  );
}

void insertTrack(Database raw, String id) {
  raw.execute(
    'INSERT INTO tracks (id, title, album, release_year, artists, duration_seconds, file_path, play_count, '
    "enrichment_status, identity_locked) VALUES (?, ?, 'Alb', 1999, '[\"A\",\"B\"]', 200, ?, 7, "
    "'enrichedAutoItunes', 1)",
    [id, 'Morceau $id', '/m/$id.mp3'],
  );
  raw.execute("INSERT INTO track_artists VALUES (?, 'A', 0)", [id]);
  raw.execute("INSERT INTO track_artists VALUES (?, 'B', 1)", [id]);
}

/// Instantané de liste noire tel que la 1.6.1 l'écrivait : sans `releaseDate`.
const String v22Snapshot = '{"version":2,"trackKey":"hidden","track":{"id":"hidden","title":"Caché","album":"Alb",'
    '"releaseYear":2001,"artists":["A"],"durationSeconds":180,"bpm":120,"trimStartMs":0,"trimEndMs":0,'
    '"filePath":"/m/hidden.mp3","coverArtPath":"","tags":["pop"],"createdAt":1700000000000,'
    '"requiresUserReview":false,"playCount":4,"lastPlayedAt":null,"lastModifiedEpochMs":0,"fileHash":null,'
    '"trackNumber":2,"discNumber":1,"trackCount":10,"enrichmentAttempts":0,"enrichmentStatus":"enrichedManualEdit",'
    '"estimatedBpm":null,"identityLocked":true,"overwriteOnEnrich":false},'
    '"playlists":[{"id":"local-1","position":3,"pending":false}]}';

/// Jeu de données complet : les trois familles, un ordre de carrousel, toutes
/// les Vibes utiles, des titres, des liens, un titre grisé, une liste noire.
/// Ordre d'insertion (rowid) volontairement différent de l'ordre attendu.
void fillV22Library(Database raw) {
  insertPlaylist(raw, 'local-1', vibe: 'minimal', position: 1);
  insertPlaylist(raw, 'all-imported-tracks', vibe: 'minimal');
  insertPlaylist(raw, 'fork-a', vibe: 'glassmorphism', position: 0, sourceManifestId: 'm1');
  insertPlaylist(raw, 'local-2', vibe: 'retro', position: 0);
  insertPlaylist(raw, 'liked-tracks', vibe: 'retro');
  insertPlaylist(raw, 'fork-b', vibe: 'custom', originalCreator: 'Alice', bgColors: '["FF000000","FFFFFFFF"]');
  insertPlaylist(raw, 'local-3', vibe: 'neon');
  insertPlaylist(raw, 'local-4', vibe: 'organic');
  insertPlaylist(raw, 'local-5', vibe: 'oled');

  for (final String id in ['t1', 't2', 't3']) {
    insertTrack(raw, id);
  }
  raw.execute("INSERT INTO playlist_tracks VALUES ('local-1', 't1', 0, 0, 0)");
  raw.execute("INSERT INTO playlist_tracks VALUES ('local-1', 't2', 2, 1, 1)");
  for (int i = 0; i < 3; i++) {
    raw.execute("INSERT INTO playlist_tracks VALUES ('all-imported-tracks', 't${i + 1}', $i, 0, 0)");
  }
  raw.execute('INSERT INTO playlist_missing_tracks (playlist_id, position, title, artist, album, sanitized_key, '
      "match_key) VALUES ('local-1', 1, 'Grisé', 'G', '', 'grise__g', 'grise|g')");
  raw.execute(
    'INSERT INTO blacklisted_tracks (file_path, title, artists, reason, blacklisted_at, track_snapshot) '
    "VALUES ('/m/hidden.mp3', 'Caché', '[\"A\"]', 'manual', 1700000000, ?)",
    [v22Snapshot],
  );
  raw.execute("INSERT INTO track_bass_envelopes VALUES ('t1', x'010203')");
}

/// Lignes brutes d'une requête, sur une connexion à part.
List<Map<String, Object?>> readRows(File file, String sql) {
  final Database raw = sqlite3.open(file.path);
  try {
    return [for (final Row row in raw.select(sql)) Map<String, Object?>.of(row)];
  } finally {
    raw.close();
  }
}

int readUserVersion(File file) => readRows(file, 'PRAGMA user_version').single['user_version']! as int;

/// Tables, colonnes (nom -> type, NOT NULL, défaut, clé) et index déclarés.
Map<String, Object> readSchema(File file) {
  final Map<String, Object> schema = {};
  for (final Map<String, Object?> object in readRows(
      file, "SELECT type, name, tbl_name FROM sqlite_master WHERE type IN ('table', 'index') AND sql IS NOT NULL")) {
    final String name = object['name']! as String;
    if (name.startsWith('sqlite_')) continue;
    if (object['type'] == 'table') {
      schema['table $name'] = {
        for (final Map<String, Object?> column in readRows(file, 'PRAGMA table_info("$name")'))
          column['name']! as String:
              '${column['type']} notnull=${column['notnull']} default=${column['dflt_value']} pk=${column['pk']}',
      };
    } else {
      schema['index $name'] = [
        object['tbl_name'],
        for (final Map<String, Object?> column in readRows(file, 'PRAGMA index_info("$name")')) column['name'],
      ];
    }
  }
  return schema;
}
