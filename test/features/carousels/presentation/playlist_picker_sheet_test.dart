import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/state_message.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';
import 'carousel_harness.dart';

const String mine = kMyPlaylistsCarouselId;

void main() {
  late SpaceHarness h;

  setUp(() => h = SpaceHarness()..open());
  tearDown(() => h.close());

  Finder row(String title) => find.widgetWithText(CheckboxListTile, title);
  CheckboxListTile tile(WidgetTester tester, String title) => tester.widget<CheckboxListTile>(row(title));

  Future<void> openSheet(WidgetTester tester, String carousel) =>
      h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel $carousel'));

  testWidgets('check adds, uncheck removes, the sheet stays open', (tester) async {
    await h.playlist('a', 'Alpha', tracks: 2);
    await h.playlist('b', 'Bravo');
    await h.carousel('c', 'Route');
    await h.pump(tester);
    await openSheet(tester, 'Route');

    expect(tile(tester, 'Alpha').value, isFalse);
    expect(find.descendant(of: row('Alpha'), matching: find.text('2 titres')), findsOneWidget);

    await h.tapAndSettle(tester, row('Alpha'));
    await h.tapAndSettle(tester, row('Bravo'));
    expect(await h.itemsOf(tester, 'c'), ['a', 'b']);
    expect(tile(tester, 'Alpha').value, isTrue);

    await h.tapAndSettle(tester, row('Alpha'));
    expect(await h.itemsOf(tester, 'c'), ['b']);
    expect(tile(tester, 'Alpha').value, isFalse);
    await h.teardown(tester);
  });

  testWidgets('"Mes playlists": everything filed there only is checked and locked', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.playlist('b', 'Bravo');
    await h.carousel('c', 'Route', playlists: ['b']);
    await h.pump(tester);
    await h.tapAndSettle(tester, find.byTooltip('Modifier le carrousel Mes playlists'));
    await openSheet(tester, 'Mes playlists');

    expect(tile(tester, 'Alpha').value, isTrue);
    expect(tile(tester, 'Alpha').onChanged, isNull);
    expect(find.descendant(of: row('Alpha'), matching: find.textContaining('Toujours rangée ici')), findsOneWidget);
    expect(tile(tester, 'Bravo').value, isFalse);
    expect(tile(tester, 'Bravo').onChanged, isNotNull);

    await h.tapAndSettle(tester, row('Bravo'));
    expect(await h.itemsOf(tester, mine), contains('b'));
    expect(tile(tester, 'Bravo').value, isTrue);
    await h.teardown(tester);
  });

  testWidgets('"Nouvelle playlist" creates an OLED playlist and files it without closing', (tester) async {
    await h.carousel('c', 'Route');
    await h.pump(tester);
    await openSheet(tester, 'Route');

    await h.tapAndSettle(tester, find.widgetWithText(ListTile, 'Nouvelle playlist'));
    await tester.enterText(find.byType(TextField), 'Neuve');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));

    expect(tile(tester, 'Neuve').value, isTrue);
    final Playlist created = (await tester.runAsync(() => h.db.select(h.db.playlists).getSingle()))!;
    expect(created.vibeStyle.name, 'newOled');
    expect(await h.itemsOf(tester, 'c'), [created.id]);
    await h.teardown(tester);
  });

  testWidgets('search appears from 12 playlists on and filters', (tester) async {
    for (int i = 0; i < 11; i++) {
      await h.playlist('p$i', 'Liste $i');
    }
    await h.carousel('c', 'Route');
    await h.pump(tester);
    await openSheet(tester, 'Route');
    expect(find.byType(TextField), findsNothing);

    await tester.runAsync(() => h.playlist('z', 'Énergie'));
    await h.settle(tester);
    await tester.enterText(find.byType(TextField), 'energie');
    await h.settle(tester);
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(row('Énergie'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'xyz');
    await h.settle(tester);
    expect(find.widgetWithText(StateMessage, 'Aucune playlist ne correspond.'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('Android back closes the sheet and keeps the edit mode', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.pump(tester);
    await h.tapAndSettle(tester, find.byTooltip('Modifier le carrousel Mes playlists'));
    await openSheet(tester, 'Mes playlists');

    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('Terminé'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('200 % text on a 360 dp screen: no overflow', (tester) async {
    for (int i = 0; i < 13; i++) {
      await h.playlist('p$i', 'Une playlist au titre interminable $i');
    }
    await h.carousel('c', 'Un carrousel au nom vraiment très long');
    await h.pump(tester, size: const Size(360, 740), textScale: 2);
    // En grand texte, les tuiles d'Espace repoussent le second carrousel hors de la page.
    await tester.scrollUntilVisible(
      find.bySemanticsLabel('Ajouter au carrousel Un carrousel au nom vraiment très long'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await openSheet(tester, 'Un carrousel au nom vraiment très long');
    expect(tester.takeException(), isNull);
    await h.teardown(tester);
  });

  testWidgets('long list: the thumb reaches the last one, checkbox clear, a search goes back to the top',
      (tester) async {
    for (int i = 0; i < 30; i++) {
      await h.playlist('p$i', 'Liste $i');
    }
    await h.carousel('c', 'Route');
    await h.pump(tester, size: const Size(412, 800));
    await openSheet(tester, 'Route');

    expect(row('Liste 29'), findsNothing);
    await dragThumbToBottom(tester);
    await h.settle(tester);
    expect(row('Liste 29'), findsOneWidget);
    expectClearOfThumb(tester, find.byType(Checkbox).last);

    await tester.enterText(find.byType(TextField), 'liste');
    await h.settle(tester);
    expect(find.text('Nouvelle playlist'), findsOneWidget);
    await h.teardown(tester);
  });
}
