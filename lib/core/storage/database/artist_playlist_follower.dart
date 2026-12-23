import 'package:drift/drift.dart';

import '../../../features/discovery/data/drift_artist_repository.dart';
import '../../../features/playlists/data/drift_playlist_repository.dart';
import '../metadata_extractor/artist_name_normalizer.dart';
import 'app_database.dart';

/// La playlist d'un artiste, ses réglages et sa place suivent son nom (D20, P7).
/// À appeler dans la transaction qui renomme, APRÈS la réécriture de
/// `track_artists`.
class ArtistPlaylistFollower {
  ArtistPlaylistFollower(this._db);

  final AppDatabase _db;

  /// Des titres de [sourceName] sont passés à [targetName].
  Future<void> follow(String sourceName, String targetName) async {
    final String from = ArtistNameNormalizer.normalizeForGrouping(sourceName);
    final String to = ArtistNameNormalizer.normalizeForGrouping(targetName);
    final Playlist? source = await _of(from);
    if (source == null) return;
    // Autre écriture du même nom : seul le titre peut changer.
    if (from == to) return _retitle(source, targetName);
    // L'artiste a encore des titres : sa playlist reste la sienne.
    if ((await DriftArtistRepository(_db).fetchSpellings(from)).isNotEmpty) return;

    final Playlist? target = await _of(to);
    if (target == null) {
      await _write(source.id, PlaylistsCompanion(artistKey: Value(to), title: Value(targetName)));
      return;
    }
    // La cible a déjà ses réglages : elle ne reprend que les places de la
    // source, dans les carrousels où elle n'est pas.
    final Set<String> taken = {
      for (final CarouselItem item in await _itemsOf(target.id)) item.carouselId,
    };
    for (final CarouselItem item in await _itemsOf(source.id)) {
      if (taken.contains(item.carouselId)) continue;
      await (_db.update(_db.carouselItems)
            ..where((i) => i.carouselId.equals(item.carouselId) & i.playlistId.equals(source.id)))
          .write(CarouselItemsCompanion(playlistId: Value(target.id)));
    }
    await DriftPlaylistRepository(_db).deletePlaylist(source.id);
    await _retitle(target, targetName);
  }

  /// Le titre ne change que si tous les titres de l'artiste ont adopté [name].
  Future<void> _retitle(Playlist playlist, String name) async {
    if (playlist.title == name) return;
    final List<String> spellings = await DriftArtistRepository(_db).fetchSpellings(playlist.artistKey!);
    if (spellings.every((spelling) => spelling == name)) {
      await _write(playlist.id, PlaylistsCompanion(title: Value(name)));
    }
  }

  Future<Playlist?> _of(String artistKey) =>
      (_db.select(_db.playlists)..where((p) => p.artistKey.equals(artistKey))).getSingleOrNull();

  Future<List<CarouselItem>> _itemsOf(String playlistId) =>
      (_db.select(_db.carouselItems)..where((i) => i.playlistId.equals(playlistId))).get();

  Future<void> _write(String playlistId, PlaylistsCompanion values) =>
      (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId))).write(values);
}
