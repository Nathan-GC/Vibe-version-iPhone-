extension AwakeTimeout<T> on Future<T> {
  /// Comme [timeout], mais supporte que l'app soit gelée en cours de route.
  ///
  /// Android fige une app laissée en arrière-plan. Au retour, un minuteur seul
  /// sonnerait aussitôt, avant que le travail ait pu reprendre : un fichier en
  /// cours d'import passait pour illisible. La seconde moitié lui laisse le temps
  /// de finir.
  Future<T> timeoutAwake(Duration limit) => timeout(limit ~/ 2, onTimeout: () => timeout(limit ~/ 2));
}
