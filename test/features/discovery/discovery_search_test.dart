import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/navigation/active_tab_provider.dart';
import 'package:playlist_app/core/shared/widgets/add_to_playlist_sheet.dart';
import 'package:playlist_app/core/shared/widgets/track_actions_sheet.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart' show kAllImportedPlaylistId;
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/discovery/data/search_providers.dart';
import 'package:playlist_app/features/discovery/presentation/discovery_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/app_fonts.dart';
import 'data/fake_itunes.dart';
import 'discovery_harness.dart';

void main() {
  final DiscoveryHarness h = DiscoveryHarness();

  setUpAll(loadAppFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    h.open();
  });
  tearDown(h.close);

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(DiscoveryScreen)));

  Future<void> search(WidgetTester tester, String query) async {
    container(tester).read(searchQueryProvider.notifier).set(query);
    for (int i = 0; i < 3; i++) {
      await h.settle(tester);
    }
  }

  /// « Tous les titres importés » : a, b, c dans cet ordre.
  Future<void> library({Set<String> hidden = const {}}) async {
    await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
    int position = 0;
    for (final String id in ['a', 'b', 'c']) {
      await h.track(id, ['Queen'], title: 'Chanson $id');
      await h.entry(kAllImportedPlaylistId, id, position++, hidden: hidden.contains(id));
    }
  }

  Future<void> tapResult(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    for (int i = 0; i < 10 && h.player.played.isEmpty; i++) {
      await h.settle(tester);
    }
  }

  /// Tape [text] dans le champ, sans valider : les suggestions s'affichent.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 400));
    for (int i = 0; i < 3; i++) {
      await h.settle(tester);
    }
  }

  testWidgets('typing: the suggestions are the rows of the results, and a tap on an owned title plays', (tester) async {
    await tester.runAsync(library);
    await h.pumpDiscovery(tester);
    await type(tester, 'queen');

    expect(find.widgetWithText(ListTile, 'Queen'), findsOneWidget);
    expect(find.widgetWithText(TrackRow, 'Chanson b'), findsOneWidget);
    await tapResult(tester, 'Chanson b');
    expect(h.player.queues.single.ids, ['a', 'b', 'c']);
    expect(h.player.queues.single.start, 1);
    expect(find.text('LECTEUR'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('typing: a tap on an online title finds it, even next to an owned one', (tester) async {
    h.itunes.search = itunesBody([('Queen', 'Flash', '1980-11-24')]);
    addTearDown(() => h.itunes.search = '{"results":[]}');
    await tester.runAsync(() => h.track('mine', ['Grandmaster'], title: 'Flash Light'));
    await h.pumpDiscovery(tester);
    await type(tester, 'fla');

    await tester.tap(find.widgetWithText(TrackRow, 'Flash'));
    for (int i = 0; i < 3; i++) {
      await h.settle(tester);
    }
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Flash Queen');
    expect(find.text('Titres trouvés en ligne'), findsOneWidget);
    expect(find.widgetWithText(TrackRow, 'Flash'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('typing: the first line searches what was typed, and typing again suggests again', (tester) async {
    await h.pumpDiscovery(tester);
    await type(tester, 'xyz');

    await tester.tap(find.text('Rechercher « xyz »'));
    await h.settle(tester);
    expect(container(tester).read(searchQueryProvider), 'xyz');
    expect(find.text('Aucun résultat'), findsOneWidget);

    await type(tester, 'xy');
    expect(find.text('Aucun résultat'), findsNothing);
    expect(find.text('Rechercher « xy »'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('typing: the keyboard does not come back once the actions of a title are closed', (tester) async {
    await tester.runAsync(library);
    await h.pumpDiscovery(tester);
    await type(tester, 'queen');

    await tester.longPress(find.text('Chanson b'));
    await h.settle(tester);
    expect(find.byType(TrackActionsSheet), findsOneWidget);
    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(find.byType(TrackActionsSheet), findsNothing);
    expect(find.text('Chanson b'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);

    await h.teardown(tester);
  });

  testWidgets('changing tab also puts the keyboard away', (tester) async {
    await h.pumpDiscovery(tester);
    await tester.showKeyboard(find.byType(TextField));
    expect(tester.testTextInput.isVisible, isTrue);

    container(tester).read(activeTabIndexProvider.notifier).set(1);
    await h.settle(tester);
    expect(tester.testTextInput.isVisible, isFalse);

    await h.teardown(tester);
  });

  testWidgets('sections in order: artists, playlists, tracks', (tester) async {
    await tester.runAsync(() async {
      await h.track('t', ['Nova'], title: 'Nova express');
      await h.playlist('p', 'Nova soir');
    });
    await h.pumpDiscovery(tester);
    await search(tester, 'nova');

    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    // « Nova » seul est aussi le sous-titre du titre trouvé.
    final double artist = tester.getTopLeft(find.widgetWithText(ListTile, 'Nova')).dy;
    expect(top('Artistes'), lessThan(artist));
    expect(artist, lessThan(top('Playlists')));
    expect(top('Playlists'), lessThan(top('Nova soir')));
    expect(top('Nova soir'), lessThan(top('Titres')));
    expect(top('Titres'), lessThan(top('Nova express')));

    await h.teardown(tester);
  });

  testWidgets('track result: standard row, add button and long press kept', (tester) async {
    await tester.runAsync(() => h.track('a', ['Queen'], title: 'Chanson a'));
    await h.pumpDiscovery(tester);
    await search(tester, 'chanson');

    expect(find.widgetWithText(TrackRow, 'Chanson a'), findsOneWidget);
    expect(find.text('Queen'), findsOneWidget);
    await h.tapAndSettle(tester, find.byTooltip('Ajouter à une playlist'));
    expect(find.byType(AddToPlaylistSheet), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await h.settle(tester);
    await tester.longPress(find.text('Chanson a'));
    await h.settle(tester);
    expect(find.byType(TrackActionsSheet), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('a change made from the actions of a track refreshes the results', (tester) async {
    await tester.runAsync(() => h.track('a', ['Queen'], title: 'Chanson a'));
    await h.pumpDiscovery(tester);
    await search(tester, 'chanson');
    await tester.longPress(find.text('Chanson a'));
    await h.settle(tester);

    await tester.runAsync(() => h.db.update(h.db.tracks).write(const TracksCompanion(title: Value('Chanson b'))));
    tester.widget<TrackActionsSheet>(find.byType(TrackActionsSheet)).onChanged!();
    await h.settle(tester);
    await h.settle(tester);
    expect(find.widgetWithText(TrackRow, 'Chanson b'), findsOneWidget);
    expect(find.widgetWithText(TrackRow, 'Chanson a'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('back from the editor, a playlist result shows its new name', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Nova soir'));
    await h.pumpDiscovery(tester);
    await search(tester, 'nova');
    await tester.longPress(find.text('Nova soir'));
    await h.settle(tester);

    await tester
        .runAsync(() => h.db.update(h.db.playlists).write(const PlaylistsCompanion(title: Value('Nova matin'))));
    Navigator.of(tester.element(find.text('EDITEUR p'))).pop();
    await h.settle(tester);
    await h.settle(tester);
    expect(find.text('Nova matin'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('nothing local and no answer online: a plain message, and « Réessayer » asks again', (tester) async {
    // iTunes simulé commun à tout le fichier : remis en état après.
    h.itunes.requests.clear();
    h.itunes.failSearch = true;
    final String answer = h.itunes.search;
    addTearDown(() => h.itunes
      ..failSearch = false
      ..search = answer);
    await h.pumpDiscovery(tester);
    await search(tester, 'introuvable');

    expect(find.text('Pas de réponse du catalogue en ligne.'), findsOneWidget);
    expect(find.textContaining('DioException'), findsNothing);
    expect(h.itunes.requests, hasLength(1), reason: 'ni reprise du client, ni reprise de Riverpod');

    h.itunes
      ..failSearch = false
      ..search = itunesBody([('Muse', 'Uprising', '2009-09-07')]);
    await tester.tap(find.text('Réessayer'));
    for (int i = 0; i < 3; i++) {
      await h.settle(tester);
    }

    expect(find.text('Uprising'), findsOneWidget);
    expect(find.text('Réessayer'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('nothing local: titles found online under their own heading', (tester) async {
    h.itunes.search = itunesBody([('Queen', 'Flash', '1980-11-24')]);
    addTearDown(() => h.itunes.search = '{"results":[]}');
    await h.pumpDiscovery(tester);
    await search(tester, 'flash');

    expect(find.text('Titres trouvés en ligne'), findsOneWidget);
    expect(find.widgetWithText(TrackRow, 'Flash'), findsOneWidget);
    expect(find.byTooltip('Ajouter à une playlist'), findsNothing);

    await h.teardown(tester);
  });

  for (final (String name, String title, int start) in [('first', 'Chanson a', 0), ('last', 'Chanson c', 2)]) {
    testWidgets('tap on the $name track plays all imported tracks from it', (tester) async {
      await tester.runAsync(library);
      await h.pumpDiscovery(tester);
      await search(tester, 'chanson');

      await tapResult(tester, title);
      expect(h.player.played, [kAllImportedPlaylistId]);
      expect(h.player.queues.single.ids, ['a', 'b', 'c']);
      expect(h.player.queues.single.start, start);
      expect(find.text('LECTEUR'), findsOneWidget);

      await h.teardown(tester);
    });
  }

  testWidgets('a hidden track is still played when tapped, ahead of the rest', (tester) async {
    await tester.runAsync(() => library(hidden: {'b'}));
    await h.pumpDiscovery(tester);
    await search(tester, 'chanson');

    await tapResult(tester, 'Chanson b');
    expect(h.player.queues.single.ids, ['b', 'a', 'c']);
    expect(h.player.queues.single.start, 0);

    await h.teardown(tester);
  });

  testWidgets('a track missing from all imported tracks is played first', (tester) async {
    await tester.runAsync(() async {
      await library();
      await h.track('z', ['Autre'], title: 'Orpheline');
    });
    await h.pumpDiscovery(tester);
    await search(tester, 'orpheline');

    await tapResult(tester, 'Orpheline');
    expect(h.player.queues.single.ids, ['z', 'a', 'b', 'c']);
    expect(h.player.queues.single.start, 0);

    await h.teardown(tester);
  });

  testWidgets('playlist result: cover, count, tap plays', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Nova soir', tracks: 2));
    await h.pumpDiscovery(tester);
    await search(tester, 'nova');

    expect(find.text('2 titres'), findsOneWidget);
    await tapResult(tester, 'Nova soir');
    expect(h.player.played, ['p']);

    await h.teardown(tester);
  });

  testWidgets('playlist result: long press opens the editor', (tester) async {
    await tester.runAsync(() => h.playlist('p', 'Nova soir', tracks: 1));
    await h.pumpDiscovery(tester);
    await search(tester, 'nova');

    await tester.longPress(find.text('Nova soir'));
    await h.settle(tester);
    expect(find.text('EDITEUR p'), findsOneWidget);

    await h.teardown(tester);
  });

  for (final bool long in [false, true]) {
    testWidgets('artist result: ${long ? 'long press' : 'tap'} opens the artist page', (tester) async {
      await tester.runAsync(() => h.track('t', ['AC/DC'], title: 'x'));
      await h.pumpDiscovery(tester);
      await search(tester, 'ac/');

      final Finder artist = find.widgetWithText(ListTile, 'AC/DC');
      long ? await tester.longPress(artist) : await tester.tap(artist);
      await h.settle(tester);
      expect(find.text('FICHE AC/DC'), findsOneWidget);

      await h.teardown(tester);
    });
  }

  testWidgets('search is cleared when the active tab changes', (tester) async {
    await tester.runAsync(library);
    await h.pumpDiscovery(tester);
    await tester.enterText(find.byType(TextField), 'chanson');
    await search(tester, 'chanson');
    expect(find.byType(TrackRow), findsNWidgets(3));

    container(tester).read(activeTabIndexProvider.notifier).set(1);
    await h.settle(tester);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(container(tester).read(searchQueryProvider), isEmpty);
    expect(find.byType(TrackRow), findsNothing);
    expect(find.text('Range tes artistes'), findsOneWidget);

    await h.teardown(tester);
  });

  Finder field() => find.byType(TextField);
  String typed(WidgetTester tester) => tester.widget<TextField>(field()).controller!.text;

  testWidgets('the cross empties the field, brings the carousels back and keeps the keyboard', (tester) async {
    await tester.runAsync(library);
    await h.pumpDiscovery(tester);
    expect(find.byTooltip('Effacer'), findsNothing);

    await tester.showKeyboard(field());
    await type(tester, 'chanson');
    await search(tester, 'chanson');
    await tester.showKeyboard(field());
    await h.tapAndSettle(tester, find.byTooltip('Effacer'));

    expect(typed(tester), isEmpty);
    expect(container(tester).read(searchQueryProvider), isEmpty);
    expect(find.text('Range tes artistes'), findsOneWidget);
    expect(find.byTooltip('Effacer'), findsNothing);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);

    await h.teardown(tester);
  });

  testWidgets('the search field is a 48 dp pill, level with the two buttons', (tester) async {
    await h.pumpDiscovery(tester, size: const Size(360, 640), theme: buildLightTheme());
    final Finder box = find.descendant(of: field(), matching: find.byType(InputDecorator));
    expect(tester.getSize(box).height, 48);
    final double middle = tester.getCenter(find.byTooltip('Paramètres')).dy;
    expect(tester.getCenter(box).dy, moreOrLessEquals(middle, epsilon: 1));
    expect(tester.getCenter(find.byType(EditableText)).dy, moreOrLessEquals(middle, epsilon: 2));
    expect(find.byTooltip('Importer / Exporter'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('the bar fits on both screens at 100 % and 200 %, light and dark', (tester) async {
    for (final ThemeData theme in [buildLightTheme(), buildDarkTheme()]) {
      for (final Size size in const [Size(360, 640), Size(412, 915)]) {
        for (final double textScale in [1, 2]) {
          await h.pumpDiscovery(tester, size: size, textScale: textScale, theme: theme);
          await type(tester, 'un titre vraiment très long à chercher');
          expect(tester.takeException(), isNull, reason: '$size x$textScale');
          final Finder box = find.descendant(of: field(), matching: find.byType(InputDecorator));
          expect(tester.getSize(box).height, lessThanOrEqualTo(tester.getSize(find.byType(AppBar)).height));
          await h.teardown(tester);
        }
      }
    }
  });

  testWidgets('results do not overflow at 200 % on a 360 dp screen', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Une playlist au nom vraiment très très long nova', tracks: 1);
      await h.track('t', ['Nova et un nom d\'artiste interminable'], title: 'Nova, un titre très très long');
    });
    await h.pumpDiscovery(tester, size: const Size(360, 780), textScale: 2);
    await search(tester, 'nova');

    expect(find.byType(TrackRow), findsWidgets);
    expect(tester.takeException(), isNull);

    await h.teardown(tester);
  });
}
