import 'dart:convert';

import 'package:drift/drift.dart';

import '../../../core/identity/track_match_key.dart';
import '../../../core/playlist_manifest/manifest_track_ref.dart';
import '../../../core/playlist_manifest/playlist_manifest.dart';
import '../../../core/playlist_manifest/tune_my_music_csv.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../diff/domain/diff_result.dart';
import 'import_track_matcher.dart';

/// Export / import / mise à jour de playlists via le manifeste JSON commun.
///
/// Import en deux temps, pour laisser l'utilisateur trancher entre les deux :
///  1. [loadMatcher] : matching automatique contre la bibliothèque locale
///     (voir ImportTrackMatcher) — ce qui n'est pas sûr part au matching
///     manuel (ImportMatchingScreen) ;
///  2. [importAsNewPlaylist] / [applyUpdate] avec la résolution finale, un
///     `trackId` (ou `null`) par titre du manifeste : les titres sans morceau
///     local deviennent des titres grisés ([PlaylistMissingTracks]) à leur
///     position d'origine, jamais lus, dégrisés automatiquement plus tard.
class PlaylistManifestService {
  PlaylistManifestService(this._db);

  final AppDatabase _db;

  /// Manifeste d'une playlist locale, titres grisés compris (à leur place) :
  /// réexporter une playlist importée ne perd pas les titres introuvables.
  Future<PlaylistManifest> buildManifest(String playlistId) async {
    final Playlist playlist = await (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).getSingle();

    return PlaylistManifest(
      id: playlist.id,
      title: playlist.title,
      description: playlist.description,
      version: playlist.version,
      tags: playlist.tags,
      vibeStyle: playlist.vibeStyle.name,
      tracks: await _orderedRefs(playlistId),
    );
  }

  /// JSON indenté prêt à être enregistré. Sans auteur : invisible dans l'app, son nom partirait chez les
  /// autres sans que l'utilisateur le voie.
  static String manifestJson(PlaylistManifest manifest) =>
      const JsonEncoder.withIndent('  ').convert(manifest.toJson());

  /// Contenu des CSV pour Tune My Music : mêmes titres, même ordre que le JSON.
  static List<String> tuneMyMusicCsv(PlaylistManifest manifest) {
    return tuneMyMusicCsvFiles(playlistTitle: manifest.title, tracks: [
      // « Unknown » est le repère interne d'un artiste absent : Tune My Music le chercherait comme un nom.
      for (final ManifestTrackRef ref in manifest.tracks)
        ref.artist == 'Unknown' ? ManifestTrackRef(title: ref.title, artist: '', album: ref.album) : ref,
    ]);
  }

  /// Nom de fichier proposé pour l'export (« Ma playlist.json », « Ma playlist (1 sur 3).csv »).
  static String exportFileNameFor(String playlistTitle, {String extension = 'json', int part = 1, int parts = 1}) {
    final String safe = playlistTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return '${safe.isEmpty ? 'playlist' : safe}${parts > 1 ? ' ($part sur $parts)' : ''}.$extension';
  }

  /// La bibliothèque n'est lue qu'une fois pour toutes les playlists d'un fichier.
  Future<ImportTrackMatcher> loadMatcher() async => ImportTrackMatcher(await _db.select(_db.tracks).get());

  /// Crée la playlist importée. Elle devient celle de l'utilisateur : l'auteur
  /// écrit dans le fichier n'est pas gardé.
  Future<Playlist> importAsNewPlaylist(PlaylistManifest manifest, List<String?> resolution) async {
    // L'identifiant finit dans une adresse et dans des noms de fichiers : celui d'un fichier fait hors de Vibe n'y
    // sert que s'il est sans risque. `sourceManifestId` garde le lien avec le fichier.
    final String newId = RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(manifest.id)
        ? '${manifest.id}-fork-${DateTime.now().millisecondsSinceEpoch}'
        : 'import-${DateTime.now().microsecondsSinceEpoch}';

    await _db.transaction(() async {
      await _db.into(_db.playlists).insert(
            PlaylistsCompanion.insert(
              id: newId,
              title: manifest.title,
              description: Value(manifest.description),
              sourceManifestId: Value(manifest.id),
              version: Value(manifest.version),
              tags: Value(manifest.tags),
              vibeStyle: Value(vibePresetFromName(manifest.vibeStyle)),
            ),
          );
      await _writeEntries(newId, manifest.tracks, resolution);
    });

    return (_db.select(_db.playlists)..where((p) => p.id.equals(newId))).getSingle();
  }

  /// « Mettre à jour » : remplace le contenu de la playlist (morceaux
  /// ET titres grisés) par celui du manifeste entrant, met à jour `version`.
  /// Un titre masqué toujours présent le reste.
  Future<Playlist> applyUpdate(String playlistId, PlaylistManifest incoming, List<String?> resolution) async {
    await _db.transaction(() async {
      final List<PlaylistTrack> hiddenRows = await (_db.select(_db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId) & t.hidden.equals(true)))
          .get();
      await (_db.delete(_db.playlistTracks)..where((t) => t.playlistId.equals(playlistId))).go();
      await (_db.delete(_db.playlistMissingTracks)..where((m) => m.playlistId.equals(playlistId))).go();
      await _writeEntries(playlistId, incoming.tracks, resolution,
          hidden: {for (final PlaylistTrack row in hiddenRows) row.trackId});
      await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
          .write(PlaylistsCompanion(version: Value(incoming.version)));
    });

