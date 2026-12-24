import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/playlist_list_sheet.dart';
import 'package:playlist_app/core/shared/widgets/state_message.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_manifest_service.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';
import 'package:playlist_app/features/playlists/presentation/export/tune_my_music_steps.dart';

import 'transfer_harness.dart';

void main() {
  final TransferHarness h = TransferHarness();

  setUp(h.open);
  tearDown(h.close);

  /// Ouvre « Exporter « [title] » » depuis la page.
  Future<void> openExport(WidgetTester tester, String title) async {
    await h.tap(tester, find.text('Choisir une playlist'));
    await h.tap(tester, find.widgetWithText(ListTile, title));
  }

  Finder inSheet(String text) => find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

  List<String> steps(WidgetTester tester) => tester
      .widget<NumberedSteps>(find.descendant(of: find.byType(BottomSheet), matching: find.byType(NumberedSteps)))
      .steps;

  /// Playlist « p » de [count] titres, insérés d'un bloc (501 un à un seraient lents).
  Future<void> fillMany(int count) async {
    await h.playlist('p', 'Longue');
    await h.db.batch((batch) {
      for (int n = 0; n < count; n++) {
        batch.insert(
            h.db.tracks,
            TracksCompanion.insert(
                id: 't$n',
                title: 'Titre $n',
                album: '',
                artists: ['A'],
                durationSeconds: 180,
                filePath: '/m/$n.mp3',
                releaseDate: const Value('')));
        batch.insert(h.db.playlistTracks, PlaylistTracksCompanion.insert(playlistId: 'p', trackId: 't$n', position: n));
      }
    });
  }

  testWidgets('the sheet lists every playlist: the app ones, mine, then the artists', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('art', 'Air', artistKey: 'air');
      await h.playlist('p', 'Ma playlist');
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
      await h.playlist(kLikedPlaylistId, 'Titres likés');
    });
    await h.pumpImport(tester);

    await h.tap(tester, find.text('Choisir une playlist'));

    final Iterable<PlaylistRow> rows = tester.widgetList<PlaylistRow>(find.byType(PlaylistRow));
    expect(rows.map((row) => row.playlist.title), ['Titres likés', 'Tous les titres importés', 'Ma playlist', 'Air']);
    expect(find.text('0 titre · Artiste'), findsOneWidget);
    expect(find.text('Rechercher une playlist'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('from 12 playlists a search narrows the sheet', (tester) async {
    await tester.runAsync(() async {
      for (int n = 1; n <= 12; n++) {
        await h.playlist('p$n', 'Liste $n');
      }
    });
    await h.pumpImport(tester);

    await h.tap(tester, find.text('Choisir une playlist'));
    await tester.enterText(find.widgetWithText(TextField, 'Rechercher une playlist'), '11');
    await h.settle(tester);
    expect(find.byType(PlaylistRow), findsOneWidget);
    await h.tap(tester, find.widgetWithText(ListTile, 'Liste 11'));
    expect(find.text('Exporter « Liste 11 »'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('without any playlist the sheet says so', (tester) async {
    await h.pumpImport(tester);

    await h.tap(tester, find.text('Choisir une playlist'));

    expect(find.widgetWithText(StateMessage, 'Tu n\'as pas encore de playlist.'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('a Vibe file is saved under the playlist name, without asking for an author', (tester) async {
    await tester.runAsync(() => h.ordinary(2));
    await h.pumpImport(tester);

    await openExport(tester, 'Ma playlist');
    expect(find.text('Exporter « Ma playlist »'), findsOneWidget);
    expect(find.textContaining('fichiers :'), findsNothing);
    await h.tap(tester, find.text('Fichier Vibe (.json)'));

    expect(find.textContaining('auteur'), findsNothing);
    final file = h.picker.saved.single;
    expect((file.name, file.mimeType), ('Ma playlist.json', 'application/json'));
    final Map<String, dynamic> json = jsonDecode(utf8.decode(file.bytes)) as Map<String, dynamic>;
    expect((json['tracks'] as List).map((t) => (t as Map)['title']), ['Track 1', 'Track 2']);
    expect(find.text('« Ma playlist » exportée.'), findsOneWidget);
    expect(find.text('Démarrer le transfert'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('after a Tune My Music file, a sheet gives the steps on the site and stays while it is open',
      (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Été');
      await h.track('t1', 'Déjà', artist: 'Zoé');
      await h.fill('p', ['t1']);
    });
    await h.pumpImport(tester);

    await openExport(tester, 'Été');
    await h.tap(tester, find.text('Tune My Music (.csv)'));

    final file = h.picker.saved.single;
    expect((file.name, file.mimeType), ('Été.csv', 'text/csv'));
    expect(file.bytes.take(3), [0xEF, 0xBB, 0xBF]);
    expect(utf8.decode(file.bytes), 'Title,Artist,Album,Playlist name\r\nDéjà,Zoé,,Été\r\n');

    expect(find.text('« Été » est exportée'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(steps(tester), kFromVibeSteps);
    await h.tap(tester, inSheet('Ouvrir Tune My Music'));
    expect(h.openedUrls, ['https://www.tunemymusic.com/fr/transfer']);
    expect(find.text('« Été » est exportée'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('without a browser the steps give way to the message', (tester) async {
    await tester.runAsync(() => h.ordinary(1));
    await h.pumpImport(tester);
    h.canOpenUrl = false;

    await openExport(tester, 'Ma playlist');
    await h.tap(tester, find.text('Tune My Music (.csv)'));
    await h.tap(tester, inSheet('Ouvrir Tune My Music'));

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Impossible d\'ouvrir le navigateur. Adresse : tunemymusic.com'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('over 500 titles the sheet announces two files and both are saved', (tester) async {
    await tester.runAsync(() => fillMany(501));
    await h.pumpImport(tester);

    await openExport(tester, 'Longue');
    expect(find.textContaining('2 fichiers : le site accepte 500 titres à la fois gratuitement.'), findsOneWidget);
    await h.tap(tester, find.text('Tune My Music (.csv)'));

    expect(h.picker.saved.map((f) => f.name), ['Longue (1 sur 2).csv', 'Longue (2 sur 2).csv']);
    expect(const LineSplitter().convert(utf8.decode(h.picker.saved[0].bytes)), hasLength(501));
    expect(const LineSplitter().convert(utf8.decode(h.picker.saved[1].bytes)), hasLength(2));
    expect(find.text('« Longue » est exportée en 2 fichiers'), findsOneWidget);
    expect(steps(tester), [...kFromVibeSteps, 'Recommence avec chaque fichier.']);

    await h.teardown(tester);
  });

  testWidgets('cancelling a window stops there and says what was saved', (tester) async {
    await tester.runAsync(() => fillMany(1001));
    await h.pumpImport(tester);
    h.picker.cancelAt = 1;

    await openExport(tester, 'Longue');
    await h.tap(tester, find.text('Tune My Music (.csv)'));

    expect(h.picker.saved, hasLength(2));
    expect(find.text('1 fichier sur 3 enregistré.'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('cancelling the only window says nothing', (tester) async {
    await tester.runAsync(() => h.ordinary(1));
    await h.pumpImport(tester);
    h.picker.cancelAt = 0;

    await openExport(tester, 'Ma playlist');
    await h.tap(tester, find.text('Fichier Vibe (.json)'));

    expect(find.byType(SnackBar), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('an empty playlist gives no CSV, but still a Vibe file', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Vide'));
    await h.pumpImport(tester);

    await openExport(tester, 'Vide');
    await h.tap(tester, find.text('Tune My Music (.csv)'));
    expect(find.text('Cette playlist est vide.'), findsOneWidget);
    expect(h.picker.saved, isEmpty);

    await openExport(tester, 'Vide');
    await h.tap(tester, find.text('Fichier Vibe (.json)'));
    expect(h.picker.saved.single.name, 'Vide.json');

    await h.teardown(tester);
  });

  testWidgets('a refused save says so instead of writing into a folder nobody can reach', (tester) async {
    await tester.runAsync(() => h.ordinary(1));
    await h.pumpImport(tester);
    h.picker.unavailable = true;

    await openExport(tester, 'Ma playlist');
    await h.tap(tester, find.text('Tune My Music (.csv)'));

    expect(find.text('Export impossible'), findsOneWidget);
    expect(find.textContaining('Exportée : '), findsNothing);
    expect(find.text('« Ma playlist » est exportée'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('a second tap does not open a second sheet, and the export still works afterwards', (tester) async {
    await tester.runAsync(() => h.ordinary(1));
    await h.pump(tester);

    final Finder export = find.widgetWithText(ActionChip, 'Exporter');
    // La puce est au bout de la ligne d'actions.
    await tester.ensureVisible(export);
    await tester.pump();
    await tester.tap(export);
    await tester.tap(export);
    await h.settle(tester);
    expect(find.text('Exporter « Ma playlist »'), findsOneWidget);
    await h.tap(tester, find.text('Fichier Vibe (.json)'));
    expect(h.picker.saved, hasLength(1));
    expect(find.text('Exporter « Ma playlist »'), findsNothing);
    await h.tap(tester, export);
    expect(find.text('Exporter « Ma playlist »'), findsOneWidget);

    await h.teardown(tester);
  });

  test('export file names', () {
    expect(PlaylistManifestService.exportFileNameFor('a/b:c'), 'a_b_c.json');
    expect(PlaylistManifestService.exportFileNameFor('  ', extension: 'csv'), 'playlist.csv');
    expect(PlaylistManifestService.exportFileNameFor('X', extension: 'csv', part: 2, parts: 3), 'X (2 sur 3).csv');
  });
}
