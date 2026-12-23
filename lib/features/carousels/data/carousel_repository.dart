import 'package:drift/drift.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_repository.dart' show kAllImportedPlaylistId;
import '../../playlists/data/playlist_repository.dart' show kLikedPlaylistId;

/// Carrousels : de playlists dans « Mon espace », d'artistes dans Découverte.
///
/// SQLite n'applique pas les clés étrangères ici : toute lecture joint
/// `carousels`, pour ignorer les lignes d'un carrousel disparu.
class CarouselRepository {
  CarouselRepository(this._db);

  final AppDatabase _db;

  static int _created = 0;

  Stream<List<Carousel>> watchCarousels(CarouselKind kind) => _ofKind(kind).watch();

  Stream<List<Playlist>> watchPlaylists(String carouselId) => _playlists(carouselId).watch();

  /// Playlists aussi rangées dans un autre carrousel que [carouselId].
  Stream<Set<String>> watchIdsInOtherCarousels(String carouselId) =>
      _idsElsewhere(carouselId).watch().map((ids) => ids.toSet());

  /// Nouveau carrousel, en dernier de sa nature.
  Future<Carousel> create({required CarouselKind kind, required String title}) {
    return _db.transaction(() async {
      final List<Carousel> same = await _ofKind(kind).get();
      return _db.into(_db.carousels).insertReturning(CarouselsCompanion.insert(
            // Compteur : deux créations peuvent tomber dans la même milliseconde.
            id: 'carousel-${DateTime.now().millisecondsSinceEpoch}-${_created++}',
            kind: kind,
            title: title.trim(),
            position: same.isEmpty ? 0 : same.last.position + 1,
          ));
    });
  }

  Future<void> rename(String carouselId, String title) async {
    final String trimmed = title.trim();
    if (trimmed.isEmpty) return;
    await (_db.update(_db.carousels)..where((c) => c.id.equals(carouselId)))
        .write(CarouselsCompanion(title: Value(trimmed)));
  }

  /// Supprime le carrousel, jamais ses playlists. « Mes playlists » reste.
  Future<void> delete(String carouselId) async {
    if (carouselId == kMyPlaylistsCarouselId) return;
    await _db.transaction(() async {
      await (_db.delete(_db.carouselItems)..where((i) => i.carouselId.equals(carouselId))).go();
      await (_db.delete(_db.carousels)..where((c) => c.id.equals(carouselId))).go();
    });
  }

  /// Échange le carrousel avec son voisin de même nature.
  Future<void> move(String carouselId, {required bool up}) {
    return _db.transaction(() async {
      final Carousel? carousel = await _find(carouselId);
      if (carousel == null) return;
      final List<Carousel> same = [...await _ofKind(carousel.kind).get()];
      final int from = same.indexWhere((c) => c.id == carouselId);
      final int to = up ? from - 1 : from + 1;
      if (to < 0 || to >= same.length) return;
      same.insert(to, same.removeAt(from));
      for (int i = 0; i < same.length; i++) {
        await (_db.update(_db.carousels)..where((c) => c.id.equals(same[i].id)))
            .write(CarouselsCompanion(position: Value(i)));
      }
    });
  }

  /// Ajoute la playlist à la fin du carrousel.
  Future<void> add(String carouselId, String playlistId) {
    return _db.transaction(() async {
      final Carousel? carousel = await _find(carouselId);
      final Playlist? playlist =
          await (_db.select(_db.playlists)..where((p) => p.id.equals(playlistId))).getSingleOrNull();
      // Chaque nature chez elle : ailleurs, la ligne ne s'afficherait pas, et
      // ferait quitter « Mes playlists » à une playlist ordinaire.
      if (carousel == null ||
          playlist == null ||
          (playlist.artistKey != null) != (carousel.kind == CarouselKind.artists)) {
        return;
      }
      final List<String> shown = await _shownIds(carouselId);
      if (shown.contains(playlistId)) return;
      if (carousel.kind == CarouselKind.playlists && carouselId != kMyPlaylistsCarouselId) {
        // Affichée dans « Mes playlists » par défaut seulement (sans ligne) :
        // on l'y inscrit avant, sinon elle en disparaîtrait.
        final List<String> mine = await _shownIds(kMyPlaylistsCarouselId);
        if (mine.contains(playlistId)) await _writePositions(kMyPlaylistsCarouselId, mine);
      }
      await _writePositions(carouselId, [...shown, playlistId]);
    });
  }