    return (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).getSingle();
  }

  Future<DiffResult> computeDiff(String playlistId, PlaylistManifest incoming) async {
    // Même clé tolérante que le matching d'import (titre + artiste
    // normalisés, sans album) : un titre associé à "Move feat. X" localement
    // n'apparaît pas comme retiré/ajouté face au "Move" du manifeste — la clé
    // exacte (album compris) gonflait l'aperçu de faux changements.
    String keyOf(ManifestTrackRef ref) => buildTrackMatchKey(title: ref.title, artist: ref.artist);
    final Map<String, ManifestTrackRef> localByKey = {
      for (final ManifestTrackRef ref in await _orderedRefs(playlistId)) keyOf(ref): ref,
    };
    final Map<String, ManifestTrackRef> incomingByKey = {for (final t in incoming.tracks) keyOf(t): t};

    // Les clés des maps sont déjà dédoublonnées en gardant la 1re position :
    // `_writeEntries` ne réinsère pas un doublon, le comparer au manifeste
    // brut proposerait une mise à jour à chaque réimport.
    final List<String> localKeys = localByKey.keys.toList();
    final List<String> incomingKeys = incomingByKey.keys.toList();
    final List<String> commonLocal = localKeys.where(incomingByKey.containsKey).toList();
    final List<String> commonIncoming = incomingKeys.where(localByKey.containsKey).toList();

    return DiffResult(
      added: [
        for (final e in incomingByKey.entries)
          if (!localByKey.containsKey(e.key)) e.value,
      ],
      removed: [
        for (final e in localByKey.entries)
          if (!incomingByKey.containsKey(e.key)) e.value,
      ],
      contentChanged: !_sameKeys(localKeys, incomingKeys),
      orderChanged: !_sameKeys(commonLocal, commonIncoming),
    );
  }

  static bool _sameKeys(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Écrit un titre par position `i` du manifeste : morceau local si
  /// `resolution[i]` est renseigné, titre grisé sinon. Un morceau déjà placé
  /// plus haut (doublon) n'est pas réinséré — clé primaire (playlist,
  /// morceau).
  Future<void> _writeEntries(String playlistId, List<ManifestTrackRef> refs, List<String?> resolution,
      {Set<String> hidden = const {}}) async {
    if (resolution.length != refs.length) {
      throw ArgumentError('Résolution incomplète : ${resolution.length} choix pour ${refs.length} titres');
    }
    final Set<String> placed = {};
    final List<PlaylistTracksCompanion> tracks = [];
    final List<PlaylistMissingTracksCompanion> missing = [];

    for (int i = 0; i < refs.length; i++) {
      final String? trackId = resolution[i];
      final ManifestTrackRef ref = refs[i];
      if (trackId != null) {
        if (!placed.add(trackId)) continue;
        tracks.add(PlaylistTracksCompanion.insert(
          playlistId: playlistId,
          trackId: trackId,
          position: i,
          isPendingPlacement: const Value(false),
          hidden: Value(hidden.contains(trackId)),
        ));
      } else {
        missing.add(PlaylistMissingTracksCompanion.insert(
          playlistId: playlistId,
          position: i,
          title: ref.title,
          artist: ref.artist,
          album: Value(ref.album ?? ''),
          sanitizedKey: ref.sanitizedKey,
          matchKey: buildTrackMatchKey(title: ref.title, artist: ref.artist),
        ));
      }
    }

    await _db.batch((batch) {
      if (tracks.isNotEmpty) batch.insertAll(_db.playlistTracks, tracks);
      if (missing.isNotEmpty) batch.insertAll(_db.playlistMissingTracks, missing);
    });
  }

  /// Titres de la playlist dans l'ordre d'affichage, morceaux et titres
  /// grisés fusionnés.
  ///
  /// Seul l'export de « Tous les titres importés » porte l'`id` interne de
  /// chaque morceau : il sert au futur renommage rapide, qui retrouve alors
  /// chaque titre par identifiant, même si l'ordre ou le nombre de titres de
  /// la bibliothèque a bougé entre l'export et le réimport. Les playlists
  /// partagées n'en ont pas besoin (et leur manifeste reste identique) ; les
  /// titres grisés n'ont aucun morceau local, donc jamais d'`id`.
  Future<List<ManifestTrackRef>> _orderedRefs(String playlistId) async {
    final bool withIds = playlistId == kAllImportedPlaylistId;
    final query = _db.select(_db.playlistTracks).join([
      innerJoin(_db.tracks, _db.tracks.id.equalsExp(_db.playlistTracks.trackId)),
    ])
      ..where(_db.playlistTracks.playlistId.equals(playlistId));
    final List<(int, ManifestTrackRef)> positioned = [
      for (final row in await query.get())
        (
          row.readTable(_db.playlistTracks).position,
          _toManifestRef(row.readTable(_db.tracks), withId: withIds),
        ),
    ];
    final List<PlaylistMissingTrack> missing =
        await (_db.select(_db.playlistMissingTracks)..where((m) => m.playlistId.equals(playlistId))).get();
    for (final PlaylistMissingTrack m in missing) {
      positioned.add(
          (m.position, ManifestTrackRef(title: m.title, artist: m.artist, album: m.album.isEmpty ? null : m.album)));
    }
    positioned.sort((a, b) => a.$1.compareTo(b.$1));
    return positioned.map((pair) => pair.$2).toList();
  }

  ManifestTrackRef _toManifestRef(Track track, {required bool withId}) => ManifestTrackRef(
        title: track.title,
        artist: track.artists.isNotEmpty ? track.artists.first : 'Unknown',
        album: track.album.isEmpty ? null : track.album,
        id: withId ? track.id : null,
      );
}
