import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_enricher.dart';
import 'package:playlist_app/core/storage/scanner/documents_library_sync.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/library_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/library/data/documents_sync_controller.dart';
import 'package:playlist_app/features/library/data/library_enrichment_runner.dart';
import 'package:playlist_app/features/library/data/library_enrichment_session.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Synchronisation pilotée par le test : chaque `run` attend [release].
class _ControlledSync implements DocumentsLibrarySync {
  int runs = 0;
  Completer<void> release = Completer<void>();

  @override
  Future<DocumentsSyncResult> run({void Function(FullDeviceScanProgress progress)? onProgress}) async {
    runs++;
    onProgress?.call(const FullDeviceScanProgress(phase: FullDeviceScanPhase.indexing, processed: 1, total: 4));
    await release.future;
    return const DocumentsSyncResult(added: 4);
  }
}

/// Un titre sans étiquettes par fichier : ffprobe et ffmpeg n'existent pas ici.
class _UntaggedReader implements LibraryScanService {
  @override
  Future<ScannedTrack?> processSingleFile(File file, {Future<bool> Function(String trackKey)? skipKey}) async =>
      ScannedTrack(
        id: 'renamed',
        title: 'Title',
        album: '',
        primaryArtist: 'Artist',
        artists: const ['Artist'],
        filePath: file.path,
        durationMs: 180000,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
        wasRenamedFromFilename: true,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingSession extends LibraryEnrichmentSession {
  final List<({bool automatic, Set<String>? only, bool queue})> started = [];

  @override
  Future<LibraryEnrichmentResult?> start({
    TrackEnricher? enricher,
    bool automatic = false,
    Set<String>? only,
    bool queue = false,
  }) async {
    started.add((automatic: automatic, only: only, queue: queue));
    return null;
  }
}

void main() {
  // Passe « automatique » : c'est elle qui relit le réglage « Enrichissement
  // automatique » avant chaque titre (voir library_enrichment_session_test).
  testWidgets('tracks renamed from their file name are enriched as an automatic pass', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    final Directory documents = Directory.systemTemp.createTempSync('vibe_documents');
    addTearDown(() => documents.deleteSync(recursive: true));
    File('${documents.path}/Artist - Title.mp3').writeAsBytesSync([1, 2, 3]);
    const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => documents.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
    final _RecordingSession session = _RecordingSession();
    final ProviderContainer container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      libraryScanServiceProvider.overrideWithValue(_UntaggedReader()),
      libraryEnrichmentSessionProvider.overrideWith(() => session),
    ]);

    await tester.runAsync(() async {
      final DocumentsSyncResult? result = await container.read(documentsSyncControllerProvider.notifier).sync();

      expect(result?.added, 1);
      expect(session.started, hasLength(1));
      expect(session.started.single.automatic, isTrue);
      expect(session.started.single.only, {'renamed'});
      expect(session.started.single.queue, isTrue, reason: 'une passe déjà en cours ne la fait pas perdre');
      container.dispose();
      await db.close();
    });
    debugDefaultTargetPlatformOverride = null;
  });

  late _ControlledSync fake;
  late ProviderContainer container;

  setUp(() {
    fake = _ControlledSync();
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer(overrides: [documentsLibrarySyncProvider.overrideWithValue(fake)]);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    container.dispose();
  });

  DocumentsSyncController controller() => container.read(documentsSyncControllerProvider.notifier);

  test('Android: never runs (the Documents sync is an iOS-only channel)', () async {
    fake.release.complete();

    expect(await controller().sync(), isNull);
    expect(fake.runs, 0);
  });

  test('iOS: exposes progress while running, then the result', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    final Future<DocumentsSyncResult?> pending = controller().sync();
    await pumpEventQueue();
    final DocumentsSyncState running = container.read(documentsSyncControllerProvider);
    expect(running.isRunning, isTrue);
    expect(running.processed, 1);
    expect(running.total, 4);

    fake.release.complete();
    final DocumentsSyncResult? result = await pending;

    expect(result?.added, 4);
    final DocumentsSyncState done = container.read(documentsSyncControllerProvider);
    expect(done.isRunning, isFalse);
    expect(done.lastResult?.added, 4);
  });

  test('iOS: a second trigger while a sync is running is ignored', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    final Future<DocumentsSyncResult?> first = controller().sync();
    await pumpEventQueue();
    expect(await controller().sync(), isNull);

    fake.release.complete();
    await first;
    expect(fake.runs, 1);
  });

  test('iOS: automatic triggers are spaced out, manual ones always run', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    fake.release.complete();

    expect(await controller().sync(automatic: true), isNotNull);
    expect(await controller().sync(automatic: true), isNull);
    expect(await controller().sync(), isNotNull);
    expect(fake.runs, 2);
  });

  test('iOS: once import was refused at onboarding, only the Library button syncs', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    fake.release.complete();

    await DocumentsSyncController.disableAutomaticSync();

    expect(await controller().sync(automatic: true), isNull, reason: 'ni au lancement ni au retour au premier plan');
    expect(fake.runs, 0);
    expect(await controller().sync(), isNotNull);
    expect(fake.runs, 1);
  });
}
