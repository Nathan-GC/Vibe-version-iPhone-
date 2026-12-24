import 'package:drift/drift.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/coalesced_watch.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/theme/vibe_engine/playlist_vibe_resolver.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../domain/playlist_editor_entry.dart';
import '../domain/playlist_summary.dart';
import 'playlist_repository.dart';

/// Les caractères que `String.trim()` enlève : le `trim` de SQLite n'enlève
/// seul que l'espace.
const String _blanks = 'char(9,10,11,12,13,32,133,160,5760,8192,8193,8194,8195,8196,8197,8198,8199,8200,8201,8202,'
    '8232,8233,8239,8287,12288,65279)';

/// Les titres qui peuvent donner une pochette : non masqués, fichier local (même
/// règle que `isRemoteCoverPath`).
const String _coverRows = 'FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id '
    "WHERE pt.hidden = 0 AND t.cover_art_path <> '' "
    "AND substr(t.cover_art_path, 1, 7) <> 'http://' AND substr(t.cover_art_path, 1, 8) <> 'https://'";

/// Le premier titre de chaque album, 8 albums au plus par playlist. SQLite ne
/// met en minuscules que l'ASCII : il sépare parfois deux écritures d'un même
/// album, jamais l'inverse, et [_compose] les réunit. Sans album : par fichier.
const int _coverCandidates = 8;
const String _candidatesQuery = 'SELECT playlist_id, album, path FROM ('
    'SELECT playlist_id, album, path, ROW_NUMBER() OVER (PARTITION BY playlist_id ORDER BY position, track_id) AS n '
    'FROM (SELECT pt.playlist_id, pt.position, pt.track_id, t.album, t.cover_art_path AS path, ROW_NUMBER() OVER ('
    'PARTITION BY pt.playlist_id, lower(trim(t.album, $_blanks)), '
    "CASE WHEN trim(t.album, $_blanks) = '' THEN t.cover_art_path END "
    'ORDER BY pt.position, pt.track_id) AS in_album $_coverRows) WHERE in_album = 1) '
    'WHERE n <= $_coverCandidates ORDER BY playlist_id, n';

/// La règle de la mosaïque, sur des couples (album, pochette) dans l'ordre de la
/// playlist : une pochette par album, jamais deux fois le même fichier, 4 au
/// plus. `skippedAlbum` : un album pas encore pris a été écarté parce que son
/// fichier l'était déjà.
({List<String> covers, bool skippedAlbum}) _compose(Iterable<(String, String)> rows) {
  final Map<String, String> coverOfAlbum = {};
  bool skippedAlbum = false;
  for (final (String rawAlbum, String path) in rows) {
    final String album = rawAlbum.trim().toLowerCase();
    if (coverOfAlbum.containsValue(path)) {
      skippedAlbum |= album.isNotEmpty && !coverOfAlbum.containsKey(album);
      continue;
    }
    coverOfAlbum.putIfAbsent(album.isEmpty ? path : album, () => path);
    if (coverOfAlbum.length == 4) break;
  }
  return (covers: coverOfAlbum.values.toList(), skippedAlbum: skippedAlbum);
}

class DriftPlaylistRepository implements PlaylistRepository {
  DriftPlaylistRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<List<Playlist>> watchAll() => _db.select(_db.playlists).watch();

  @override
  Stream<Playlist?> watchPlaylist(String playlistId) {
    return (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).watchSingleOrNull();
  }

  @override
  Future<Playlist?> findImportTarget(String manifestId) async {
    if (manifestId != kLikedPlaylistId && manifestId != kAllImportedPlaylistId) {
      final Playlist? own = await (_db.select(_db.playlists)
            ..where((p) => p.id.equals(manifestId) & p.artistKey.isNull()))
          .getSingleOrNull();
      if (own != null) return own;
    }
    // Plusieurs forks d'une même source sont possibles : `getSingleOrNull`
    // levait une exception, on prend le plus récent.
    return (_db.select(_db.playlists)
          ..where((p) => p.sourceManifestId.equals(manifestId) & p.artistKey.isNull())
          ..orderBy([(p) => OrderingTerm.desc(p.createdAt), (p) => OrderingTerm.desc(p.id)])
          ..limit(1))
        .getSingleOrNull();
  }

