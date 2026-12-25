import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/networking/musicbrainz/musicbrainz_client.dart';
import 'package:playlist_app/core/storage/cover_art/remote_cover_localizer.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/library/presentation/metadata_editor_modal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/media/media_harness.dart';

/// Client iTunes factice : compte les recherches, aucun réseau.
class _FakeApi extends MetadataApiClient {
  int searches = 0;
  List<OnlineTrackResult> results = const [];

  /// Réponses retenues : une par recherche, dans l'ordre des appels.
  final List<Completer<List<OnlineTrackResult>>> gates = [];
  bool hold = false;
  final List<CancelToken?> tokens = [];

  @override
  Future<List<OnlineTrackResult>> searchByArtistAndTitle({
    String? artist,
    String? title,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    searches++;
    tokens.add(cancelToken);
    if (!hold) return results;
    gates.add(Completer<List<OnlineTrackResult>>());
    return gates.last.future;
  }
}

class _FakeMusicBrainz extends MusicBrainzClient {
  @override
  Future<List<OnlineTrackResult>> searchRecordings({
    required String artist,
    required String title,
    bool verifyCovers = true,
  }) async =>
      const [OnlineTrackResult(title: 'From MusicBrainz', artist: 'Some Artist')];
}

class _RefusingRepository extends TrackRepository {
  _RefusingRepository(super.db);

  @override
  Future<void> updateMetadata(
    String trackId, {
    required String title,
    required String artist,
    required EnrichmentStatus enrichmentStatus,
    String? album,
    int? releaseYear,
    String? coverArtUrl,
    String? genre,
  }) async =>
      throw StateError('disque plein');
}

class _FakeLocalizer implements RemoteCoverLocalizer {
  final List<String> localized = [];

  @override
  Future<bool> localizeTrack(String trackId) async {
    localized.add(trackId);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase db;
  late TrackRepository repository;
  late _FakeApi api;
  late _FakeLocalizer localizer;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
    api = _FakeApi();
    localizer = _FakeLocalizer();
  });
  tearDown(() => db.close());

  Future<Track> insertTrack(WidgetTester tester, {String cover = ''}) async {
    return (await tester.runAsync(() async {
      await repository.upsertTrack(const ScannedTrack(
        id: 't1',
        title: 'Some Title',
        album: '',
        primaryArtist: 'Some Artist',
        artists: ['Some Artist'],
        filePath: '/music/t1.mp3',
        durationMs: 180000,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
      ));
      if (cover.isNotEmpty) await repository.updateCoverArtPath('t1', cover);
      return repository.findById('t1');
    }))!;
  }

