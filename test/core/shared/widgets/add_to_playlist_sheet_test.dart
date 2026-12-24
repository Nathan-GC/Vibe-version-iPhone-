import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/add_to_playlist_sheet.dart';
import 'package:playlist_app/core/shared/widgets/playlist_cover_image.dart';
import 'package:playlist_app/core/shared/widgets/playlist_list_sheet.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';

import 'scrollbar_drag.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await TrackRepository(db).upsertTrack(const ScannedTrack(
      id: 't1',
      title: 'Ma chanson',
      album: '',
      primaryArtist: 'Artist',
      artists: ['Artist'],
      filePath: '/music/t1.mp3',
      durationMs: 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    ));
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Mix'));
  });

  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<List<PlaylistTrack>> rows(WidgetTester tester) async {
    return (await tester.runAsync(
      () => (db.select(db.playlistTracks)
            ..where((t) => t.playlistId.equals('p'))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get(),
    ))!;
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => AddToPlaylistSheet.show(context, 't1'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> openSheetAgain(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('added: confirmation snackbar, then Annuler removes the row', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Mix'));
    await settle(tester);

    expect(find.text('"Ma chanson" a été ajouté à la playlist "Mix"'), findsOneWidget);
    expect((await rows(tester)).length, 1);

    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(await rows(tester), isEmpty);

    await dispose(tester);
  });

  testWidgets('a hidden title is shown again, then Annuler hides it instead of removing it', (tester) async {
    await tester.runAsync(() => db.into(db.playlistTracks).insert(
          PlaylistTracksCompanion.insert(playlistId: 'p', trackId: 't1', position: 5, hidden: const Value(true)),
        ));
    await openSheet(tester);
    await tester.tap(find.text('Mix'));
    await settle(tester);

    expect(find.text('"Ma chanson" est réaffiché dans la playlist "Mix"'), findsOneWidget);
    expect((await rows(tester)).single.hidden, isFalse);

    await tester.tap(find.text('Annuler'));
    await settle(tester);
    final PlaylistTrack after = (await rows(tester)).single;
    expect((after.hidden, after.position), (true, 5));

    await dispose(tester);
  });

  testWidgets('already present: error snackbar, nothing rewritten', (tester) async {
    await tester.runAsync(() => db.into(db.playlistTracks).insert(
          PlaylistTracksCompanion.insert(playlistId: 'p', trackId: 't1', position: 5),
        ));
    await openSheet(tester);
    await tester.tap(find.text('Mix'));
    await settle(tester);

    expect(find.text('Ce titre est déjà présent dans la playlist'), findsOneWidget);
    expect(find.text('Annuler'), findsNothing);
    final List<PlaylistTrack> after = await rows(tester);
    expect(after.length, 1);
    expect(after.single.position, 5);

    await dispose(tester);
  });

  testWidgets('add then duplicate: the red alert replaces the confirmation', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Mix'));
    await settle(tester);
    expect(find.text('Annuler'), findsOneWidget);

    await openSheetAgain(tester);
    await tester.tap(find.text('Mix'));
    await settle(tester);

    expect(find.text('Ce titre est déjà présent dans la playlist'), findsOneWidget);
    expect(find.text('Annuler'), findsNothing);

    await dispose(tester);
  });

  testWidgets('dragging the scrollbar thumb reaches the last playlist', (tester) async {
    await tester.runAsync(() async {
      for (int i = 0; i < 40; i++) {
        await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'x$i', title: 'Liste $i'));
      }
    });
    await openSheet(tester);
    List<String> titles() =>
        tester.widgetList<ListTile>(find.byType(ListTile)).map((tile) => (tile.title! as Text).data!).toList();
    expect(titles(), isNot(contains('Liste 39')));
    await dragThumbToBottom(tester);
    expect(titles(), contains('Liste 39'));
    await dispose(tester);
  });

  testWidgets('from 12 playlists on, a search finds the one to add to', (tester) async {
    await tester.runAsync(() async {
      for (int i = 0; i < 12; i++) {
        await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'x$i', title: 'Liste $i'));
      }
    });
    await openSheet(tester);

    await tester.enterText(find.byType(TextField), 'mix');
    await settle(tester);
    expect(find.byType(PlaylistRow), findsOneWidget);
    await tester.tap(find.widgetWithText(PlaylistRow, 'Mix'));
    await settle(tester);

    expect((await rows(tester)).length, 1);
    expect(find.byType(PlaylistRow), findsNothing);
    await dispose(tester);
  });

  testWidgets('a double tap closes the sheet once, never the page underneath', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: const MaterialApp(home: Scaffold(body: Text('accueil'))),
    ));
    tester.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => AddToPlaylistSheet.show(context, 't1'), child: const Text('open')),
            ),
          ),
        ));
    await tester.pumpAndSettle();
    await openSheetAgain(tester);

    await tester.tap(find.text('Mix'));
    await tester.tap(find.text('Mix'), warnIfMissed: false);
    await settle(tester);

    expect(find.text('open'), findsOneWidget);
    expect((await rows(tester)).length, 1);

    await dispose(tester);
  });

  testWidgets('a refused write closes the sheet and says so', (tester) async {
    await tester.runAsync(() =>
        db.customStatement("CREATE TRIGGER boom BEFORE INSERT ON playlist_tracks BEGIN SELECT RAISE(ABORT, 'x'); END"));
    await openSheet(tester);

    await tester.tap(find.text('Mix'));
    await settle(tester);

    expect(find.text('Ajout impossible, réessaie.'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await dispose(tester);
  });

  testWidgets('each playlist shows its cover and number of titles, under a heading', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.runAsync(() => db.into(db.playlistTracks).insert(
          PlaylistTracksCompanion.insert(playlistId: 'p', trackId: 't1', position: 0),
        ));
    await openSheet(tester);

    Finder inMix(Finder what) => find.descendant(of: find.widgetWithText(PlaylistRow, 'Mix'), matching: what);
    expect(inMix(find.byType(PlaylistCoverImage)), findsOneWidget);
    expect(inMix(find.text('1 titre')), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNothing);
    expect(tester.getSemantics(find.text('Ajouter à...')).flagsCollection.isHeader, isTrue);
    semantics.dispose();
    await dispose(tester);
  });

  for (final double scale in const [1, 2]) {
    testWidgets('long playlist name, text x$scale on 360 x 640: no overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.runAsync(() => db.into(db.playlists).insert(
            PlaylistsCompanion.insert(id: 'long', title: 'Une playlist au nom interminable ' * 4),
          ));
      await openSheet(tester);
      expect(tester.takeException(), isNull);
      // Deux playlists aux noms proches se distinguent souvent par la fin.
      final RenderParagraph name = tester.renderObject(find.textContaining('interminable', findRichText: true).last);
      expect(name.size.height, greaterThan(1.5 * name.getMaxIntrinsicHeight(double.infinity)), reason: 'deux lignes');
      await dispose(tester);
    });
  }

  test('truncateTitle keeps short titles and cuts long ones at 30 chars + ellipsis', () {
    expect(truncateTitle('Court'), 'Court');
    expect(truncateTitle('a' * 30), 'a' * 30);
    expect(truncateTitle('a' * 31), '${'a' * 30}…');
    // Un emoji compte pour un caractère et n'est jamais coupé en deux.
    expect(truncateTitle('${'a' * 29}🎧🎶'), '${'a' * 29}🎧…');
  });
}
