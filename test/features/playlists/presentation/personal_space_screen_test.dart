import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/playlists/presentation/personal_space_screen.dart';

import '../../../support/app_fonts.dart';
import '../../carousels/presentation/carousel_harness.dart';

void main() {
  late SpaceHarness h;

  setUpAll(loadAppFonts);
  setUp(() => h = SpaceHarness()..open());
  tearDown(() => h.close());

  Finder tile(String name) => find.bySemanticsLabel(RegExp('^$name, '));
  Rect box(WidgetTester tester, String name) =>
      tester.getRect(find.ancestor(of: find.text(name), matching: find.byType(InkWell)).first);

  testWidgets('two named tiles count the titles and open their page', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Une', tracks: 3));
    // Police de l'app : avec celle de test, bien plus large, les tuiles s'empileraient.
    await h.pump(tester, theme: buildLightTheme());

    expect(find.byTooltip('Bibliothèque'), findsNothing);
    expect(find.byTooltip('Nettoyage du stockage'), findsNothing);
    expect(find.bySemanticsLabel('Bibliothèque, 3 titres'), findsOneWidget);
    expect(find.bySemanticsLabel('Nettoyage, Titres sans playlist'), findsOneWidget);
    expect(box(tester, 'Bibliothèque').width, box(tester, 'Nettoyage').width);
    expect(box(tester, 'Bibliothèque').top, box(tester, 'Nettoyage').top);
    expect(box(tester, 'Bibliothèque').height, greaterThanOrEqualTo(64));

    await h.tapAndSettle(tester, tile('Bibliothèque'));
    expect(find.text('BIBLIOTHEQUE'), findsOneWidget);
    await h.teardown(tester);

    await h.pump(tester);
    await h.tapAndSettle(tester, tile('Nettoyage'));
    expect(find.text('NETTOYAGE'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('tiles: side by side at 100 %, stacked at 200 %, no overflow on both screens', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Une playlist au nom vraiment très très long', tracks: 1));
    for (final ThemeData theme in [buildLightTheme(), buildDarkTheme()]) {
      for (final Size size in const [Size(360, 640), Size(412, 915)]) {
        for (final double textScale in [1, 2]) {
          await h.pump(tester, size: size, textScale: textScale, theme: theme);
          final Rect library = box(tester, 'Bibliothèque');
          final Rect cleanup = box(tester, 'Nettoyage');
          if (textScale == 1) {
            expect(cleanup.top, library.top, reason: '$size');
          } else {
            expect(cleanup.top, greaterThan(library.bottom), reason: '$size');
            expect(cleanup.width, size.width - 32);
          }
          expect(tester.takeException(), isNull, reason: '$size x$textScale');
          await h.teardown(tester);
        }
      }
    }
  });

  testWidgets('the tile keeps its height while the count is not known yet', (tester) async {
    await h.pump(tester, size: const Size(360, 640), textScale: 2, theme: buildLightTheme(), overrides: [
      libraryTrackCountProvider.overrideWith((ref) => const Stream<int>.empty()),
    ]);
    final double unknown = box(tester, 'Bibliothèque').height;
    expect(find.bySemanticsLabel('Bibliothèque'), findsOneWidget);
    await h.teardown(tester);

    await h.pump(tester, size: const Size(360, 640), textScale: 2, theme: buildLightTheme());
    expect(box(tester, 'Bibliothèque').height, unknown);
    await h.teardown(tester);
  });

  testWidgets('"+" menu: new playlist, import, new carousel; other bar actions stay', (tester) async {
    await h.pump(tester);
    expect(find.byTooltip('Paramètres'), findsOneWidget);

    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    expect(find.text('Nouvelle playlist'), findsOneWidget);
    expect(find.text('Importer une playlist'), findsOneWidget);
    expect(find.text('Nouveau carrousel'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('"Nouvelle playlist" creates it and opens the editor', (tester) async {
    await h.pump(tester);
    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    await h.tapAndSettle(tester, find.text('Nouvelle playlist'));
    await tester.enterText(find.byType(TextField), 'Neuve');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));

    final Playlist created = (await tester.runAsync(() => h.db.select(h.db.playlists).getSingle()))!;
    expect(created.title, 'Neuve');
    expect(find.text('EDITEUR ${created.id}'), findsOneWidget);
    await h.teardown(tester);
  });
}
