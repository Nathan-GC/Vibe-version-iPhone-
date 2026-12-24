import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Réglage (`bool` ou `int`) gardé sur l'appareil. La valeur enregistrée n'arrive
/// qu'une frame plus tard : lire le provider avant d'en avoir besoin.
class StoredSetting<T extends Object> extends Notifier<T> {
  StoredSetting(this._key, this._defaultValue);

  final String _key;
  final T _defaultValue;

  // Un choix fait avant l'arrivée de la valeur enregistrée prime sur elle.
  bool _chosen = false;

  @override
  T build() {
    Future.microtask(() async {
      final Object? stored = (await SharedPreferences.getInstance()).get(_key);
      if (!_chosen && ref.mounted && stored is T) state = stored;
    });
    return _defaultValue;
  }

  Future<void> set(T value) async {
    _chosen = true;
    state = value;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await (value is bool ? prefs.setBool(_key, value) : prefs.setInt(_key, value as int));
  }
}