  Future<void> open(
    WidgetTester tester,
    Track track, {
    String? initialSearchQuery,
    TrackRepository? trackRepository,
    bool asDialog = false,
  }) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        metadataApiClientProvider.overrideWithValue(api),
        musicBrainzClientProvider.overrideWithValue(_FakeMusicBrainz()),
        if (trackRepository != null) trackRepositoryProvider.overrideWithValue(trackRepository),
        remoteCoverLocalizerProvider.overrideWithValue(localizer),
        previewPlayerControllerProvider.overrideWithBuild((_, __) => null),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: asDialog
              ? Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        showDialog<void>(context: context, builder: (_) => MetadataEditorModal(track: track)),
                    child: const Text('écran du dessous'),
                  ),
                )
              : MetadataEditorModal(track: track, initialSearchQuery: initialSearchQuery),
        ),
      ),
    ));
    if (asDialog) {
      await tester.tap(find.text('écran du dessous'));
      await tester.pumpAndSettle();
    }
    await tester.pump();
    await tester.pump();
  }

  /// Les écritures Drift se terminent hors de l'horloge simulée du test.
  Future<void> write(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }

  Finder field(String label, [int index = 0]) => find.widgetWithText(TextField, label).at(index);

  Future<Track> stored(WidgetTester tester) async => (await tester.runAsync(() => repository.findById('t1')))!;

  Future<Track> insertFull(WidgetTester tester) async {
    await insertTrack(tester);
    await tester.runAsync(() => (db.update(db.tracks)..where((t) => t.id.equals('t1'))).write(const TracksCompanion(
          album: Value('Old Album'),
          releaseYear: Value(2001),
          tags: Value(['Pop']),
        )));
    return stored(tester);
  }

  testWidgets('switch OFF: opening the editor sends nothing, the explicit button launches the search', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester));

    expect(api.searches, 0);
    final Finder button = find.text('Rechercher sur iTunes');
    expect(button, findsOneWidget);

    await tester.tap(find.text('Rechercher sur iTunes'));
    await tester.pump();
    await tester.pump();

    expect(api.searches, 1);
    expect(find.text('Rechercher sur iTunes'), findsNothing);
  });

  testWidgets('switch ON: the search starts on opening, no button', (tester) async {
    await open(tester, await insertTrack(tester));

    expect(api.searches, 1);
    expect(find.text('Rechercher sur iTunes'), findsNothing);
  });

  testWidgets('switch OFF but explicit sparkle search (initialSearchQuery): searches on opening', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester), initialSearchQuery: 'some file name');

    expect(api.searches, 1);
  });

  testWidgets('a cover URL coming from the database is not loaded: placeholder, and not localized on save', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester, cover: 'https://example.com/cover.jpg'));

    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);

    await tester.tap(find.text('Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    expect(localizer.localized, isEmpty);
  });

  testWidgets('a cover chosen from the suggestions is localized on save, even with the switch OFF', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    api.results = const [
      OnlineTrackResult(title: 'Some Title', artist: 'Some Artist', coverArtUrl: 'https://example.com/new.jpg'),
    ];
    await open(tester, await insertTrack(tester));
    await tester.tap(find.text('Rechercher sur iTunes'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.widgetWithText(ListTile, 'Some Title'));
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    expect(localizer.localized, ['t1']);
    expect((await tester.runAsync(() => repository.findById('t1')))!.coverArtPath, 'https://example.com/new.jpg');
  });

  testWidgets('a suggestion shows the title then "Artist · Album · year", with a small thumbnail', (tester) async {
    api.results = const [
      OnlineTrackResult(
        title: 'Found Title',
        artist: 'Found Artist',
        album: 'Found Album',
        releaseYear: 1999,
        coverArtUrl: 'https://is1.mzstatic.com/image/thumb/a.jpg/1000x1000bb.jpg',
      ),
    ];
    final Track track = await insertTrack(tester);
    await open(tester, track);
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 3;
    await tester.pump();

    final Finder tile = find.widgetWithText(ListTile, 'Found Title');
    expect(tile, findsOneWidget);
    expect(find.descendant(of: tile, matching: find.text('Found Artist · Found Album · 1999')), findsOneWidget);
    final ImageProvider provider = tester.widget<Image>(find.descendant(of: tile, matching: find.byType(Image))).image;
    final NetworkImage network = (provider as ResizeImage).imageProvider as NetworkImage;
    expect(network.url, endsWith('/200x200bb.jpg'));
  });

  testWidgets('only the fields the user changed are written over what enrichment filled meanwhile', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester));
    await tester.runAsync(() => (db.update(db.tracks)..where((t) => t.id.equals('t1'))).write(const TracksCompanion(
          album: Value('Found Album'),
          releaseYear: Value(1999),
          tags: Value(['Rock']),
          coverArtPath: Value('/covers/found.jpg'),
        )));

    await tester.enterText(field('Titre'), 'Better Title');
    await tester.tap(find.text('Enregistrer'));
    await write(tester);

    final Track saved = await stored(tester);
    expect(saved.title, 'Better Title');
    expect((saved.album, saved.releaseYear, saved.tags.first, saved.coverArtPath),
        ('Found Album', 1999, 'Rock', '/covers/found.jpg'));
  });

  testWidgets('a changed album and an emptied year are written, the year as 0', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertFull(tester));

    await tester.enterText(field('Album'), 'New Album');
    await tester.enterText(field('Année'), '');
    await tester.tap(find.text('Enregistrer'));
    await write(tester);

    final Track saved = await stored(tester);
    expect((saved.album, saved.releaseYear, saved.tags.first), ('New Album', 0, 'Pop'));
  });

  testWidgets('only the last search shows; the previous one is cancelled', (tester) async {
    api.hold = true;
    await open(tester, await insertTrack(tester));
    await tester.tap(find.byTooltip('Rechercher'));
    await tester.pump();

    api.gates[1].complete(const [OnlineTrackResult(title: 'Second Answer', artist: 'A')]);
    await tester.pump();
    api.gates[0].complete(const [OnlineTrackResult(title: 'First Answer', artist: 'A')]);
    await tester.pump();

    expect(find.text('Second Answer'), findsOneWidget);
    expect(find.text('First Answer'), findsNothing);
    expect(api.tokens.first!.isCancelled, isTrue);
  });

  testWidgets('switching source cancels iTunes and its late answer is ignored', (tester) async {
    api.hold = true;
    await open(tester, await insertTrack(tester));
    await tester.tap(find.text('MusicBrainz'));
    await tester.pump();
    await tester.pump();

    api.gates.single.complete(const [OnlineTrackResult(title: 'Late iTunes', artist: 'A')]);
    await tester.pump();

    expect(find.text('From MusicBrainz'), findsOneWidget);
    expect(find.text('Late iTunes'), findsNothing);
    expect(api.tokens.single!.isCancelled, isTrue);
  });

  testWidgets('closing the editor cancels the running search', (tester) async {
    api.hold = true;
    await open(tester, await insertTrack(tester));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);

    expect(api.tokens.single!.isCancelled, isTrue);
  });

  testWidgets('a refused write: message, button back, the input stays', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester), trackRepository: _RefusingRepository(db), asDialog: true);

    await tester.enterText(field('Titre'), 'Typed Title');
    await tester.tap(find.text('Enregistrer'));
    await write(tester);

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Enregistrement impossible'), findsOneWidget);
    expect(find.text('Typed Title'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });

  testWidgets('save then back at once: only the editor closes', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester), asDialog: true);

    await tester.tap(find.text('Enregistrer'));
    await tester.binding.handlePopRoute();
    await write(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('écran du dessous'), findsOneWidget);
    expect(find.byType(MetadataEditorModal), findsNothing);
  });

  testWidgets('an empty artist or title is said on the field, nothing is written', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester));

    await tester.enterText(field('Artiste'), '');
    await tester.enterText(field('Titre'), ' ');
    await tester.tap(find.text('Enregistrer'));
    await write(tester);

    expect(find.text('Indique un artiste.'), findsOneWidget);
    expect(find.text('Indique un titre.'), findsOneWidget);
    expect((await stored(tester)).title, 'Some Title');
    await tester.enterText(field('Artiste'), 'Someone');
    await tester.pump();
    expect(find.text('Indique un artiste.'), findsNothing);
  });

  testWidgets('an online cover replaces the image picked just before', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    final MediaHarness h = MediaHarness(tester);
    await h.photo(40, 40);
    api.results = const [
      OnlineTrackResult(title: 'Some Title', artist: 'Some Artist', coverArtUrl: 'https://example.com/new.jpg'),
    ];
    await open(tester, await insertTrack(tester));
    await tester.tap(find.byIcon(Icons.add_photo_alternate_outlined));
    await h.settle();
    await tester.tap(find.text('Valider'));
    await h.settle();
    final ImageProvider picked = (tester.widget<Image>(find.byType(Image)).image as ResizeImage).imageProvider;
    expect((picked as FileImage).file.path, contains('recadrage_'));
    await tester.tap(find.text('Rechercher sur iTunes'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.widgetWithText(ListTile, 'Some Title'));
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await write(tester);

    expect(find.textContaining('Enregistrement impossible'), findsNothing);
    expect((await stored(tester)).coverArtPath, 'https://example.com/new.jpg');
  });

  testWidgets('a picked photo that cannot be read says so and keeps the cover', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    final MediaHarness h = MediaHarness(tester);
    h.gallery = File('${h.root.path}/broken.png')..writeAsStringSync('pas une image');
    await open(tester, await insertTrack(tester, cover: '/covers/x.jpg'));

    await tester.tap(find.byType(Image));
    await h.settle();

    expect(find.text('Impossible d\'importer l\'image'), findsOneWidget);
    final ImageProvider shown = (tester.widget<Image>(find.byType(Image)).image as ResizeImage).imageProvider;
    expect((shown as FileImage).file.path, '/covers/x.jpg');
  });

  testWidgets('a suggestion without a cover keeps showing the one that stays', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    api.results = const [
      OnlineTrackResult(title: 'With Cover', artist: 'Some Artist', coverArtUrl: 'https://example.com/new.jpg'),
      OnlineTrackResult(title: 'Without', artist: 'Some Artist'),
    ];
    await open(tester, await insertTrack(tester, cover: '/covers/x.jpg'));
    await tester.tap(find.text('Rechercher sur iTunes'));
    await tester.pump();
    await tester.pump();

    await tester.tap(find.widgetWithText(ListTile, 'With Cover'));
    await tester.tap(find.widgetWithText(ListTile, 'Without'));
    await tester.pump();

    final ImageProvider shown = (tester.widget<Image>(find.byType(Image).first).image as ResizeImage).imageProvider;
    expect((shown as FileImage).file.path, '/covers/x.jpg');
    await tester.tap(find.text('Enregistrer'));
    await write(tester);
    expect((await stored(tester)).coverArtPath, '/covers/x.jpg');
    expect(localizer.localized, isEmpty);
  });

  testWidgets('a local cover is decoded at its displayed size', (tester) async {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    await open(tester, await insertTrack(tester, cover: '/covers/x.jpg'));

    final ImageProvider provider = tester.widget<Image>(find.byType(Image)).image;
    expect((provider as ResizeImage).height, 56);
  });
}
