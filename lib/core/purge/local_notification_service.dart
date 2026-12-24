import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Notification locale « Nettoyage » (Étape 7.2). Le callback de tap
/// n'est câblé que côté app au premier plan (un isolate d'arrière-plan n'a
/// pas de UI vers laquelle naviguer) — voir app/app.dart.
class LocalNotificationService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();

  /// Ne demande aucune autorisation : seul l'onboarding le fait, une fois
  /// (voir OnboardingPermissions.requestNotifications).
  ///
  /// iOS : l'autorisation (alerte, badge, son) est demandée par
  /// flutter_local_notifications lui-même à l'initialisation, uniquement avec
  /// [requestIOSPermission] — permission_handler n'y est pas utilisé (son
  /// groupe "notification" n'est pas compilé côté iOS).
  Future<void> initialize({void Function()? onNotificationTap, bool requestIOSPermission = false}) async {
    const AndroidInitializationSettings androidSettings = AndroidInitializationSettings('ic_stat_vibe');
    final DarwinInitializationSettings iosSettings = DarwinInitializationSettings(
      requestAlertPermission: requestIOSPermission,
      requestBadgePermission: requestIOSPermission,
      requestSoundPermission: requestIOSPermission,
    );

    await _plugin.initialize(
      settings: InitializationSettings(android: androidSettings, iOS: iosSettings),
      onDidReceiveNotificationResponse: (response) => onNotificationTap?.call(),
    );
  }

  Future<void> showOrphanCleanupNotification(int orphanCount) async {
    const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      'storage_cleanup',
      'Nettoyage',
      channelDescription: 'Titres qui ne sont dans aucune de tes playlists',
      importance: Importance.defaultImportance,
    );
    const NotificationDetails details = NotificationDetails(android: androidDetails, iOS: DarwinNotificationDetails());

    await _plugin.show(
      id: 0,
      title: 'Nettoyage',
      body: orphanCleanupText(orphanCount),
      notificationDetails: details,
    );
  }
}

String orphanCleanupText(int count) => count == 1
    ? '1 titre n\'est dans aucune de tes playlists. Touche pour le voir.'
    : '$count titres ne sont dans aucune de tes playlists. Touche pour les voir.';
