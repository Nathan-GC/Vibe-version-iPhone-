import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/shared/stored_setting.dart';

/// Droit d'opposition (RGPD, art. 21) à l'enrichissement en ligne
/// automatique après un import ou l'analyse initiale — activé par défaut.
/// Désactivé, l'import reste entièrement hors-ligne ; l'enrichissement
/// manuel (bouton ✨, "Enrichir tout", éditeur) reste disponible à la demande.
class AutoEnrichPreference extends StoredSetting<bool> {
  AutoEnrichPreference() : super(_key, true);

  static const String _key = 'privacy.auto_enrich_on_import';

  /// Lecture directe du réglage enregistré, à utiliser aux points de
  /// décision plutôt que [state] (restauré en différé, comme les autres
  /// préférences) : un import lancé juste après le démarrage ne doit jamais
  /// contourner un refus.
  static Future<bool> isEnabled() async => (await SharedPreferences.getInstance()).getBool(_key) ?? true;
}

final NotifierProvider<AutoEnrichPreference, bool> autoEnrichOnImportProvider =
    NotifierProvider<AutoEnrichPreference, bool>(AutoEnrichPreference.new);
