import 'package:drift/drift.dart' show BooleanExpressionOperators, OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/fast_scrollbar.dart';
import 'package:playlist_app/core/shared/widgets/state_message.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/playlist_artist_candidate.dart';
import 'package:playlist_app/features/playlists/presentation/editor/add_by_artist_sheet.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Mix'));
    final TrackRepository repo = TrackRepository(db);
    Future<void> add(String id, String artist) => repo.upsertTrack(ScannedTrack(
          id: id,
          title: 'Title $id',
          album: '',
          primaryArtist: artist,
          artists: [artist],
          filePath: '/music/$id.mp3',
          durationMs: 180000,
          requiresUserReview: false,
          trimStartMs: 0,
          trimEndMs: 0,
        ));
    // Gros : 4 titres dont 1 déjà dans la playlist -> 3 à ajouter.
    for (int n = 1; n <= 4; n++) {
      await add('g$n', 'Gros');
    }
    // Complet : 3 titres tous dans la playlist.
    for (int n = 1; n <= 3; n++) {
      await add('c$n', 'Complet');
    }
    // Petit : 1 seul titre, absent de la playlist.
    await add('s1', 'Petit');
    // Deux : 2 titres, sous le seuil.
    await add('d1', 'Deux');
    await add('d2', 'Deux');
    // Un seul manquant.
    for (int n = 1; n <= 3; n++) {
      await add('m$n', 'Presque');
    }
    for (final String id in ['g1', 'c1', 'c2', 'c3', 'm1', 'm2']) {
      await db
          .into(db.playlistTracks)
          .insert(PlaylistTracksCompanion.insert(playlistId: 'p', trackId: id, position: 0));
    }
  });

  tearDown(() => db.close());

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: Scaffold(body: AddByArtistSheet(playlistId: 'p'))),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('without search, lists only artists with 3+ tracks and something to add', (tester) async {
    await openSheet(tester);

    expect(find.text('Gros'), findsOneWidget);
    expect(find.text('3 titres à ajouter'), findsOneWidget);
    expect(find.text('Presque'), findsOneWidget);
    expect(find.text('1 titre à ajouter'), findsOneWidget);
    expect(find.text('Complet'), findsNothing);
    expect(find.text('Petit'), findsNothing);
    expect(find.text('Deux'), findsNothing);

    await teardownTree(tester);
  });

  testWidgets('each artist shows a cover instead of a silhouette', (tester) async {
    await openSheet(tester);

    expect(find.byType(TrackCover), findsNWidgets(2));
    expect(find.byType(CircleAvatar), findsNothing);
    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(StateMessage, 'Aucun artiste trouvé.'), findsOneWidget);

    await teardownTree(tester);
  });

  for (final double scale in const [1, 2]) {
    testWidgets('long artist name, text x$scale on 360 x 640: no overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() => TrackRepository(db).upsertTrack(ScannedTrack(
            id: 'long',
            title: 'long',
            album: '',
            primaryArtist: 'Un artiste interminable ' * 5,
            artists: ['Un artiste interminable ' * 5],
            filePath: '/music/long.mp3',
            durationMs: 180000,
            requiresUserReview: false,
            trimStartMs: 0,
            trimEndMs: 0,
          )));
      await openSheet(tester);
      await tester.enterText(find.byType(TextField), 'interminable');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await teardownTree(tester);
    });
  }

  testWidgets('adds the artist in release order, search ignoring accents and punctuation', (tester) async {
    await tester.runAsync(() async {
      final TrackRepository repo = TrackRepository(db);
      const List<(String, String)> releases = [
        ('mars', '1975-03-01'),
        ('janvier', '1975-01-01'),
        ('mai', '1975-05-01')
      ];
      for (final (String id, String date) in releases) {
        await repo.upsertTrack(ScannedTrack(
          id: id,
          title: id,
          album: '',
          primaryArtist: 'Éloïse/DC',
          artists: const ['Éloïse/DC'],
          filePath: '/music/$id.mp3',
          durationMs: 180000,
          requiresUserReview: false,
          trimStartMs: 0,
          trimEndMs: 0,
        ));
        await (db.update(db.tracks)..where((t) => t.id.equals(id)))
            .write(TracksCompanion(releaseDate: Value(date), releaseYear: const Value(1975)));
      }
    });
    await openSheet(tester);

    await tester.enterText(find.byType(TextField), 'eloisedc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Éloïse/DC'));
    for (int i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    final List<PlaylistTrack> rows = (await tester.runAsync(() => (db.select(db.playlistTracks)
          ..where((t) => t.playlistId.equals('p') & t.trackId.isIn(const ['mars', 'janvier', 'mai']))
          ..orderBy([(t) => OrderingTerm.asc(t.position)]))
        .get()))!;
    expect(rows.map((r) => r.trackId), ['janvier', 'mars', 'mai']);

    await teardownTree(tester);
  });

  testWidgets('without search, says so when nothing is left to add', (tester) async {
    await tester.runAsync(() async {
      for (final String id in ['g2', 'g3', 'g4', 'm3']) {
        await db
            .into(db.playlistTracks)
            .insert(PlaylistTracksCompanion.insert(playlistId: 'p', trackId: id, position: 0));
      }
    });
    await openSheet(tester);

    expect(find.byType(ListTile), findsNothing);
    expect(find.textContaining('Rien à ajouter pour tes artistes de 3 titres ou plus'), findsOneWidget);

    await teardownTree(tester);
  });

  testWidgets('with search, ignores the threshold and greys out fully added artists', (tester) async {
    await openSheet(tester);

    await tester.enterText(find.byType(TextField), 'petit');
    await tester.pumpAndSettle();
    expect(find.text('Petit'), findsOneWidget);
    expect(find.text('1 titre à ajouter'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'complet');
    await tester.pumpAndSettle();
    expect(find.text('Complet'), findsOneWidget);
    expect(find.text('Déjà dans la playlist'), findsOneWidget);

    await teardownTree(tester);
  });

  Future<void> openLongSheet(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        artistsForPlaylistProvider.overrideWith((ref, id) async => [
              for (int i = 0; i < 60; i++)
                PlaylistArtistCandidate(artistName: 'Artiste $i', totalTracks: 3, missingTracks: 3),
            ]),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                TextButton(onPressed: () => AddByArtistSheet.show(context, 'p'), child: const Text('open')),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging the scrollbar thumb reaches the last artist', (tester) async {
    await openLongSheet(tester);
    expect(find.text('Artiste 59'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.text('Artiste 59'), findsOneWidget);
    // La place de l'indicateur d'ajout reste hors de la poignée.
    final ListTile tile = tester.widget(find.widgetWithText(ListTile, 'Artiste 59'));
    expect(tile.contentPadding!.resolve(TextDirection.ltr).right, FastScrollbar.gutter);
    await teardownTree(tester);
  });

  testWidgets('a new search starts again from the top of the list', (tester) async {
    await openLongSheet(tester);
    await dragThumbToBottom(tester);
    await tester.enterText(find.byType(TextField), 'artiste');
    await tester.pumpAndSettle();
    expect(find.text('Artiste 0'), findsOneWidget);
    await teardownTree(tester);
  });

  /// La feuille ouverte par-dessus une page poussée, comme depuis l'éditeur.
  Future<void> openOverPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(412, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: Scaffold(body: Text('accueil'))),
    ));
    tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => AddByArtistSheet.show(context, 'p'), child: const Text('open')),
            ),
          ),
        ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> settleWrite(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('a double tap closes the sheet once, never the page underneath', (tester) async {
    await openOverPage(tester);

    await tester.tap(find.text('Gros'));
    await tester.tap(find.text('Gros'), warnIfMissed: false);
    await settleWrite(tester);

    expect(find.text('open'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Gros : 3 titres ajoutés.'), findsOneWidget);

    await teardownTree(tester);
  });

  testWidgets('a refused addition says so, and the rows work again', (tester) async {
    await tester.runAsync(() =>
        db.customStatement("CREATE TRIGGER boom BEFORE INSERT ON playlist_tracks BEGIN SELECT RAISE(ABORT, 'x'); END"));
    await openOverPage(tester);

    await tester.tap(find.text('Gros'));
    await settleWrite(tester);
    expect(find.text('Ajout impossible, réessaie.'), findsOneWidget);
    expect(find.text('open'), findsOneWidget);

    await tester.runAsync(() => db.customStatement('DROP TRIGGER boom'));
    ScaffoldMessenger.of(tester.element(find.text('open'))).removeCurrentSnackBar();
    await tester.tap(find.text('open'));
    await settleWrite(tester);
    await tester.tap(find.text('Gros'));
    await settleWrite(tester);
    expect(find.text('Gros : 3 titres ajoutés.'), findsOneWidget);

    await teardownTree(tester);
  });
}