  @override
  Future<Playlist> createEmpty({required String title, required VibePreset vibeStyle}) async {
    final String id = 'local-${DateTime.now().millisecondsSinceEpoch}';
    await _db.into(_db.playlists).insert(
          PlaylistsCompanion.insert(id: id, title: title, vibeStyle: Value(vibeStyle)),
        );
    return (_db.select(_db.playlists)..where((p) => p.id.equals(id))).getSingle();
  }

  @override
  Future<Playlist> ensureLikedPlaylist() async {
    final Playlist? existing =
        await (_db.select(_db.playlists)..where((p) => p.id.equals(kLikedPlaylistId))).getSingleOrNull();
    if (existing != null) return existing;

    await _db.into(_db.playlists).insert(
          PlaylistsCompanion.insert(
            id: kLikedPlaylistId,
            title: 'Titres likés',
            vibeStyle: const Value(VibePreset.retro),
          ),
        );
    return (_db.select(_db.playlists)..where((p) => p.id.equals(kLikedPlaylistId))).getSingle();
  }

  /// Deux tables fusionnées (morceaux + titres grisés) : un simple
  /// `query.watch()` ne suivrait que l'une d'elles. Réémet après chaque
  /// modification de l'une des tables concernées, rafales fusionnées (voir
  /// [watchCoalesced]).
  @override
  Stream<List<PlaylistEditorEntry>> watchEditorEntries(String playlistId) => watchCoalesced(
        _db.tableUpdates(TableUpdateQuery.onAllTables([_db.playlistTracks, _db.playlistMissingTracks, _db.tracks])),
        () => _loadEntries(playlistId),
      );

  @override
  Stream<Map<String, PlaylistSummary>> watchSummaries() => watchCoalesced(
        _db.tableUpdates(TableUpdateQuery.onAllTables([_db.playlistTracks, _db.playlistMissingTracks, _db.tracks])),
        _loadSummaries,
      );

  Future<Map<String, PlaylistSummary>> _loadSummaries() async {
    final Map<String, int> visible = await _countByPlaylist(
      'SELECT pt.playlist_id, COUNT(*) AS n FROM playlist_tracks pt JOIN tracks t ON t.id = pt.track_id '
      'WHERE pt.hidden = 0 GROUP BY pt.playlist_id',
    );
    final Map<String, int> missing = await _countByPlaylist(
      'SELECT playlist_id, COUNT(*) AS n FROM playlist_missing_tracks GROUP BY playlist_id',
    );
    final Map<String, List<(String, String)>> candidates = {};
    for (final QueryRow row in await _db.customSelect(_candidatesQuery).get()) {
      (candidates[row.read<String>('playlist_id')] ??= []).add((row.read<String>('album'), row.read<String>('path')));
    }

    final Map<String, List<String>> covers = {};
    for (final MapEntry(key: id, value: rows) in candidates.entries) {
      var composed = _compose(rows);
      // Les candidats ne suffisent plus à coup sûr (fichier partagé entre deux
      // albums, ou 8 écritures qui n'en font que quelques-unes) : on relit
      // cette playlist en entier.
      if (composed.skippedAlbum || (composed.covers.length < 4 && rows.length == _coverCandidates)) {
        final List<QueryRow> all = await _db.customSelect(
          'SELECT t.album, t.cover_art_path AS path $_coverRows AND pt.playlist_id = ?1 '
          'ORDER BY pt.position, pt.track_id',
          variables: [Variable<String>(id)],
        ).get();
        composed = _compose([for (final QueryRow row in all) (row.read<String>('album'), row.read<String>('path'))]);
      }
      covers[id] = composed.covers;
    }

    return {
      for (final String id in {...visible.keys, ...missing.keys, ...covers.keys})
        id: PlaylistSummary(visible: visible[id] ?? 0, missing: missing[id] ?? 0, covers: covers[id] ?? const []),
    };
  }

  Future<Map<String, int>> _countByPlaylist(String sql) async => {
        for (final QueryRow row in await _db.customSelect(sql).get())
          row.read<String>('playlist_id'): row.read<int>('n'),
      };

