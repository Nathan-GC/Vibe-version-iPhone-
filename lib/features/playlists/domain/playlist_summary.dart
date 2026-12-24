import 'package:flutter/foundation.dart';

/// Ce qu'une carte ou une ligne montre d'une playlist (D51).
@immutable
class PlaylistSummary {
  const PlaylistSummary({this.visible = 0, this.missing = 0, this.covers = const []});

  /// Playlist sans aucun titre.
  static const PlaylistSummary empty = PlaylistSummary();

  /// Titres de la bibliothèque non masqués.
  final int visible;

  /// Titres attendus, pas encore dans la bibliothèque (grisés).
  final int missing;

  /// Pochettes locales de la mosaïque, 4 au plus, une par album.
  final List<String> covers;

  // Par valeur : une carte ne se redessine que si SON résumé change.
  @override
  bool operator ==(Object other) =>
      other is PlaylistSummary &&
      other.visible == visible &&
      other.missing == missing &&
      listEquals(other.covers, covers);

  @override
  int get hashCode => Object.hash(visible, missing, Object.hashAll(covers));

  @override
  String toString() => 'PlaylistSummary(visible: $visible, missing: $missing, covers: $covers)';
}
