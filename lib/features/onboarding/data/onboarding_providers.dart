import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/purge/local_notification_service.dart';
import '../../../core/purge/purge_providers.dart';
import '../../../core/shared/onboarding_storage.dart';
import '../../../core/shared/permission_retry.dart';
import '../../../core/storage/cover_art/remote_cover_auto_trigger.dart';
import '../../../core/storage/database/app_database.dart' show Track;
import '../../../core/storage/database/database_provider.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/storage/metadata_extractor/embedded_cover_backfill.dart';
import '../../../core/storage/scanner/full_device_scan_service.dart';
import '../../../core/system/focus_keep_screen_on.dart' show KeepScreenOnPlatform, keepScreenOnPlatformProvider;
import '../../library/data/library_enrichment_session.dart';
import '../../library/data/library_rescan_service.dart';

final Provider<FullDeviceScanService> fullDeviceScanServiceProvider = Provider<FullDeviceScanService>((ref) {
  return FullDeviceScanService();
});

final Provider<OnboardingStorage> onboardingStorageProvider = Provider<OnboardingStorage>((ref) {
  return OnboardingStorage();
});

/// Seules demandes d'autorisation système de l'app (étapes 2 et 3 de
/// l'onboarding), faites une fois, après l'acceptation des conditions — les
/// lancements suivants ne redemandent rien (voir app/app.dart).
class OnboardingPermissions {
  OnboardingPermissions(this._notifications);

  final LocalNotificationService _notifications;

  /// Étape 2 : autorisation des notifications, puis initialisation du service
  /// de notifications locales, qui câble [onTap] (rappel de nettoyage de la
  /// bibliothèque).
  ///
  /// iOS : demandée par l'initialisation elle-même (voir
  /// LocalNotificationService) — permission_handler n'y gère pas les
  /// notifications.
  Future<void> requestNotifications({required void Function() onTap}) async {
    if (AppPlatform.isIOS) return _notifications.initialize(onNotificationTap: onTap, requestIOSPermission: true);
    await requestPermissionWithRetry(Permission.notification);
    await _notifications.initialize(onNotificationTap: onTap);
  }

  /// Étape 3 : accès aux fichiers audio ; `true` si accordé. Android 12 et
  /// moins : READ_EXTERNAL_STORAGE, voir [requestAudioFilesAccess] —
  /// `Permission.audio` seul y était toujours refusé, et le scan du 1er
  /// lancement ne trouvait rien.
  ///
  /// iOS : aucune autorisation à demander — le scan porte sur le dossier
  /// Documents de l'app (voir DeviceRootResolver), toujours lisible par
  /// elle ; `Permission.audio` (READ_MEDIA_AUDIO) n'a pas d'équivalent iOS
  /// et y serait systématiquement refusée.
  Future<bool> requestAudio() async {
    if (AppPlatform.isIOS) return true;
    return requestAudioFilesAccess();
  }
}

final Provider<OnboardingPermissions> onboardingPermissionsProvider = Provider<OnboardingPermissions>((ref) {
  return OnboardingPermissions(ref.read(localNotificationServiceProvider));
});

/// État de l'écran d'onboarding (Étape 8) : indexation plein-appareil du
/// premier lancement, exposée pour la barre de progression.
class OnboardingScanState {
  const OnboardingScanState({
    this.phase = FullDeviceScanPhase.listingFiles,
    this.processed = 0,
    this.total = 0,
    this.skippedIncompleteDownloads = 0,
    this.unreadable = 0,
    this.readyCount = 0,
    this.failed = false,
  });

  final FullDeviceScanPhase phase;
  final int processed;
  final int total;
  final int skippedIncompleteDownloads;
  final int unreadable;

  /// Titres en bibliothèque à la fin, ceux d'un scan interrompu compris.
  final int readyCount;

  /// Le scan a échoué en entier : l'écran propose « Réessayer ».
  final bool failed;

  OnboardingScanState copyWith({int? readyCount, bool? failed}) {
    return OnboardingScanState(
      phase: phase,
      processed: processed,
      total: total,
      skippedIncompleteDownloads: skippedIncompleteDownloads,
      unreadable: unreadable,
      readyCount: readyCount ?? this.readyCount,
      failed: failed ?? this.failed,
    );
  }
}

class OnboardingScanController extends Notifier<OnboardingScanState> {
  @override
  OnboardingScanState build() => const OnboardingScanState();

  /// Lancé par OnboardingScreen seulement après l'accès audio accordé, l'import
  /// accepté et le choix d'enrichissement enregistré (étapes 3 à 5). Chaque
  /// titre est enregistré dès qu'il est lu : quitter l'app ne perd rien.
  /// L'accueil est terminé dès que tous le sont ; l'enrichissement continue
  /// ensuite en fond ([LibraryEnrichmentSession]), sans retenir l'écran.
  Future<void> start() async {
    final TrackRepository repository = TrackRepository(ref.read(appDatabaseProvider));
    final KeepScreenOnPlatform screen = ref.read(keepScreenOnPlatformProvider);
    void keepScreenOn(bool enabled) => unawaited(screen.setKeepScreenOn(enabled).catchError((Object _) {}));

    state = const OnboardingScanState();
    keepScreenOn(true);
    // Titres nommés d'après leur fichier, faute d'étiquettes : les seuls à
    // chercher en ligne. Ceux d'un scan interrompu se reconnaissent à l'album vide.
    final Set<String> renamed;
    try {
      renamed = {
        for (final Track track in await repository.fetchAllTracks())
          if (track.album.isEmpty) track.id,
      };
      await ref.read(fullDeviceScanServiceProvider).scan(
            trackRepository: repository,
            onTrack: (track) async {
              final String? id = await repository.upsertTrack(track);
              if (id != null && track.wasRenamedFromFilename) renamed.add(id);
            },
            onProgress: (progress) {
              state = OnboardingScanState(
                phase: progress.phase,
                processed: progress.processed,
                total: progress.total,
                skippedIncompleteDownloads: progress.skippedIncompleteDownloads,
                unreadable: progress.unreadable,
              );
            },
          );
      final int ready = (await repository.fetchAllTracks()).length;
      await ref.read(onboardingStorageProvider).markCompleted();
      // Installation neuve : ses titres viennent d'être lus par le pipeline
      // courant, ni nouveau scan ni rattrapage des pochettes à faire.
      await LibraryRescanService.markDone();
      await EmbeddedCoverBackfill.markDone();
      state = state.copyWith(readyCount: ready);
    } catch (error, stack) {
      recordError('Accueil', error, stack);
      state = state.copyWith(failed: true);
      return;
    } finally {
      keepScreenOn(false);
    }
    // Ni l'un ni l'autre n'est attendu, et chacun relit le réglage
    // « Enrichissement automatique » avant toute connexion.
    unawaited(ref.read(libraryEnrichmentSessionProvider.notifier).start(automatic: true, only: renamed));
    unawaited(ref.read(remoteCoverAutoTriggerProvider).runPass());
  }
}

final NotifierProvider<OnboardingScanController, OnboardingScanState> onboardingScanControllerProvider =
    NotifierProvider<OnboardingScanController, OnboardingScanState>(OnboardingScanController.new);
