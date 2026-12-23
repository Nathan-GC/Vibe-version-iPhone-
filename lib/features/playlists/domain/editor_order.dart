/// Applique [reorder] aux seuls éléments visibles. Chaque masqué reste juste
/// derrière le même voisin visible (en tête s'il n'en avait pas) : on ne le voit
/// pas bouger, il revient donc là où on l'attend quand on le réaffiche.
List<T> reorderVisible<T>(List<T> items, bool Function(T) isHidden, List<T> Function(List<T> visible) reorder) {
  final List<T> head = [];
  final List<T> visible = [];
  final Map<T, List<T>> followers = {};
  for (final T item in items) {
    if (!isHidden(item)) {
      visible.add(item);
    } else if (visible.isEmpty) {
      head.add(item);
    } else {
      (followers[visible.last] ??= []).add(item);
    }
  }
  return [
    ...head,
    for (final T item in reorder(visible)) ...[item, ...?followers[item]],
  ];
}

/// La playlist a changé alors que l'ordre [local] n'est pas enregistré : il est
/// conservé, avec le contenu de [fresh]. Les retirés partent ; un nouveau va à
/// la fin, ou derrière son prédécesseur s'il a été inséré au milieu (playlist
/// d'artiste).
List<T> mergeKeepingOrder<T, K>(List<T> local, List<T> fresh, K Function(T) keyOf) {
  final Map<K, T> byKey = {for (final T item in fresh) keyOf(item): item};
  final List<T> merged = [
    for (final T item in local)
      if (byKey[keyOf(item)] case final T updated) updated,
  ];
  final Set<K> kept = {for (final T item in merged) keyOf(item)};
  // Dernier élément déjà connu : au-delà, ce sont des ajouts en fin de liste.
  final int lastKnown = fresh.lastIndexWhere((item) => kept.contains(keyOf(item)));
  for (int i = 0; i < fresh.length; i++) {
    final K key = keyOf(fresh[i]);
    if (kept.contains(key)) continue;
    final int at = i > lastKnown
        ? merged.length
        : (i == 0 ? 0 : merged.indexWhere((item) => keyOf(item) == keyOf(fresh[i - 1])) + 1);
    merged.insert(at, fresh[i]);
    kept.add(key);
  }
  return merged;
}
