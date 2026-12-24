import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';
import 'package:playlist_app/core/storage/cover_art/remote_cover_auto_trigger.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/system/focus_keep_screen_on.dart';
import 'package:playlist_app/features/onboarding/data/onboarding_providers.dart';
import 'package:playlist_app/features/onboarding/presentation/onboarding_screen.dart';
import 'package:playlist_app/features/settings/data/auto_enrich_preference.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Journal partagé des demandes système et du scan, dans l'ordre d'appel.
final List<String> _log = [];

class _FakePermissions implements OnboardingPermissions {
  _FakePermissions({required this.audioGranted, this.failing = false});

  final bool audioGranted;
  final bool failing;

  @override
  Future<void> requestNotifications({required void Function() onTap}) async {
    _log.add('notifications');
    if (failing) throw StateError('demande impossible');
  }

  @override
  Future<bool> requestAudio() async {
    _log.add('audio');
    if (failing) throw StateError('demande impossible');
    return audioGranted;
  }
}

/// Déclencheur de rapatriement des pochettes factice : pas de flux Drift (qui
/// laisserait un timer en attente à la fermeture) ni de réseau ; journalise
/// seulement la passe lancée à la fin de l'onboarding.
class _FakeCoverTrigger implements RemoteCoverAutoTrigger {
  @override
  Future<int> runPass() async {
    _log.add('cover-pass');
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeScreen implements KeepScreenOnPlatform {
  @override
  Future<void> setKeepScreenOn(bool enabled) async => _log.add('screen ${enabled ? 'on' : 'off'}');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeScan implements FullDeviceScanService {
  /// Réglage d'enrichissement tel qu'enregistré au moment où le scan démarre.
  bool? enrichPreferenceAtScan;

  /// Si défini, le scan reste en cours d'indexation jusqu'à sa complétion.
  Completer<void>? hold;

  /// Nombre de scans qui échouent en entier avant de réussir.
  int failures = 0;

  /// Titres rendus, et fichiers illisibles annoncés.
  List<String> titles = const [];
  int unreadable = 0;

  @override
  Future<List<ScannedTrack>> scan({
    required TrackRepository trackRepository,
    Future<void> Function(ScannedTrack track)? onTrack,
    void Function(FullDeviceScanProgress progress)? onProgress,
  }) async {
    _log.add('scan');
    enrichPreferenceAtScan = await AutoEnrichPreference.isEnabled();
    if (failures > 0) {
      failures--;
      throw const FileSystemException('stockage illisible');
    }
    onProgress?.call(const FullDeviceScanProgress(phase: FullDeviceScanPhase.indexing, processed: 1, total: 2));
    await hold?.future;
    for (final String title in titles) {
      await onTrack!(ScannedTrack(
        id: title,
        title: title,
        album: '',
        primaryArtist: 'Artist',
        artists: const ['Artist'],
        filePath: '/music/$title.mp3',
        durationMs: 180000,
        requiresUserReview: true,
        trimStartMs: 0,
        trimEndMs: 0,
      ));
    }
    onProgress?.call(FullDeviceScanProgress(
      phase: FullDeviceScanPhase.done,
      processed: 2,
      total: 2,
      unreadable: unreadable,
    ));
    return const [];
  }
}

void main() {
  late AppDatabase db;
  late _FakeScan scan;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _log.clear();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    scan = _FakeScan();
  });
  tearDown(() => db.close());

  /// Onboarding tel qu'ouvert après l'écran de consentement (voir
  /// runLegalConsentGate, testé à part) : il démarre seul à l'étape 2.
  Future<void> open(
    WidgetTester tester, {
    bool audioGranted = true,
    bool failing = false,
    Future<bool> Function()? openSettings,
  }) async {
    final GoRouter router = GoRouter(
      initialLocation: '/onboarding',
      routes: [
        GoRoute(path: '/onboarding', builder: (context, state) => const OnboardingScreen()),
        GoRoute(path: '/player', builder: (context, state) => const Scaffold(body: Text('PLAYER'))),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        remoteCoverAutoTriggerProvider.overrideWithValue(_FakeCoverTrigger()),
        fullDeviceScanServiceProvider.overrideWithValue(scan),
        onboardingPermissionsProvider.overrideWithValue(
          _FakePermissions(audioGranted: audioGranted, failing: failing),
        ),
        keepScreenOnPlatformProvider.overrideWithValue(_FakeScreen()),
        if (openSettings != null) openAppSettingsProvider.overrideWithValue(openSettings),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
  }

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

  Future<void> answer(WidgetTester tester, String button) async {
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
  }

  testWidgets('steps 2 then 3 are requested on opening, then the import question, nothing scanned yet', (
    tester,
  ) async {
    await open(tester);

    expect(_log, ['notifications', 'audio']);
    expect(find.textContaining('importer automatiquement tous les titres audio'), findsOneWidget);
    // Rien d'autre à l'écran sous la modale (ancien « B » parasite, début de
    // « Bienvenue » décalé à gauche).
    expect(find.textContaining('Bienvenue'), findsNothing);
  });

  testWidgets('step 4 "Refuser": no scan, onboarding done, later manual imports stay offline', (tester) async {
    await open(tester);

    await answer(tester, 'Refuser');

    expect(find.textContaining('renommer et enrichir'), findsNothing);
    expect(_log, isNot(contains('scan')));
    expect(find.text('PLAYER'), findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
    // Installation neuve : le nouveau scan post-mise-à-jour est marqué fait (rien à rescanner).
    expect((await prefs()).getInt('library.rescan_done_version'), 1);
    // Interrupteur Paramètres > Confidentialité basculé sur OFF.
    expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isFalse);
    // Android : aucune synchronisation de dossier à désactiver.
    expect((await prefs()).getBool('library.documents_auto_sync'), isNull);
  });

  testWidgets('steps 4 "Importer" + 5 "Non merci": choice saved before the scan, which then runs offline', (
    tester,
  ) async {
    await open(tester);

    await answer(tester, 'Importer');
    expect(_log, isNot(contains('scan')), reason: 'no scan before step 5 is answered');
    expect(find.textContaining('renommer et enrichir automatiquement'), findsOneWidget);

    await answer(tester, 'Non merci');

    // Fin de l'onboarding : une passe de rapatriement des pochettes est lancée
    // (le localiseur ne fera rien interrupteur OFF, voir son propre test).
    expect(_log, ['notifications', 'audio', 'screen on', 'scan', 'screen off', 'cover-pass']);
    expect(scan.enrichPreferenceAtScan, isFalse);
    expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isFalse);
    expect(find.text('PLAYER'), findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
    // Installation neuve : le nouveau scan post-mise-à-jour est marqué fait (rien à rescanner).
    expect((await prefs()).getInt('library.rescan_done_version'), 1);
  });

  testWidgets('step 5 "Activer" turns the Privacy switch on before the scan', (tester) async {
    await open(tester);

    await answer(tester, 'Importer');
    await answer(tester, 'Activer');

    expect(scan.enrichPreferenceAtScan, isTrue);
    expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isTrue);
  });

  testWidgets('audio denied at step 3: no question, no scan, auto-enrichment OFF, import place named', (
    tester,
  ) async {
    await open(tester, audioGranted: false);

    expect(find.textContaining('importer automatiquement'), findsNothing);
    expect(_log, ['notifications', 'audio']);
    expect(find.text('PLAYER'), findsOneWidget);
    expect(find.textContaining('vous pourrez importer vos morceaux manuellement depuis Espace → Bibliothèque'),
        findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
    // Installation neuve : le nouveau scan post-mise-à-jour est marqué fait (rien à rescanner).
    expect((await prefs()).getInt('library.rescan_done_version'), 1);
    expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isFalse);
  });

  testWidgets('audio denied: « Réglages » opens the phone settings, and the message leaves by itself', (tester) async {
    int opened = 0;
    await open(tester, audioGranted: false, openSettings: () async {
      opened++;
      return true;
    });

    await tester.tap(find.text('Réglages'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('audio denied: the message stays 8 seconds then closes', (tester) async {
    await open(tester, audioGranted: false);
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Réglages'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Réglages'), findsNothing);
  });

  testWidgets('audio denied, text x2 on 360 x 640: no overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, audioGranted: false);
    expect(find.text('Réglages'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('requests that fail count as refused instead of leaving an empty page', (tester) async {
    await open(tester, failing: true);

    expect(_log, ['notifications', 'audio']);
    expect(find.text('PLAYER'), findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
  });

  testWidgets('scan progress addresses the user formally (vouvoiement)', (tester) async {
    scan.hold = Completer<void>();
    await open(tester);
    await answer(tester, 'Importer');
    await answer(tester, 'Non merci');

    expect(find.text('Indexation de votre bibliothèque...'), findsOneWidget);
    expect(find.textContaining(RegExp(r'\b(tu|ta|ton|tes)\b', caseSensitive: false)), findsNothing);

    scan.hold!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a failed scan offers "Réessayer", which finishes the onboarding', (tester) async {
    scan.failures = 1;
    await open(tester);
    await answer(tester, 'Importer');
    await answer(tester, 'Non merci');

    expect(find.text('Impossible de lire les fichiers de l\'appareil.'), findsOneWidget);
    expect(find.text('PLAYER'), findsNothing);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isNull);
    expect(_log.last, 'screen off');

    await answer(tester, 'Réessayer');

    expect(find.text('PLAYER'), findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
  });

  testWidgets('a storage that stays unreadable does not lock the app', (tester) async {
    scan.failures = 2;
    await open(tester);
    await answer(tester, 'Importer');
    await answer(tester, 'Activer');
    await answer(tester, 'Réessayer');
    expect(find.text('PLAYER'), findsNothing);

    await answer(tester, 'Continuer sans importer');

    expect(find.text('PLAYER'), findsOneWidget);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
    expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isFalse);
  });

  for (final (int unreadable, List<String> titles, String message) in [
    (0, ['a', 'b'], '2 titres prêts'),
    (1, ['a'], '1 titre prêt · 1 fichier illisible ignoré'),
    (3, <String>[], 'Aucun titre trouvé · 3 fichiers illisibles ignorés'),
  ]) {
    testWidgets('the end of the scan says "$message"', (tester) async {
      scan
        ..titles = titles
        ..unreadable = unreadable;
      await open(tester);
      await answer(tester, 'Importer');
      await answer(tester, 'Non merci');

      expect(find.text('PLAYER'), findsOneWidget);
      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('no overflow on a narrow screen with text at 200 %', (tester) async {
    tester.view.physicalSize = const Size(360, 560);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    scan.failures = 1;

    await open(tester);
    await answer(tester, 'Importer');
    await answer(tester, 'Non merci');
    expect(tester.takeException(), isNull);

    scan.hold = Completer<void>();
    await tester.ensureVisible(find.text('Réessayer'));
    await answer(tester, 'Réessayer');
    expect(tester.takeException(), isNull);

    scan.hold!.complete();
    await tester.pumpAndSettle();
  });

  group('iOS', () {
    testWidgets('step 4 "Refuser" also stops the automatic Files folder sync', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await open(tester);

      await answer(tester, 'Refuser');

      expect(_log, isNot(contains('scan')));
      expect((await prefs()).getBool('privacy.auto_enrich_on_import'), isFalse);
      expect((await prefs()).getBool('library.documents_auto_sync'), isFalse);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the import question names the only folder iOS lets Vibe read', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await open(tester);

      expect(find.textContaining('Fichiers › Sur mon iPhone › Vibe ?'), findsOneWidget);
      expect(find.textContaining('sur votre appareil'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    test('step 3 grants access without any system prompt (no READ_MEDIA_AUDIO on iOS)', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      // Sur iOS, permission_handler n'est jamais appelé : aucun canal de
      // plateforme n'existe en test, un appel lèverait MissingPluginException.
      expect(await OnboardingPermissions(LocalNotificationService()).requestAudio(), isTrue);
    });

    test('step 2 asks iOS through the notifications plugin itself, not permission_handler', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final _RecordingNotifications notifications = _RecordingNotifications();

      await OnboardingPermissions(notifications).requestNotifications(onTap: () {});

      expect(notifications.requestedIOSPermission, [true]);
    });
  });
}

class _RecordingNotifications implements LocalNotificationService {
  final List<bool> requestedIOSPermission = [];

  @override
  Future<void> initialize({void Function()? onNotificationTap, bool requestIOSPermission = false}) async =>
      requestedIOSPermission.add(requestIOSPermission);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
