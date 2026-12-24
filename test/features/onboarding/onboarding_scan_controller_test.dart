import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/storage/cover_art/remote_cover_auto_trigger.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_auto_enricher.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/metadata_extractor/embedded_cover_backfill.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/system/focus_keep_screen_on.dart';
import 'package:playlist_app/features/library/data/library_enrichment_session.dart';
import 'package:playlist_app/features/library/data/library_providers.dart' show trackAutoEnricherProvider;
import 'package:playlist_app/features/onboarding/data/onboarding_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeCoverTrigger implements RemoteCoverAutoTrigger {
  @override
  Future<int> runPass() async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeScreen implements KeepScreenOnPlatform {
  final List<bool> calls = [];

  @override
  Future<void> setKeepScreenOn(bool enabled) async => calls.add(enabled);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Enrichissement qui ne répond jamais tant que [gate] n'est pas ouvert.
class _FakeEnricher implements TrackAutoEnricher {
  final List<String> calls = [];
  final Completer<void> gate = Completer<void>();

  @override
  Future<bool> enrichTrack({
    required String trackId,
    required String title,
    required List<String> artists,
  }) async {
    calls.add(trackId);
    await gate.future;
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeScan implements FullDeviceScanService {
  _FakeScan(this.tracks, {this.error});

  final List<ScannedTrack> tracks;
  final Object? error;

  @override
  Future<List<ScannedTrack>> scan({
    required TrackRepository trackRepository,
    Future<void> Function(ScannedTrack track)? onTrack,
    void Function(FullDeviceScanProgress progress)? onProgress,
  }) async {
    if (error != null) throw error!;
    for (final ScannedTrack track in tracks) {
      await onTrack!(track);
    }
    return tracks;
  }
}

void main() {
  late AppDatabase db;
  late Directory dir;
  late _FakeScreen screen;
  late _FakeEnricher enricher;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dir = Directory.systemTemp.createTempSync('vibe_onboarding_variants');
    screen = _FakeScreen();
    enricher = _FakeEnricher();
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  ScannedTrack scanned(
    String fileName,
    int durationMs, {
    String id = 'nightcall__kavinsky',
    String album = '',
    bool renamed = true,
  }) {
    final File file = File(p.join(dir.path, fileName))..writeAsBytesSync([1, 2, 3]);
    return ScannedTrack(
      id: id,
      title: 'Nightcall',
      album: album,
      wasRenamedFromFilename: renamed,
      primaryArtist: 'Kavinsky',
      artists: const ['Kavinsky'],
      filePath: file.path,
      durationMs: durationMs,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    );
  }

  ProviderContainer containerWith(_FakeScan scan) {
    final ProviderContainer container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      fullDeviceScanServiceProvider.overrideWithValue(scan),
      remoteCoverAutoTriggerProvider.overrideWithValue(_FakeCoverTrigger()),
      keepScreenOnPlatformProvider.overrideWithValue(screen),
      trackAutoEnricherProvider.overrideWithValue(enricher),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  Future<SharedPreferences> prefs() => SharedPreferences.getInstance();
  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  test('two files with the same identity are both in the library after the first scan', () async {
    final ScannedTrack drive = scanned('Kavinsky - Nightcall (Drive OST).mp3', 257000);
    final ScannedTrack feat = scanned('Kavinsky, Angèle, Phoenix - Nightcall.mp3', 179000);
    final ProviderContainer container = containerWith(_FakeScan([drive, feat]));
    enricher.gate.complete();

    await container.read(onboardingScanControllerProvider.notifier).start();

    final List<Track> rows = await (db.select(db.tracks)..orderBy([(t) => OrderingTerm(expression: t.id)])).get();
    expect(rows.map((t) => (t.id, t.filePath)), [
      ('nightcall__kavinsky', drive.filePath),
      ('nightcall__kavinsky~2', feat.filePath),
    ]);
    expect(container.read(onboardingScanControllerProvider).readyCount, 2);
  });

  test('ends as soon as the titles are saved, the enrichment going on in the background', () async {
    // Deux titres d'un scan interrompu, déjà en base ; seul celui sans album n'a
    // pas d'étiquettes.
    await TrackRepository(db).upsertTrack(scanned('old.mp3', 180000, id: 'old__kavinsky'));
    await TrackRepository(db).upsertTrack(scanned('old2.mp3', 180000, id: 'old2__kavinsky', album: 'Drive'));
    final ProviderContainer container = containerWith(_FakeScan([
      scanned('new.mp3', 180000, id: 'new__kavinsky'),
      scanned('tagged.mp3', 180000, id: 'tagged__kavinsky', renamed: false),
    ]));

    await container.read(onboardingScanControllerProvider.notifier).start();
    await settle();

    expect((await prefs()).getBool('onboarding.full_scan_completed'), isTrue);
    expect((await prefs()).getBool(EmbeddedCoverBackfill.doneFlagKey), isTrue);
    expect(screen.calls, [true, false]);
    final LibraryEnrichmentState session = container.read(libraryEnrichmentSessionProvider);
    expect((session.running, session.total), (true, 2));
    expect(enricher.calls, hasLength(1));

    enricher.gate.complete();
    await settle();
    expect(enricher.calls, unorderedEquals(['old__kavinsky', 'new__kavinsky']));
  });

  test('sends no online request when automatic enrichment is off', () async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    final ProviderContainer container = containerWith(_FakeScan([scanned('a.mp3', 180000)]));

    await container.read(onboardingScanControllerProvider.notifier).start();
    await settle();

    expect(enricher.calls, isEmpty);
    expect(container.read(libraryEnrichmentSessionProvider).running, isFalse);
  });

  test('a scan failing as a whole leaves the onboarding open and releases the screen', () async {
    final ProviderContainer container =
        containerWith(_FakeScan(const [], error: const FileSystemException('illisible')));

    await container.read(onboardingScanControllerProvider.notifier).start();

    expect(container.read(onboardingScanControllerProvider).failed, isTrue);
    expect((await prefs()).getBool('onboarding.full_scan_completed'), isNull);
    expect((await prefs()).getBool(EmbeddedCoverBackfill.doneFlagKey), isNull);
    expect(screen.calls, [true, false]);
    expect(enricher.calls, isEmpty);
  });
}
