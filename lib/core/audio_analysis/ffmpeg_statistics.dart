import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;

import '../diagnostics/error_journal.dart';

Future<void>? _statisticsDisabled;

/// Coupe, pour tout le processus (appels natifs uniques), ce que FFmpeg envoie
/// au thread Dart de l'UI : statistiques ET journaux. À appeler avant tout usage
/// de FFmpeg ou de FFprobe.
///
/// Statistiques : une par trame (~37 000 événements pour un titre de 6 min),
/// l'analyse des basses durait 52-110 s et l'animation tombait à ~7 images/s.
/// Journaux : ils bloquaient l'affichage 5 s pendant l'import de 58 titres.
/// L'app ne lit ni les unes ni les autres (les résultats passent par des
/// fichiers).
///
/// NE JAMAIS utiliser `FFmpegKitConfig.disableRedirection()` à la place : il
/// casserait `FFprobeKit.getMediaInformation` (metadata_extractor). Ne jamais
/// rappeler `enableRedirection()` non plus : cela réactiverait les statistiques.
///
/// Les erreurs sont avalées (plateforme sans plugin, tests) : l'analyse doit
/// continuer même si l'appel échoue.
Future<void> ensureFfmpegStatisticsDisabled() => _statisticsDisabled ??= _disable();

Future<void> _disable() async {
  for (final Future<void> Function() disable in [FFmpegKitConfig.disableStatistics, FFmpegKitConfig.disableLogs]) {
    try {
      await disable();
    } catch (error, stack) {
      // Simple optimisation : sans elle, l'analyse reste correcte, juste plus lente.
      // Plateforme sans FFmpeg (tests) : normal.
      if (error is! MissingPluginException) recordError('FFmpeg', error, stack);
    }
  }
}

/// Réinitialise la mémoïsation pour isoler les tests.
@visibleForTesting
void resetFfmpegStatisticsForTest() => _statisticsDisabled = null;