  Future<List<PlaylistEditorEntry>> _loadEntries(String playlistId) async {
    final query = _db.select(_db.playlistTracks).join([
      innerJoin(_db.tracks, _db.tracks.id.equalsExp(_db.playlistTracks.trackId)),
    ])
      ..where(_db.playlistTracks.playlistId.equals(playlistId))
      ..orderBy([OrderingTerm.asc(_db.playlistTracks.position)]);

    final List<PlaylistEditorEntry> entries = [
      for (final row in await query.get())
        PlaylistEditorEntry(
          track: row.readTable(_db.tracks),
          isPendingPlacement: row.readTable(_db.playlistTracks).isPendingPlacement,
          addedSinceSave: row.readTable(_db.playlistTracks).addedSinceSave,
          hidden: row.readTable(_db.playlistTracks).hidden,
          position: row.readTable(_db.playlistTracks).position,
        ),
    ];
    final List<PlaylistMissingTrack> missing =
        await (_db.select(_db.playlistMissingTracks)..where((m) => m.playlistId.equals(playlistId))).get();
    if (missing.isEmpty) return entries;

    // Tri stable : à position égale (cas limite), le morceau lisible passe
    // avant le titre grisé.
    return [...entries, ...missing.map(PlaylistEditorEntry.missing)]..sort((a, b) {
        final int byPosition = a.position.compareTo(b.position);
        if (byPosition != 0) return byPosition;
        return (a.isMissing ? 1 : 0).compareTo(b.isMissing ? 1 : 0);
      });
  }

  @override
  Future<List<Track>> fetchOrderedTracks(String playlistId) async {
    final List<PlaylistEditorEntry> entries = await _loadEntries(playlistId);
    return [
      for (final PlaylistEditorEntry entry in entries)
        if (entry.track != null && !entry.hidden) entry.track!,
    ];
  }

