import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/diagnostics/error_journal.dart';
import '../core/purge/purge_background_scheduler.dart';
import '../core/storage/storage_manager/storage_manager_service.dart';

/// Une étape du démarrage qui échoue est notée, sans arrêter les autres.
Future<void> runStartupStep(String name, Future<void> Function() step) async {
  try {
    await step();
  } catch (error, stack) {
    debugPrint('Démarrage, $name : $error');
    recordError('Démarrage ($name)', error, stack);
  }
}

/// Les erreurs que personne n'attrape vont au journal (D59), sans rien changer à
/// leur sort : affichage par défaut gardé, et `false` pour la plateforme.
void installErrorHooks() {
  final FlutterExceptionHandler? show = FlutterError.onError;
  FlutterError.onError = (details) {
    show?.call(details);
    recordError('Affichage', details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    recordError('Application', error, stack);
    return false;
  };
}

/// Des données qui ne se chargent pas (base, catalogue en ligne) n'atteignent
/// aucun `catch` : l'écran affiche un message, le journal en garde la cause.
final class ErrorJournalObserver extends ProviderObserver {
  const ErrorJournalObserver();

  @override
  void providerDidFail(ProviderObserverContext context, Object error, StackTrace stackTrace) {
    // Échec d'un autre provider, dont celui-ci dépend : déjà noté.
    if (error is! ProviderException) recordError('Données', error, stackTrace);
  }
}

/// À appeler après `runApp` : le service audio tout de suite, les tâches de fond
/// après la première image. Aucun n'attend l'autre ni ne retient l'écran.
void startServices({required Future<void> Function() audioService, required Future<void> Function() backgroundTasks}) {
  unawaited(runStartupStep('service audio', audioService));
  WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(runStartupStep('tâches de fond', backgroundTasks)));
}

/// La tâche d'arrière-plan de purge mensuelle des orphelins (Étape 7). Les
/// demandes de permission (audio, notifications) attendent que l'Activity
/// Android soit attachée — voir PlaylistApp.initState — sans quoi
/// permission_handler lève
/// `PlatformException(... Unable to detect current Android Activity ...)`.
Future<void> bootstrap() async {
  await PurgeBackgroundScheduler().initialize();
  if (Platform.isAndroid) await runStartupStep('anciens identifiants', forgetSpotifyCredentials);
  await runStartupStep('fichiers temporaires', StorageManagerService.deleteAbandonedFiles);
}

/// L'import par lien Spotify n'existe plus : les identifiants développeur saisis
/// dans une version précédente ne doivent pas rester sur le téléphone, où plus
/// aucun écran ne permet de les effacer.
@visibleForTesting
Future<void> forgetSpotifyCredentials() async {
  // En clair jusqu'à la 1.2.
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  for (final String key in const ['spotify.client_id', 'spotify.client_secret']) {
    if (prefs.containsKey(key)) await prefs.remove(key);
  }
  // Puis chiffrés par `flutter_secure_storage`, retiré avec eux : il ne servait
  // à rien d'autre. Ses fichiers sont à côté de ceux des préférences.
  final Directory data = (await getApplicationSupportDirectory()).parent;
  for (final String name in const ['FlutterSecureStorage', 'FlutterSecureKeyStorage']) {
    final File file = File('${data.path}/shared_prefs/$name.xml');
    if (await file.exists()) await file.delete();
  }
}
