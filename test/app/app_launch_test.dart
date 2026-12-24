import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/app.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';
import 'package:playlist_app/core/purge/purge_providers.dart';
import 'package:playlist_app/core/storage/cover_art/remote_cover_auto_trigger.dart';
import 'package:playlist_app/core/storage/metadata_extractor/embedded_cover_backfill.dart';
import 'package:playlist_app/core/storage/scanner/documents_library_sync.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/features/library/data/documents_sync_controller.dart';
import 'package:playlist_app/features/library/data/library_rescan_providers.dart';
import 'package:playlist_app/features/library/data/library_rescan_service.dart';
import 'package:playlist_app/features/settings/presentation/legal_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_fonts.dart';

class _FakeNotifications implements LocalNotificationService {
  _FakeNotifications({this.fails = false});

  final bool fails;
  final List<bool> requestedIOSPermission = [];
  int initializations = 0;

  @override
  Future<void> initialize({void Function()? onNotificationTap, bool requestIOSPermission = false}) async {
    initializations++;
    requestedIOSPermission.add(requestIOSPermission);
    if (fails) throw StateError('notifications indisponibles');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopSync implements DocumentsLibrarySync {
  @override
  Future<DocumentsSyncResult> run({void Function(FullDeviceScanProgress progress)? onProgress}) async =>
      const DocumentsSyncResult(added: 0);
}

class _FakeCoverTrigger implements RemoteCoverAutoTrigger {
  int passes = 0;

  @override
  Future<int> runPass() async => ++passes;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCoverBackfill implements EmbeddedCoverBackfill {
  int runs = 0;

  @override
  Future<void> runOnce() async => runs++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRescan implements LibraryRescanService {
  int runs = 0;

  @override
  Future<void> runIfPending() async => runs++;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(loadAppFonts);

  late List<String> permissionCalls;
  late _FakeNotifications notifications;
  late _FakeCoverTrigger coverTrigger;
  late _FakeCoverBackfill coverBackfill;
  late _FakeRescan rescan;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
    });
    permissionCalls = [];
    notifications = _FakeNotifications();
    coverTrigger = _FakeCoverTrigger();
    coverBackfill = _FakeCoverBackfill();
    rescan = _FakeRescan();
  });

  Future<void> launch(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (call) async {
        permissionCalls.add(call.method);
        return call.method == 'requestPermissions' ? <int, int>{} : 0;
      },
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        localNotificationServiceProvider.overrideWithValue(notifications),
        purgeCheckOnLaunchProvider.overrideWith((ref) async {}),
        documentsLibrarySyncProvider.overrideWithValue(_NoopSync()),
        remoteCoverAutoTriggerProvider.overrideWithValue(coverTrigger),
        embeddedCoverBackfillProvider.overrideWithValue(coverBackfill),
        libraryRescanServiceProvider.overrideWithValue(rescan),
      ],
      child: const PlaylistApp(),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('later launches never ask again for system permissions (a refusal at onboarding stands)', (
    tester,
  ) async {
    await launch(tester);

    // Tap sur la notification de nettoyage toujours câblé, sans demande.
    expect(notifications.requestedIOSPermission, [false]);
    // Rapatriement des pochettes en ligne : une passe au démarrage (le localiseur
    // relit lui-même onboarding terminé + interrupteur, voir son test).
    expect(coverTrigger.passes, 1);
    expect(coverBackfill.runs, 1);
    // Nouveau scan des métadonnées (la garde RGPD et le drapeau sont dans le service, testés à part).
    expect(rescan.runs, 1);
    expect(permissionCalls, isNot(contains('requestPermissions')));
  });

  testWidgets('iOS: later launches do not ask the notifications plugin for permission either', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    await launch(tester);

    expect(notifications.requestedIOSPermission, [false]);
    expect(permissionCalls, isNot(contains('requestPermissions')));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('notifications that fail do not stop the other launch tasks', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
    });
    final _FakeNotifications notifications = _FakeNotifications(fails: true);
    final _FakeCoverTrigger coverTrigger = _FakeCoverTrigger();
    final _FakeCoverBackfill coverBackfill = _FakeCoverBackfill();
    final _FakeRescan rescan = _FakeRescan();
    int purgeChecks = 0;

    await tester.pumpWidget(ProviderScope(
      overrides: [
        localNotificationServiceProvider.overrideWithValue(notifications),
        purgeCheckOnLaunchProvider.overrideWith((ref) async => purgeChecks++),
        remoteCoverAutoTriggerProvider.overrideWithValue(coverTrigger),
        embeddedCoverBackfillProvider.overrideWithValue(coverBackfill),
        libraryRescanServiceProvider.overrideWithValue(rescan),
      ],
      child: const PlaylistApp(),
    ));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    expect(notifications.initializations, 1);
    expect(coverTrigger.passes, 1);
    expect(coverBackfill.runs, 1);
    expect(rescan.runs, 1);
    expect(purgeChecks, 1);
  });
}
