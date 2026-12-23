import 'package:drift/drift.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/coalesced_watch.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/theme/vibe_engine/playlist_vibe_resolver.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../domain/playlist_editor_entry.dart';
import 'playlist_repository.dart';

class DriftPlaylistRepository implements PlaylistRepository {
  DriftPlaylistRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<List<Playlist>> watchAll() => _db.select(_db.playlists).watch();

  /// « Mes playlists » : ses playlists, plus celles qu'aucun carrousel ne range
  /// (règle assurée ici, à la lecture, pour qu'aucun chemin de création ou de
  /// suppression ne puisse l'oublier), jamais les playlists d'artiste. Ordre :
  /// les positions enregistrées ; les playlists sans position à la fin, par
  /// création — sauf les deux playlists système, qui passent en tête.
  /// Tri en SQL (le `List.sort` de Dart n'est pas stable).
  Selectable<Playlist> _myPlaylists() {
    return _db.customSelect(
      'SELECT p.* FROM playlists p '
      'LEFT JOIN carousel_items i ON i.playlist_id = p.id AND i.carousel_id = ?1 '
      'WHERE p.artist_key IS NULL AND (i.playlist_id IS NOT NULL OR NOT EXISTS ('
      'SELECT 1 FROM carousel_items o JOIN carousels c ON c.id = o.carousel_id WHERE o.playlist_id = p.id)) '
      'ORDER BY CASE WHEN i.position IS NOT NULL THEN 1 WHEN p.id IN (?2, ?3) THEN 0 ELSE 2 END, '
      'i.position, p.id <> ?2, p.rowid',
      variables: [
        Variable.withString(kMyPlaylistsCarouselId),
        Variable.withString(kLikedPlaylistId),
        Variable.withString(kAllImportedPlaylistId),
      ],
      readsFrom: {_db.playlists, _db.carousels, _db.carouselItems},
    ).map((row) => _db.playlists.map(row.data));
  }

  @override
  Stream<List<Playlist>> watchCarousel() => _myPlaylists().watch();

  @override
  Future<void> reorderCarousel(List<String> orderedIds) {
    return _db.transaction(() async {
      final List<String> current = [for (final Playlist p in await _myPlaylists().get()) p.id];
      // L'écran ne donne que les ids d'une famille : ils échangent entre eux les
      // emplacements qu'ils occupent, les autres playlists ne bougent pas.
      final Set<String> moved = orderedIds.where(current.contains).toSet();
      final Iterator<String> next = moved.iterator;
      final List<String> order = [
        for (final String id in current) moved.contains(id) ? (next..moveNext()).current : id,
      ];
      for (int i = 0; i < order.length; i++) {
        await _db.into(_db.carouselItems).insertOnConflictUpdate(
              CarouselItemsCompanion.insert(carouselId: kMyPlaylistsCarouselId, playlistId: order[i], position: i),
            );
      }
    });
  }

  @override
  Stream<Playlist?> watchPlaylist(String playlistId) {
    return (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).watchSingleOrNull();
  }

  @override
  Future<Playlist?> findImportTarget(String manifestId) async {
    if (manifestId != kLikedPlaylistId && manifestId != kAllImportedPlaylistId) {
      final Playlist? own =
          await (_db.select(_db.playlists)..where((p) => p.id.equals(manifestId))).getSingleOrNull();
      if (own != null) return own;
    }
    // Plusieurs forks d'une même source sont possibles : `getSingleOrNull`
    // levait une exception, on prend le plus récent.
    return (_db.select(_db.playlists)
          ..where((p) => p.sourceManifestId.equals(manifestId))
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
        if (entry.track != null) entry.track!,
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
        ));
      }
      if (rows.isNotEmpty) await _db.batch((batch) => batch.insertAll(_db.playlistTracks, rows));

      await _bumpVersion(playlistId);
    });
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
  Future<void> incrementVersion(String playlistId) => _bumpVersion(playlistId);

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
