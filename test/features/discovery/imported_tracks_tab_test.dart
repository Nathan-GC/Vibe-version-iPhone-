import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/blacklist_repository.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/library_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/discovery/presentation/import_screen.dart';
import 'package:playlist_app/features/discovery/presentation/imported_tracks_tab.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';

class _RecordingPlayerController extends PlayerController {
  final List<Set<String>> removed = [];

  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  @override
  Future<void> removeTracks(Set<String> trackIds) async => removed.add(trackIds);
}

ScannedTrack _scanned(String id, String filePath) => ScannedTrack(
      id: id,
      title: 'Song $id',
      album: '',
      primaryArtist: 'Artist',
      artists: const ['Artist'],
      filePath: filePath,
      durationMs: 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    );

/// Identité lue sans ffprobe : clé = nom du fichier choisi.
class _FakeScanService extends LibraryScanService {
  @override
  Future<ScannedTrack?> identify(File file) async => _scanned(file.uri.pathSegments.last.split('.').first, file.path);
}

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    for (final String id in ['a', 'b']) {
      await TrackRepository(db).upsertTrack(_scanned(id, '/music/$id.mp3'));
    }
  });

  tearDown(() => db.close());

  /// Les écritures Drift se terminent hors de l'horloge simulée du test.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> pumpTab(WidgetTester tester, {required int extra, PlayerController? player}) async {
    await tester.runAsync(() async {
      for (int i = 0; i < extra; i++) {
        await TrackRepository(db).upsertTrack(_scanned('x$i', '/music/x$i.mp3'));
      }
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => player ?? _RecordingPlayerController()),
      ],
      child: const MaterialApp(home: Scaffold(body: ImportedTracksTab())),
    ));
    await settle(tester);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  testWidgets('the search field only appears from 12 tracks', (tester) async {
    await pumpTab(tester, extra: 9);
    expect(find.byType(TextField), findsNothing);

    await tester.runAsync(() => TrackRepository(db).upsertTrack(_scanned('y', '/music/y.mp3')));
    await settle(tester);
    expect(find.byType(TextField), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('the selection survives a search, and "Masquer" covers every checked track', (tester) async {
    final _RecordingPlayerController player = _RecordingPlayerController();
    await pumpTab(tester, extra: 12, player: player);

    await search(tester, 'x2');
    await tester.tap(find.byType(TrackRow));
    await tester.pump();
    await search(tester, 'song b');
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(find.text('2 titres sélectionnés'), findsOneWidget);
    await search(tester, 'zzz');
    expect(find.text('Aucun titre ne correspond à cette recherche.'), findsOneWidget);
    expect(find.text('2 titres sélectionnés'), findsOneWidget);

    await tester.tap(find.text('Masquer'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Masquer')));
    await settle(tester);

    expect(player.removed, [
      {'x2', 'b'}
    ]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('360 x 640, text at 200 % with keyboard and a selection: no overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpTab(tester, extra: 12);

    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    await tester.showKeyboard(find.byType(TextField));
    // Hauteur laissée à l'onglet sous la barre de titre, les onglets et le clavier.
    tester.view.viewInsets = const FakeViewPadding(bottom: 410);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // La recherche garde le champ et la liste utilisables, sans le sélecteur de vue.
    await search(tester, 'x2');
    expect(tester.takeException(), isNull);
    expect(find.byType(SegmentedButton<ImportedTracksFilter>), findsNothing);
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('selected tracks are masked, then restored from the blacklist', (tester) async {
    final _RecordingPlayerController player = _RecordingPlayerController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => player),
        blacklistRepositoryProvider.overrideWithValue(BlacklistRepository(db, fileExists: (_) async => true)),
      ],
      child: const MaterialApp(home: Scaffold(body: ImportedTracksTab())),
    ));
    await settle(tester);

    // Masquage manuel : sélection puis confirmation.
    await tester.tap(find.text('Song a'));
    await tester.pump();
    expect(find.text('1 titre sélectionné'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.visibility_off_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Masquer')));
    await settle(tester);

    expect(find.text('Song a'), findsNothing);
    expect(find.text('Song b'), findsOneWidget);
    expect(
        player.removed,
        [
          {'a'}
        ],
        reason: 'retiré aussi de la file de lecture');

    // Liste noire : titre, artiste et chemin, puis restauration.
    await tester.tap(find.text('Liste noire (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Song a'), findsOneWidget);
    expect(find.textContaining('/music/a.mp3'), findsOneWidget);
    await tester.tap(find.text('Restaurer'));
    await settle(tester);

    expect(find.textContaining('Liste noire vide'), findsOneWidget);
    expect(await tester.runAsync(() => TrackRepository(db).findById('a')), isNotNull);

    // Démontage : laisse Drift fermer ses flux (Timer.run) avant db.close().
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('"Masquer un fichier..." blacklists device files, imported or not', (tester) async {
    final _RecordingPlayerController player = _RecordingPlayerController();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => player),
        libraryScanServiceProvider.overrideWithValue(_FakeScanService()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: ImportedTracksTab(pickAudioFiles: () async => ['/picker-cache/c.mp3', '/picker-cache/a.mp3']),
        ),
      ),
    ));
    await settle(tester);
    await tester.tap(find.text('Liste noire (0)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Masquer un fichier...'));
    await settle(tester);

    expect(find.text('2 fichiers ajoutés à la liste noire, dont 1 retiré de la bibliothèque.'), findsOneWidget);
    expect(find.text('Liste noire (2)'), findsOneWidget);
    expect(find.text('Song c'), findsOneWidget);
    expect(find.text('Song a'), findsOneWidget);
    expect(
        player.removed,
        [
          {'a'}
        ],
        reason: 'déjà en bibliothèque : retiré aussi de la file de lecture');
    final TrackRepository tracks = TrackRepository(db);
    expect(await tester.runAsync(() => tracks.findById('a')), isNull);
    // c, jamais importé : refusé par un scan ultérieur, où qu'il soit trouvé.
    await tester.runAsync(() => tracks.upsertTrack(_scanned('c', '/music/c.mp3')));
    expect(await tester.runAsync(() => tracks.findById('c')), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('a refused hide or restore: message, the tab stays usable', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(_RecordingPlayerController.new),
        blacklistRepositoryProvider.overrideWithValue(_RefusingBlacklist(db)),
      ],
      child: const MaterialApp(home: Scaffold(body: ImportedTracksTab())),
    ));
    await settle(tester);

    await tester.tap(find.text('Song a'));
    await tester.pump();
    await tester.tap(find.text('Masquer'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Masquer')));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Masquage impossible'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).onChanged, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });

  testWidgets('the checked tracks and the search survive "Playlists", and the hidden tab reads nothing',
      (tester) async {
    int pauses = 0;
    int resumes = 0;
    List<Track> all = const [];
    await tester.runAsync(() async => all = await db.select(db.tracks).get());
    final StreamController<List<Track>> source = StreamController<List<Track>>(
      onPause: () => pauses++,
      onResume: () => resumes++,
    );
    source.add([for (int i = 0; i < 12; i++) all.first.copyWith(id: 'n$i', title: 'Song n$i')]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(_RecordingPlayerController.new),
        libraryTracksProvider.overrideWith((ref) => source.stream),
      ],
      child: const MaterialApp(home: ImportScreen()),
    ));
    await settle(tester);
    await tester.tap(find.text('Titres'));
    await settle(tester);
    await search(tester, 'song n3');
    await tester.tap(find.byType(Checkbox));
    await tester.pump();

    await tester.tap(find.text('Playlists'));
    await settle(tester);
    expect(pauses, greaterThan(resumes), reason: 'onglet caché : son flux est en pause');
    await tester.tap(find.text('Titres'));
    await settle(tester);

    expect(resumes, pauses);
    expect(find.text('1 titre sélectionné'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'song n3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
    unawaited(source.close());
  });
}

class _RefusingBlacklist extends BlacklistRepository {
  _RefusingBlacklist(super.db);

  @override
  Future<void> blacklist(List<Track> tracks, {required BlacklistReason reason}) async => throw StateError('disque');
}