  Future<void> remove(String carouselId, String playlistId) {
    return _db.transaction(() async {
      // Nulle part ailleurs : « Mes playlists » la reprendrait aussitôt, mais à
      // la fin. Elle garde donc sa place.
      if (carouselId == kMyPlaylistsCarouselId && !(await _idsElsewhere(carouselId).get()).contains(playlistId)) return;
      await (_db.delete(_db.carouselItems)
            ..where((i) => i.carouselId.equals(carouselId) & i.playlistId.equals(playlistId)))
          .go();
    });
  }

  /// Réordonne les playlists [orderedIds] entre elles, aux emplacements qu'elles
  /// occupent déjà (les autres ne bougent pas), et écrit toutes les positions
  /// 0..n-1.
  Future<void> reorder(String carouselId, List<String> orderedIds) {
    return _db.transaction(() async {
      final List<String> current = await _shownIds(carouselId);
      // L'écran peut ne donner qu'une partie des ids : ils échangent entre eux
      // les emplacements qu'ils occupent.
      final Set<String> moved = orderedIds.where(current.contains).toSet();
      final Iterator<String> next = moved.iterator;
      await _writePositions(carouselId, [
        for (final String id in current) moved.contains(id) ? (next..moveNext()).current : id,
      ]);
    });
  }

  SimpleSelectStatement<$CarouselsTable, Carousel> _ofKind(CarouselKind kind) => _db.select(_db.carousels)
    ..where((c) => c.kind.equalsValue(kind))
    ..orderBy([(c) => OrderingTerm.asc(c.position), (c) => OrderingTerm.asc(c.rowId)]);

  Future<Carousel?> _find(String carouselId) =>
      (_db.select(_db.carousels)..where((c) => c.id.equals(carouselId))).getSingleOrNull();

  Selectable<Playlist> _playlists(String carouselId) {
    if (carouselId == kMyPlaylistsCarouselId) return _myPlaylists();
    return _db.customSelect(
      'SELECT p.* FROM carousel_items i '
      'JOIN carousels c ON c.id = i.carousel_id '
      'JOIN playlists p ON p.id = i.playlist_id '
      "WHERE i.carousel_id = ?1 AND (p.artist_key IS NULL) = (c.kind = 'playlists') "
      'ORDER BY i.position',
      variables: [Variable.withString(carouselId)],
      readsFrom: {_db.playlists, _db.carousels, _db.carouselItems},
    ).map((row) => _db.playlists.map(row.data));
  }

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

  Selectable<String> _idsElsewhere(String carouselId) {
    return _db.customSelect(
      'SELECT i.playlist_id FROM carousel_items i JOIN carousels c ON c.id = i.carousel_id '
      'WHERE i.carousel_id <> ?1',
      variables: [Variable.withString(carouselId)],
      readsFrom: {_db.carousels, _db.carouselItems},
    ).map((row) => row.read<String>('playlist_id'));
  }

  Future<List<String>> _shownIds(String carouselId) async =>
      [for (final Playlist p in await _playlists(carouselId).get()) p.id];

  Future<void> _writePositions(String carouselId, List<String> ids) async {
    for (int i = 0; i < ids.length; i++) {
      await _db.into(_db.carouselItems).insertOnConflictUpdate(
            CarouselItemsCompanion.insert(carouselId: carouselId, playlistId: ids[i], position: i),
          );
    }
  }
}
