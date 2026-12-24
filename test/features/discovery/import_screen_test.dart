import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/playlists/presentation/export/tune_my_music_steps.dart';

import '../../support/app_fonts.dart';
import '../playlists/presentation/transfer_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  final TransferHarness h = TransferHarness();

  setUp(h.open);
  tearDown(h.close);

  testWidgets('three sections, no link nor credentials to type', (tester) async {
    await h.pumpImport(tester);

    expect(find.text('Import / Export'), findsOneWidget);
    final List<double> tops = [
      for (final String title in ['Importer une playlist', 'Exporter une playlist', 'Tune My Music'])
        tester.getTopLeft(find.text(title)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(find.text('Choisir un fichier'), findsOneWidget);
    expect(find.text('Choisir une playlist'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('the site button opens Tune My Music in the browser', (tester) async {
    await h.pumpImport(tester);

    await h.tap(tester, find.text('Ouvrir Tune My Music'));

    expect(h.openedUrls, ['https://www.tunemymusic.com/fr/transfer']);
    expect(find.byType(SnackBar), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('the steps on the site are folded, one list for each way', (tester) async {
    await h.pumpImport(tester);
    Iterable<List<String>> steps() => tester.widgetList<NumberedSteps>(find.byType(NumberedSteps)).map((s) => s.steps);
    expect(steps(), isEmpty);

    await h.tap(tester, find.text('De Vibe vers Spotify, Deezer…'));
    expect(steps().single.skip(1), kFromVibeSteps);
    expect(steps().single.first, contains('Tune My Music (.csv)'));

    await h.tap(tester, find.text('De Vibe vers Spotify, Deezer…'));
    await h.tap(tester, find.text('De Spotify, Deezer… vers Vibe'));
    expect(steps(), [kToVibeSteps]);

    await h.teardown(tester);
  });

  testWidgets('no app can open the address: the message gives it', (tester) async {
    await h.pumpImport(tester);
    h.canOpenUrl = false;

    await h.tap(tester, find.text('Ouvrir Tune My Music'));

    expect(find.text('Impossible d\'ouvrir le navigateur. Adresse : tunemymusic.com'), findsOneWidget);

    await h.teardown(tester);
  });

  for (final (String mode, ThemeData Function() theme) in [('light', buildLightTheme), ('dark', buildDarkTheme)]) {
    testWidgets('200 % text on 360 x 640, $mode: page, sheets and dialogs do not overflow', (tester) async {
      await tester.runAsync(() => h.ordinary(1));
      await h.pumpImport(tester, size: const Size(360, 640), textScale: 2, theme: theme());
      expect(tester.takeException(), isNull);

      Future<void> reach(Finder finder) => tester.scrollUntilVisible(finder, 150,
          scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first);
      // Bouton « Retour » : à cette taille de texte, une feuille occupe tout l'écran.
      Future<void> close() async {
        await tester.binding.handlePopRoute();
        await h.settle(tester);
      }

      await reach(find.text('Choisir une playlist'));
      await h.tap(tester, find.text('Choisir une playlist'));
      expect(tester.takeException(), isNull);
      await h.tap(tester, find.widgetWithText(ListTile, 'Ma playlist'));
      expect(tester.takeException(), isNull);
      await h.tap(tester, find.text('Tune My Music (.csv)'));
      expect(find.text('« Ma playlist » est exportée'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await close();

      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await h.settle(tester);
      await reach(find.text('Choisir un fichier'));
      await h.importFile(tester, 'a.spotdl', spotdl([('Une liste au nom assez long', 'A', 'x'), ('B', 'A', 'y')]));
      expect(find.text('2 playlists dans ce fichier'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.tap(tester, find.widgetWithText(FilledButton, 'Importer'));
      await h.importFile(tester, 'b.spotdl', spotdl([('B', 'Un artiste au nom long', 'Un titre très long aussi')]));
      expect(find.text('Mettre à jour « B » ?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await h.tap(tester, find.text('Annuler'));

      for (final String way in ['De Vibe vers Spotify, Deezer…', 'De Spotify, Deezer… vers Vibe']) {
        await reach(find.text(way));
        await h.tap(tester, find.text(way));
        expect(tester.takeException(), isNull);
      }
      await reach(find.text('Ouvrir Tune My Music'));
      expect(tester.takeException(), isNull);

      await h.teardown(tester);
    });
  }
}
