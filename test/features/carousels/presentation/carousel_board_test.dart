import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:playlist_app/features/carousels/presentation/carousel_board.dart';
import 'package:playlist_app/core/shared/widgets/playlist_card.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

import 'carousel_harness.dart';

const String mine = kMyPlaylistsCarouselId;

void main() {
  late SpaceHarness h;

  setUp(() => h = SpaceHarness()..open());
  tearDown(() => h.close());

  Finder block(String id) => find.byKey(ValueKey('carousel-$id'));
  Finder inBlock(String id, Finder matching) => find.descendant(of: block(id), matching: matching);
  Finder card(String id, String title) =>
      inBlock(id, find.descendant(of: find.byType(PlaylistCard), matching: find.text(title)));
  Finder gear(String title) => find.byTooltip('Modifier le carrousel $title');
  Finder addTile(String title) => find.bySemanticsLabel('Ajouter au carrousel $title');
  bool enabled(WidgetTester tester, String tooltip) =>
      tester
          .widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)))
          .onPressed !=
      null;

  testWidgets('a header comes before the carousels, even when there is none', (tester) async {
    await h.pump(
      tester,
      screen: CarouselBoard(
        kind: CarouselKind.artists,
        header: const Text('EN-TÊTE'),
        entriesOf: (ref, id, {required editing}) => const AsyncValue.data([]),
        onAdd: (context, carousel) async {},
        createHint: '',
        emptyState: const Text('VIDE'),
      ),
    );
    expect(tester.getTopLeft(find.text('EN-TÊTE')).dy, lessThan(tester.getTopLeft(find.text('VIDE')).dy));
    await h.teardown(tester);
  });

  testWidgets('tap plays the playlist, long press opens the editor', (tester) async {
    await h.playlist('a', 'Alpha', tracks: 2);
    await h.pump(tester);

    await h.tapAndSettle(tester, card(mine, 'Alpha'));
    expect(h.player.played, ['a']);
    expect(find.text('LECTEUR'), findsOneWidget);
    await h.teardown(tester);

    await h.pump(tester);
    await tester.longPress(card(mine, 'Alpha'));
    await h.settle(tester);
    expect(find.text('EDITEUR a'), findsOneWidget);
    expect(h.player.played, isEmpty);
    await h.teardown(tester);
  });

  testWidgets('gear opens a single carousel at a time, "Terminé" closes it', (tester) async {
    await h.playlist('a', 'Alpha', tracks: 1);
    await h.carousel('c', 'Route', playlists: ['a']);
    await h.pump(tester);
    expect(find.text('Terminé'), findsNothing);

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(inBlock(mine, find.text('Terminé')), findsOneWidget);

    await h.tapAndSettle(tester, gear('Route'));
    expect(find.text('Terminé'), findsOneWidget);
    expect(inBlock('c', find.text('Terminé')), findsOneWidget);

    // En modification, un appui ne lance rien.
    await h.tapAndSettle(tester, card('c', 'Alpha'));
    expect(h.player.played, isEmpty);

    await h.tapAndSettle(tester, find.text('Terminé'));
    expect(find.text('Terminé'), findsNothing);
    expect(gear('Route'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('Android back ends the edit mode without reaching the tab shell', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.pump(tester);
    await h.tapAndSettle(tester, gear('Mes playlists'));

    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(find.text('Terminé'), findsNothing);
    expect(h.shellPops, 0);

    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(h.shellPops, 1);
    await h.teardown(tester);
  });

  testWidgets('"+" shows only while editing or when the carousel is empty', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.carousel('c', 'Vide');
    await h.pump(tester);

    expect(addTile('Mes playlists'), findsNothing);
    expect(addTile('Vide'), findsOneWidget);

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(addTile('Mes playlists'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('rename: the button stays inactive while the name is empty', (tester) async {
    await h.pump(tester);
    await h.tapAndSettle(tester, gear('Mes playlists'));
    await h.tapAndSettle(tester, find.byTooltip('Renommer le carrousel'));

    await tester.enterText(find.byType(TextField), '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enregistrer')).onPressed, isNull);

    await tester.enterText(find.byType(TextField), 'Favoris');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(await h.carouselTitles(tester), ['Favoris']);
    expect(find.text('Favoris'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('move up and down, inactive at both ends', (tester) async {
    await h.carousel('c', 'Route');
    await h.pump(tester);

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(enabled(tester, 'Monter le carrousel'), isFalse);
    await h.tapAndSettle(tester, find.byTooltip('Descendre le carrousel'));
    expect(await h.carouselTitles(tester), ['Route', 'Mes playlists']);
    expect(enabled(tester, 'Descendre le carrousel'), isFalse);
    expect(tester.getTopLeft(block('c')).dy, lessThan(tester.getTopLeft(block(mine)).dy));

    await h.tapAndSettle(tester, find.byTooltip('Monter le carrousel'));
    expect(await h.carouselTitles(tester), ['Mes playlists', 'Route']);
    await h.teardown(tester);
  });

  testWidgets('a carousel moved up or down stays on screen', (tester) async {
    for (int i = 1; i <= 4; i++) {
      await h.carousel('c$i', 'Route $i', position: i);
    }
    await h.pump(tester, size: const Size(412, 700));
    await h.tapAndSettle(tester, gear('Mes playlists'));

    for (int i = 0; i < 3; i++) {
      await tester.tap(find.byTooltip('Descendre le carrousel'));
      await h.settle(tester);
      expect(find.byTooltip('Descendre le carrousel').hitTestable(), findsOneWidget, reason: 'move ${i + 1}');
    }
    expect((await h.carouselTitles(tester)).indexOf('Mes playlists'), 3);
    await h.teardown(tester);
  });

  testWidgets('cards run to the edge of the screen, and do not shift when editing starts', (tester) async {
    for (final String id in ['a', 'b', 'c', 'd']) {
      await h.playlist(id, id.toUpperCase());
    }
    await h.pump(tester);
    final Finder row = inBlock(mine, find.byType(Scrollable));
    final double left = tester.getTopLeft(card(mine, 'A')).dx;
    expect(tester.getRect(row), isA<Rect>().having((r) => (r.left, r.right), 'bords', (0, 412)));

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(tester.getTopLeft(card(mine, 'A')).dx, left);
    await h.teardown(tester);
  });

  testWidgets('delete asks first, keeps the playlists, which return to "Mes playlists"', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.carousel('c', 'Route', playlists: ['a']);
    await h.pump(tester);
    expect(card(mine, 'Alpha'), findsNothing);

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(find.byTooltip('Supprimer le carrousel'), findsNothing);

    await h.tapAndSettle(tester, gear('Route'));
    await h.tapAndSettle(tester, find.byTooltip('Supprimer le carrousel'));
    expect(find.textContaining('Tes playlists ne sont pas supprimées'), findsOneWidget);
    await h.tapAndSettle(tester, find.text('Annuler'));
    expect(block('c'), findsOneWidget);

    await h.tapAndSettle(tester, find.byTooltip('Supprimer le carrousel'));
    await h.tapAndSettle(tester, find.widgetWithText(TextButton, 'Supprimer'));
    expect(block('c'), findsNothing);
    expect(card(mine, 'Alpha'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('dragging a card while editing saves the order and keeps the card in place', (tester) async {
    for (final String id in ['a', 'b', 'c']) {
      await h.playlist(id, id.toUpperCase());
    }
    await h.pump(tester, size: const Size(800, 1600));
    await h.tapAndSettle(tester, gear('Mes playlists'));

    final TestGesture gesture = await tester.startGesture(tester.getCenter(card(mine, 'A')));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    for (int i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    // Avant que la base ait répondu : la carte est déjà à sa nouvelle place.
    expect(tester.getCenter(card(mine, 'A')).dx, greaterThan(tester.getCenter(card(mine, 'B')).dx));

    await h.settle(tester);
    final List<String> saved = await h.itemsOf(tester, mine);
    expect(saved, hasLength(3));
    expect(saved.indexOf('a'), greaterThan(saved.indexOf('b')));
    expect(find.textContaining('EDITEUR'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('cross: in "Mes playlists" only for a playlist also filed elsewhere', (tester) async {
    await h.playlist('a', 'Alpha');
    await h.playlist('b', 'Bravo');
    await h.carousel('c', 'Route', playlists: ['b']);
    await h.db
        .into(h.db.carouselItems)
        .insert(CarouselItemsCompanion.insert(carouselId: mine, playlistId: 'b', position: 0));
    await h.pump(tester);
    expect(find.byTooltip('Retirer Bravo du carrousel'), findsNothing);

    await h.tapAndSettle(tester, gear('Mes playlists'));
    expect(find.byTooltip('Retirer Alpha du carrousel'), findsNothing);
    expect(tester.getSize(find.byTooltip('Retirer Bravo du carrousel')).shortestSide, greaterThanOrEqualTo(48));
    await h.tapAndSettle(tester, find.byTooltip('Retirer Bravo du carrousel'));
    expect(card(mine, 'Bravo'), findsNothing);
    expect(card('c', 'Bravo'), findsOneWidget);

    // Ailleurs que « Mes playlists », la croix est toujours là.
    await h.tapAndSettle(tester, gear('Route'));
    await h.tapAndSettle(tester, find.byTooltip('Retirer Bravo du carrousel'));
    expect(card(mine, 'Bravo'), findsOneWidget);
    expect(await h.itemsOf(tester, 'c'), isEmpty);
    await h.teardown(tester);
  });

  testWidgets('create a carousel: it opens in edit mode and is scrolled into view', (tester) async {
    for (int i = 1; i <= 3; i++) {
      await h.carousel('c$i', 'Route $i', position: i);
    }
    await h.pump(tester, size: const Size(412, 800));

    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    await h.tapAndSettle(tester, find.text('Nouveau carrousel'));
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Créer')).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'Soirée');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));
    await h.settle(tester);

    expect((await h.carouselTitles(tester)).last, 'Soirée');
    expect(find.text('Terminé').hitTestable(), findsOneWidget);
    expect(find.text('Soirée').hitTestable(), findsOneWidget);
    await h.teardown(tester);
  });

  Future<void> twelveCarousels() async {
    for (final String id in ['a', 'b', 'c', 'd', 'e', 'f']) {
      await h.playlist(id, id.toUpperCase());
    }
    for (int i = 1; i <= 12; i++) {
      await h.carousel('c$i', 'Route $i', position: i, playlists: ['a', 'b', 'c', 'd', 'e', 'f']);
    }
  }

  Finder built(String id) => find.byKey(ValueKey('carousel-$id'), skipOffstage: false);
  Finder board() => find.byType(Scrollable).first;

  testWidgets('only the carousels near the screen are built, all of them while editing', (tester) async {
    await twelveCarousels();
    await h.pump(tester, size: const Size(412, 800));
    expect(built('c1'), findsOneWidget);
    expect(built('c12'), findsNothing);

    await h.tapAndSettle(tester, gear('Route 1'));
    expect(built('c12'), findsOneWidget);

    await h.tapAndSettle(tester, find.text('Terminé'));
    expect(built('c12'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('a row keeps its position after leaving the screen', (tester) async {
    await twelveCarousels();
    await h.pump(tester, size: const Size(412, 800));
    final Finder row = inBlock('c1', find.byType(Scrollable));
    double offset() => tester.state<ScrollableState>(row).position.pixels;

    await tester.drag(row, const Offset(-300, 0));
    await h.settle(tester);
    final double left = offset();
    expect(left, greaterThan(0));

    await tester.scrollUntilVisible(block('c12'), 400, scrollable: board());
    await h.settle(tester);
    expect(built('c1'), findsNothing);
    await tester.scrollUntilVisible(block('c1'), -400, scrollable: board());
    await h.settle(tester);

    expect(offset(), left);
    await h.teardown(tester);
  });

  testWidgets('a carousel created far below the screen is reached', (tester) async {
    await twelveCarousels();
    await h.pump(tester, size: const Size(412, 800));

    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    await h.tapAndSettle(tester, find.text('Nouveau carrousel'));
    await tester.enterText(find.byType(TextField), 'Soirée');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));
    await h.settle(tester);

    expect(find.text('Soirée').hitTestable(), findsOneWidget);
    expect(find.text('Terminé').hitTestable(), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('a carousel moved down a long way stays on screen', (tester) async {
    await twelveCarousels();
    await h.pump(tester, size: const Size(412, 700));
    await h.tapAndSettle(tester, gear('Mes playlists'));

    for (int i = 0; i < 6; i++) {
      await tester.tap(find.byTooltip('Descendre le carrousel'));
      await h.settle(tester);
      expect(find.byTooltip('Descendre le carrousel').hitTestable(), findsOneWidget, reason: 'move ${i + 1}');
    }
    expect((await h.carouselTitles(tester)).indexOf('Mes playlists'), 6);
    await h.teardown(tester);
  });

  testWidgets('the button at the bottom also creates a carousel', (tester) async {
    await h.pump(tester);
    await h.tapAndSettle(tester, find.text('Créer un carrousel'));
    await tester.enterText(find.byType(TextField), 'Calme');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));
    expect((await h.carouselTitles(tester)).last, 'Calme');
    expect(find.text('Terminé'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('no author nor version anywhere, no old list', (tester) async {
    await h.playlist('a', 'Alpha', tracks: 1, manifestId: 'm', creator: 'zoe');
    await h.pump(tester);
    expect(find.textContaining('zoe'), findsNothing);
    expect(find.textContaining('Par '), findsNothing);
    expect(find.textContaining('v1'), findsNothing);
    expect(find.byType(ListTile), findsNothing);
    // La tuile « Bibliothèque » compte aussi : on regarde la carte.
    expect(find.descendant(of: find.byType(PlaylistCard), matching: find.text('1 titre')), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('200 % text on a 360 dp screen: no overflow, normal and editing', (tester) async {
    await h.playlist('a', 'Une playlist au titre interminable', tracks: 12);
    await h.playlist('b', 'Bravo');
    await h.carousel('c', 'Un carrousel au nom vraiment très long pour la route', playlists: ['a']);
    await h.pump(tester, size: const Size(360, 2000), textScale: 2);
    expect(tester.takeException(), isNull);

    await h.tapAndSettle(tester, gear('Un carrousel au nom vraiment très long pour la route'));
    expect(tester.takeException(), isNull);
    expect(find.text('Terminé').hitTestable(), findsOneWidget);
    await h.teardown(tester);
  });
}
