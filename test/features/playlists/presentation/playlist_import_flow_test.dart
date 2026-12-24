import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

import 'transfer_harness.dart';

void main() {
  final TransferHarness h = TransferHarness();

  setUp(h.open);
  tearDown(h.close);

  testWidgets('a .spotdl file becomes a playlist, its titles greyed, with « Ouvrir »', (tester) async {
    await h.pumpImport(tester);

    await h.importFile(tester, 'Road.spotdl', spotdl([('Road', 'M83', 'Midnight City'), ('Road', 'The xx', 'Intro')]));
    // Rien en bibliothèque : l'écran d'association demande confirmation.
    await h.tap(tester, find.textContaining('Importer ·'));

    final Playlist created = (await h.playlists(tester)).single;
    expect(created.title, 'Road');
    expect(await h.missingTitles(tester, created.id), ['Midnight City', 'Intro']);
    expect(find.text('« Road » ajoutée à Mes playlists — 0 titre, 2 grisés.'), findsOneWidget);
    expect(h.picker.askedType, FileType.any);
    expect(h.picker.cacheClears, 1);
    await h.tap(tester, find.text('Ouvrir'));
    expect(find.text('EDIT ${created.id}'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('an unreadable or empty file says why and creates nothing', (tester) async {
    await h.pumpImport(tester);

    await h.importFile(tester, 'photo.txt', 'PNG\u0000\u0001');
    expect(find.text('Ce fichier est abîmé ou n\'est pas une playlist.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();
    await h.importFile(tester, 'vide.txt', '');
    expect(find.text('Aucun titre trouvé dans ce fichier.'), findsOneWidget);
    expect(await h.playlists(tester), isEmpty);
    expect(h.picker.cacheClears, 2);

    await h.teardown(tester);
  });

  testWidgets('a file over 20 MB is not even read', (tester) async {
    await h.pumpImport(tester);

    h.picker.next = FakePickedFile('film.mp4', '', size: 20 * 1024 * 1024 + 1);
    await h.tap(tester, find.text('Choisir un fichier'));

    expect(find.text('Ce fichier est trop gros pour une liste de titres.'), findsOneWidget);
    expect(await h.playlists(tester), isEmpty);
    expect(h.picker.cacheClears, 1);

    await h.teardown(tester);
  });

  testWidgets('choosing no file does nothing', (tester) async {
    await h.pumpImport(tester);

    await h.tap(tester, find.text('Choisir un fichier'));

    expect(find.byType(SnackBar), findsNothing);
    expect(await h.playlists(tester), isEmpty);

    await h.teardown(tester);
  });

  testWidgets('several playlists: unchecked ones are skipped, no matching screen, one message', (tester) async {
    await tester.runAsync(() => h.track('t1', 'Intro', artist: 'The xx'));
    await h.pumpImport(tester);

    await h.importFile(
      tester,
      'tout.spotdl',
      spotdl([('A', 'The xx', 'Intro'), ('A', 'M83', 'Wait'), ('B', 'M83', 'Outro'), ('C', 'Air', 'Run')]),
    );
    expect(find.text('3 playlists dans ce fichier'), findsOneWidget);
    expect(find.text('2 titres'), findsOneWidget);
    expect(find.text('1 titre'), findsNWidgets(2));
    await h.tap(tester, find.text('Tout décocher'));
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Importer')).onPressed, isNull);
    await h.tap(tester, find.text('Tout cocher'));
    await h.tap(tester, find.widgetWithText(CheckboxListTile, 'B'));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));

    expect(find.text('Associer les titres'), findsNothing);
    expect((await h.playlists(tester)).map((p) => p.title), unorderedEquals(['A', 'C']));
    expect(find.text('2 playlists ajoutées — 1 titre, 2 grisés.'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('several playlists: an ambiguous title takes the same version as the matching screen', (tester) async {
    await tester.runAsync(() async {
      await h.track('v1', 'Intro', artist: 'The xx', album: 'Un');
      await h.track('v2', 'Intro', artist: 'The xx', album: 'Deux');
    });
    await h.pumpImport(tester);

    await h.importFile(tester, 'seule.spotdl', spotdl([('Seule', 'The xx', 'Intro')]));
    await h.tap(tester, find.textContaining('Importer ·'));
    await h.importFile(tester, 'deux.spotdl', spotdl([('X', 'The xx', 'Intro'), ('Y', 'The xx', 'Intro')]));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));

    final Map<String, String> chosen = {};
    for (final Playlist p in await h.playlists(tester)) {
      chosen[p.title] = (await h.order(tester, p.id)).single;
    }
    expect(chosen.keys, unorderedEquals(['Seule', 'X', 'Y']));
    expect(chosen.values.toSet(), hasLength(1));

    await h.teardown(tester);
  });

  testWidgets('the same file again says it is up to date', (tester) async {
    await tester.runAsync(() => h.track('t1', 'Intro', artist: 'The xx'));
    await h.pumpImport(tester);

    await h.importFile(tester, 'Mix.txt', 'The xx - Intro');
    ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();
    await h.importFile(tester, 'Mix.txt', 'The xx - Intro');

    expect(find.text('« Mix » est déjà à jour.'), findsOneWidget);
    expect(await h.playlists(tester), hasLength(1));

    await h.teardown(tester);
  });

  testWidgets('a changed file asks: cancel changes nothing, update replaces, or create another', (tester) async {
    await tester.runAsync(() async {
      await h.track('t1', 'Intro', artist: 'The xx');
      await h.track('t2', 'Run', artist: 'Air');
    });
    await h.pumpImport(tester);
    await h.importFile(tester, 'Mix.txt', 'The xx - Intro');
    final String first = (await h.playlists(tester)).single.id;
    void clear() => ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();

    clear();
    await h.importFile(tester, 'Mix.txt', 'The xx - Intro\nAir - Run');
    expect(find.text('Mettre à jour « Mix » ?'), findsOneWidget);
    expect(find.textContaining('v1'), findsNothing);
    await h.tap(tester, find.text('Annuler'));
    expect(await h.playlists(tester), hasLength(1));
    expect(await h.order(tester, first), ['t1']);

    await h.importFile(tester, 'Mix.txt', 'The xx - Intro\nAir - Run');
    await h.tap(tester, find.text('Mettre à jour'));
    expect(await h.order(tester, first), ['t1', 't2']);
    expect(find.text('« Mix » mise à jour.'), findsOneWidget);
    expect(find.text('Ouvrir'), findsOneWidget);

    clear();
    await h.importFile(tester, 'Mix.txt', 'Air - Run');
    await h.tap(tester, find.text('Créer une autre playlist'));
    expect(await h.playlists(tester), hasLength(2));
    expect(await h.order(tester, first), ['t1', 't2']);

    await h.teardown(tester);
  });

  testWidgets('a file without any title never empties the playlist it names', (tester) async {
    await tester.runAsync(() => h.track('t1', 'Intro', artist: 'The xx'));
    await h.pumpImport(tester);
    await h.importFile(tester, 'Mix.json', '{"id":"m","title":"Mix","tracks":[{"title":"Intro","artist":"The xx"}]}');
    final String id = (await h.playlists(tester)).single.id;
    ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();

    await h.importFile(tester, 'Mix.json', '{"id":"m","title":"Mix","tracks":[]}');

    expect(find.text('« Mix » est déjà à jour.'), findsOneWidget);
    expect(await h.order(tester, id), ['t1']);

    await h.teardown(tester);
  });

  testWidgets('several playlists: an update still asks, and the single message counts it', (tester) async {
    await tester.runAsync(() async {
      await h.track('t1', 'Intro', artist: 'The xx');
      await h.track('t2', 'Run', artist: 'Air');
    });
    await h.pumpImport(tester);
    await h.importFile(tester, 'a.spotdl', spotdl([('A', 'The xx', 'Intro'), ('B', 'Air', 'Run')]));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));
    ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();

    await h.importFile(
      tester,
      'a.spotdl',
      spotdl([('A', 'The xx', 'Intro'), ('A', 'Air', 'Run'), ('B', 'Air', 'Run'), ('C', 'Air', 'Run')]),
    );
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));
    expect(find.text('Mettre à jour « A » ?'), findsOneWidget);
    await h.tap(tester, find.text('Mettre à jour'));

    expect(find.text('Associer les titres'), findsNothing);
    expect(await h.playlists(tester), hasLength(3));
    expect(find.text('1 playlist ajoutée — 1 titre. 1 mise à jour. 1 déjà à jour.'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.text('Choisir un fichier'))).removeCurrentSnackBar();

    await h.importFile(tester, 'a.spotdl', spotdl([('B', 'Air', 'Run'), ('C', 'Air', 'Run')]));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));
    expect(find.text('2 playlists déjà à jour.'), findsOneWidget);

    await h.teardown(tester);
  });

  /// La base refuse d'écrire la playlist « Boom ».
  Future<void> refuseBoom(WidgetTester tester) => tester.runAsync(() => h.db.customStatement(
      "CREATE TRIGGER boom BEFORE INSERT ON playlists WHEN NEW.title = 'Boom' BEGIN SELECT RAISE(ABORT, 'x'); END"));

  testWidgets('several playlists: a failing one does not stop the others, and the message counts it', (tester) async {
    await refuseBoom(tester);
    await h.pumpImport(tester);

    await h.importFile(tester, 'all.spotdl', spotdl([('Boom', 'A', 'One'), ('Road', 'B', 'Two')]));
    await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));

    expect((await h.playlists(tester)).map((p) => p.title), ['Road']);
    expect(find.text('1 playlist ajoutée — 0 titre, 1 grisé. 1 non importée.'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('a single playlist that cannot be written says so', (tester) async {
    await refuseBoom(tester);
    await h.pumpImport(tester);

    await h.importFile(tester, 'Boom.spotdl', spotdl([('Boom', 'A', 'One')]));
    await h.tap(tester, find.textContaining('Importer ·'));

    expect(find.text('Import impossible, réessaie.'), findsOneWidget);
    expect(await h.playlists(tester), isEmpty);

    await h.teardown(tester);
  });

  testWidgets('a system picker that fails says so', (tester) async {
    await h.pumpImport(tester);
    h.picker.pickFails = true;

    await h.tap(tester, find.text('Choisir un fichier'));

    expect(find.text('Impossible de lire ce fichier.'), findsOneWidget);

    await h.teardown(tester);
  });
}