  /// Les lignes présentes en base mais absentes de [orderedEntries] (morceau
  /// ajouté pendant que l'éditeur était ouvert) ne sont JAMAIS supprimées :
  /// elles sont replacées après les entrées listées, dans leur ordre relatif
  /// actuel, avec leurs drapeaux `is_pending_placement` / `added_since_save`
  /// intacts.
  ///
  /// [keepPending] (enregistrement partiel) : chaque morceau listé conserve
  /// l'état `is_pending_placement` de sa ligne actuelle en base (lue ici, pas
  /// celle d'une entrée possiblement périmée) ; sinon il est purgé.
  @override
  Future<void> commitOrder(String playlistId, List<PlaylistEditorEntry> orderedEntries, {bool keepPending = false}) {
    return _db.transaction(() async {
      final List<PlaylistTrack> existing = await (_db.select(_db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get();
      final Map<String, PlaylistTrack> existingById = {for (final PlaylistTrack row in existing) row.trackId: row};
      final Set<String> listedIds = {
        for (final PlaylistEditorEntry entry in orderedEntries)
          if (entry.track != null) entry.track!.id,
      };

      await (_db.delete(_db.playlistTracks)..where((t) => t.playlistId.equals(playlistId))).go();

      final List<PlaylistTracksCompanion> rows = [];
      for (int i = 0; i < orderedEntries.length; i++) {
        final PlaylistEditorEntry entry = orderedEntries[i];
        final Track? track = entry.track;
        if (track != null) {
          // Retiré de la playlist pendant l'édition (liste noire, autre
          // écran) : jamais ressuscité depuis une liste périmée.
          if (!existingById.containsKey(track.id)) continue;
          rows.add(PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            trackId: track.id,
            position: i,
            isPendingPlacement: Value(keepPending && (existingById[track.id]?.isPendingPlacement ?? false)),
            // Lu en base, comme ci-dessus : l'entrée peut dater d'avant le masquage.
            hidden: Value(existingById[track.id]!.hidden),
          ));
        } else {
          await (_db.update(_db.playlistMissingTracks)..where((m) => m.id.equals(entry.missing!.id)))
              .write(PlaylistMissingTracksCompanion(position: Value(i)));
        }
      }
      int next = orderedEntries.length;
      for (final PlaylistTrack leftover in existing) {
        if (listedIds.contains(leftover.trackId)) continue;
        rows.add(PlaylistTracksCompanion.insert(
          playlistId: playlistId,
          trackId: leftover.trackId,
          position: next++,
          isPendingPlacement: Value(leftover.isPendingPlacement),
          addedSinceSave: Value(leftover.addedSinceSave),
          hidden: Value(leftover.hidden),
        ));
      }
      if (rows.isNotEmpty) await _db.batch((batch) => batch.insertAll(_db.playlistTracks, rows));

      // Playlist d'artiste : l'ordre chronologique ne doit plus écraser ce choix.
      await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId) & p.artistKey.isNotNull()))
          .write(const PlaylistsCompanion(manualOrder: Value(true)));
      await _bumpVersion(playlistId);
    });
  }

  @override
  Future<void> setHidden(String playlistId, String trackId, {required bool hidden}) {
    return (_db.update(_db.playlistTracks)..where((t) => t.playlistId.equals(playlistId) & t.trackId.equals(trackId)))
        .write(PlaylistTracksCompanion(hidden: Value(hidden)));
  }

  @override
  Future<int> discardAdditionsSinceSave(String playlistId) {
    // "Tous les titres importés" reste toujours la bibliothèque entière.
    if (playlistId == kAllImportedPlaylistId) return Future.value(0);
    return (_db.delete(_db.playlistTracks)
          ..where((t) => t.playlistId.equals(playlistId) & t.addedSinceSave.equals(true)))
        .go();
  }

  @override
  Future<void> linkMissingEntry(int missingId, String trackId) {
    return _db.transaction(() async {
      final PlaylistMissingTrack? missing =
          await (_db.select(_db.playlistMissingTracks)..where((m) => m.id.equals(missingId))).getSingleOrNull();
      if (missing == null) return;
      final bool alreadyInPlaylist = await (_db.select(_db.playlistTracks)
            ..where((t) => t.playlistId.equals(missing.playlistId) & t.trackId.equals(trackId)))
          .getSingleOrNull()
          .then((row) => row != null);
      if (!alreadyInPlaylist) {
        await _db.into(_db.playlistTracks).insert(
              PlaylistTracksCompanion.insert(
                playlistId: missing.playlistId,
                trackId: trackId,
                position: missing.position,
                isPendingPlacement: const Value(false),
              ),
            );
      }
      await (_db.delete(_db.playlistMissingTracks)..where((m) => m.id.equals(missingId))).go();
    });
  }

  @override
  Future<void> removeMissingEntry(int missingId) {
    return (_db.delete(_db.playlistMissingTracks)..where((m) => m.id.equals(missingId))).go();
  }

  @override
  Future<void> updateVibeStyle(String playlistId, VibePreset vibeStyle) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(vibeStyle: Value(vibeStyle)));
  }

  @override
  Future<void> updateCustomVibe(
    String playlistId, {
    required List<Color> colors,
    required Color accentColor,
    required String backgroundImagePath,
    required VibeCustomEffect effect,
    required String backgroundVideoPath,
  }) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId))).write(
      PlaylistsCompanion(
        vibeStyle: const Value(VibePreset.custom),
        bgColors: Value(colors.map(colorToHex).toList()),
        customAccentColor: Value(colorToHex(accentColor)),
        customBackgroundImagePath: Value(backgroundImagePath),
        customEffect: Value(effect),
        customBackgroundVideoPath: Value(backgroundVideoPath),
      ),
    );
  }

  @override
  Future<void> updateCoverImagePath(String playlistId, String path) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(coverImagePath: Value(path)));
  }

  @override
  Future<void> updateShowCoverImage(String playlistId, bool showCoverImage) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(showCoverImage: Value(showCoverImage)));
  }

  @override
  Future<void> updateWindowBackgroundImagePath(String playlistId, String path) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(windowBackgroundImagePath: Value(path)));
  }

  @override
  Future<void> updateWindowAnimation(String playlistId, WindowAnimation animation) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(windowAnimation: Value(animation)));
  }

  @override
  Future<void> updateWindowRain(String playlistId, bool rain) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(windowRain: Value(rain)));
  }

  @override
  Future<void> renamePlaylist(String playlistId, String title) {
    return (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(title: Value(title)));
  }

  @override
  Future<void> deletePlaylist(String playlistId) {
    return _db.transaction(() async {
      await (_db.delete(_db.playlistTracks)..where((t) => t.playlistId.equals(playlistId))).go();
      await (_db.delete(_db.playlistMissingTracks)..where((m) => m.playlistId.equals(playlistId))).go();
      await (_db.delete(_db.carouselItems)..where((i) => i.playlistId.equals(playlistId))).go();
      await (_db.delete(_db.playlists)..where((p) => p.id.equals(playlistId))).go();
    });
  }

  Future<void> _bumpVersion(String playlistId) async {
    final Playlist current = await (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).getSingle();
    await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(version: Value(current.version + 1)));
  }
}
