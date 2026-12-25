import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_enricher.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/library/data/library_enrichment_runner.dart';
import 'package:playlist_app/features/library/data/library_enrichment_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Par défaut : réseau coupé, rien n'est consigné. [answers] : la recherche
/// aboutit (échec consigné) pour ces ids.
class _Enricher implements TrackEnricher {
  _Enricher(this.repository, {this.answers = const {}, this.onEnrich});

  final TrackRepository repository;
  Set<String> answers;
  Future<void> Function(String trackId)? onEnrich;
  final List<String> calls = [];

  @override
  Future<bool?> enrichTrack({required String trackId, required String title, required List<String> artists}) async {
    calls.add(trackId);
    await onEnrich?.call(trackId);
    if (!answers.contains(trackId)) return null;
    await repository.recordEnrichmentOutcome(trackId, success: false, source: EnrichmentSource.itunes);
    return false;
  }
}

void main() {
  late AppDatabase db;
  late TrackRepository repository;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
    container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
  });
  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> insert(int count) async {
    for (int i = 1; i <= count; i++) {
      await repository.upsertTrack(ScannedTrack(
        id: 't$i',
        title: 'Title $i',
        album: '',
        primaryArtist: 'Artist',
        artists: const ['Artist'],
        filePath: '/music/t$i.mp3',
        durationMs: 180000,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
      ));
    }
  }

  LibraryEnrichmentSession session() => container.read(libraryEnrichmentSessionProvider.notifier);
  LibraryEnrichmentState state() => container.read(libraryEnrichmentSessionProvider);

  test('stops after three network failures in a row', () async {
    await insert(5);
    final _Enricher enricher = _Enricher(repository);

    final LibraryEnrichmentResult? result = await session().start(enricher: enricher);

    expect(enricher.calls, hasLength(3));
    expect(result!.stoppedForNetwork, isTrue);
    expect(state().stoppedForNetwork, isTrue);
    expect(state().running, isFalse);
    expect((state().done, state().total), (3, 5));
  });

  test('a title not found is not a network failure', () async {
    await insert(5);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2', 't3', 't4', 't5'});

    final LibraryEnrichmentResult? result = await session().start(enricher: enricher);

    expect(result!.stoppedForNetwork, isFalse);
    expect((state().done, state().total), (5, 5));
  });

  test('runs one pass at a time', () async {
    await insert(1);
    final Completer<void> gate = Completer<void>();
    final _Enricher enricher = _Enricher(repository, answers: {'t1'}, onEnrich: (_) => gate.future);

    final Future<LibraryEnrichmentResult?> first = session().start(enricher: enricher);
    expect(state().running, isTrue);
    expect(await session().start(enricher: enricher), isNull);
    gate.complete();
    await first;

    expect(state().running, isFalse);
  });

  test('a queued pass runs right after the current one', () async {
    await insert(2);
    final Completer<void> gate = Completer<void>();
    final _Enricher first = _Enricher(repository, answers: {'t1', 't2'}, onEnrich: (_) => gate.future);
    final _Enricher next = _Enricher(repository, answers: {'t1', 't2'});

    final Future<LibraryEnrichmentResult?> running = session().start(enricher: first, only: {'t1'});
    final Future<LibraryEnrichmentResult?> queued = session().start(enricher: next, only: {'t2'}, queue: true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(next.calls, isEmpty);
    gate.complete();

    await running;
    expect((await queued)!.targets, 1);
    expect(next.calls, ['t2']);
    expect(state().running, isFalse);
  });

  test('« Arrêter » also drops the queued passes', () async {
    await insert(2);
    final _Enricher first = _Enricher(repository, answers: {'t1', 't2'});
    first.onEnrich = (_) async => session().stop();
    final _Enricher next = _Enricher(repository, answers: {'t1', 't2'});

    final Future<LibraryEnrichmentResult?> running = session().start(enricher: first);
    final Future<LibraryEnrichmentResult?> queued = session().start(enricher: next, queue: true);
    await running;

    expect(await queued, isNull);
    expect(next.calls, isEmpty);
    expect(state().running, isFalse);
  });

  test('stop ends the pass after the current title', () async {
    await insert(4);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2', 't3', 't4'});
    enricher.onEnrich = (_) async => session().stop();

    await session().start(enricher: enricher);

    expect(enricher.calls, hasLength(1));
    expect((state().running, state().done, state().stoppedForNetwork), (false, 1, false));

    // La passe suivante repart normalement.
    enricher.onEnrich = null;
    await session().start(enricher: enricher);
    expect(enricher.calls.length, greaterThan(1));
  });

  test('an automatic pass rereads the privacy switch before every title', () async {
    await insert(4);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2', 't3', 't4'});
    enricher.onEnrich =
        (_) async => (await SharedPreferences.getInstance()).setBool('privacy.auto_enrich_on_import', false);

    await session().start(enricher: enricher, automatic: true);

    expect(enricher.calls, hasLength(1));
  });

  test('an automatic pass does nothing with the switch off, a manual one still runs', () async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await insert(1);
    final _Enricher enricher = _Enricher(repository, answers: {'t1'});

    expect(await session().start(enricher: enricher, automatic: true), isNull);
    expect(enricher.calls, isEmpty);
    expect(state().running, isFalse);

    await session().start(enricher: enricher);
    expect(enricher.calls, isNotEmpty);
  });

  test('an automatic pass tries each title once', () async {
    await insert(2);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2'});

    await session().start(enricher: enricher, automatic: true);

    expect(enricher.calls, unorderedEquals(['t1', 't2']));
  });

  test('limited to some titles, leaves the others alone', () async {
    await insert(3);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2', 't3'});

    final LibraryEnrichmentResult? result = await session().start(enricher: enricher, automatic: true, only: {'t2'});

    expect(enricher.calls, ['t2']);
    expect(result!.targets, 1);
  });

  test('a title that throws does not stop the others', () async {
    await insert(3);
    final _Enricher enricher = _Enricher(repository, answers: {'t1', 't2', 't3'});
    enricher.onEnrich = (id) async {
      if (enricher.calls.length == 1) throw StateError('base occupée');
    };

    await session().start(enricher: enricher, automatic: true);

    expect(enricher.calls, hasLength(3));
  });
}
