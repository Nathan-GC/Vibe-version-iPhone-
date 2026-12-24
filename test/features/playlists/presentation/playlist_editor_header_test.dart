import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/core/shared/widgets/state_message.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';
import 'package:playlist_app/features/playlists/presentation/editor/editor_header.dart';

import '../../../support/app_fonts.dart';
import 'editor_harness.dart';

const String _reset = 'Remettre l\'ordre chronologique';
const String _longName = 'Une playlist au nom vraiment très très long pour la route des vacances';

void main() {
  final EditorHarness h = EditorHarness();
  final ThemeData light = applyAccent(buildLightTheme(), kAccentColorChoices.first);
  final ThemeData dark = applyAccent(buildDarkTheme(), kAccentColorChoices.first);

  setUpAll(loadAppFonts);
  setUp(h.open);
  tearDown(h.close);

  Finder barText(String text) => find.descendant(of: find.byType(AppBar), matching: find.text(text));

  /// Le nom est-il montré dans la barre (et donc lu par TalkBack) ?
  bool inBar(WidgetTester tester, String name) {
    final Finder fade = find.ancestor(of: barText(name), matching: find.byType(AnimatedOpacity));
    return tester.widget<AnimatedOpacity>(fade.first).opacity == 1;
  }

  Finder headerName(String name) => find.descendant(of: find.byType(PlaylistEditorHeader), matching: find.text(name));

  Future<void> scroll(WidgetTester tester, double dy) async {
    await tester.drag(find.byType(CustomScrollView), Offset(0, dy), warnIfMissed: false);
    await h.settle(tester);
  }

  /// Puces de la ligne d'actions, de gauche à droite.
  List<String> chips(WidgetTester tester) => [
        for (final ActionChip chip in tester.widgetList<ActionChip>(find.byType(ActionChip))) (chip.label as Text).data!
      ];

  Future<void> artist({bool manualOrder = false}) async {
    for (int n = 1; n <= 30; n++) {
      await h.track('t$n', 'Track $n', artist: 'Queen');
    }
    await h.playlist('q', 'Queen', artistKey: 'queen', manualOrder: manualOrder);
    await h.fill('q', [for (int n = 1; n <= 30; n++) 't$n']);
  }

  testWidgets('the name is written once: in the header, then in the bar once the header is gone', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await tester.runAsync(() => h.ordinary(30));
    await h.pump(tester, size: const Size(412, 800), theme: light);

    expect(headerName('Ma playlist'), findsOneWidget);
    expect(inBar(tester, 'Ma playlist'), isFalse);
    expect(find.bySemanticsLabel('Ma playlist'), findsOneWidget);

    await scroll(tester, -600);
    expect(inBar(tester, 'Ma playlist'), isTrue);

    await scroll(tester, 2000);
    expect(inBar(tester, 'Ma playlist'), isFalse);
    expect(headerName('Ma playlist'), findsOneWidget);
    await h.teardown(tester);
    semantics.dispose();
  });

  testWidgets('the bar takes the name over as soon as it is out of view, actions still on screen', (tester) async {
    await tester.runAsync(() => h.ordinary(30));
    await h.pump(tester, size: const Size(412, 800), theme: light);

    await scroll(tester, -110);
    expect(find.widgetWithText(ActionChip, 'Vibe').hitTestable(), findsOneWidget);
    expect(headerName('Ma playlist').hitTestable(), findsNothing);
    expect(inBar(tester, 'Ma playlist'), isTrue);
    await h.teardown(tester);
  });

  testWidgets('a search hides the header: the bar names the playlist, until the search ends', (tester) async {
    await tester.runAsync(() => h.ordinary(20));
    await h.pump(tester, size: const Size(412, 800), theme: light);
    final Finder search = find.descendant(of: find.byType(ListSearchField), matching: find.byType(TextField));

    await tester.enterText(search, 'track');
    await h.settle(tester);
    expect(find.byType(PlaylistEditorHeader), findsNothing);
    expect(inBar(tester, 'Ma playlist'), isTrue);

    await tester.enterText(search, '');
    await h.settle(tester);
    expect(headerName('Ma playlist'), findsOneWidget);
    expect(inBar(tester, 'Ma playlist'), isFalse);
    await h.teardown(tester);
  });

  testWidgets('« Artiste » tab names the playlist in the bar, « Titres » leaves it to the header', (tester) async {
    await tester.runAsync(artist);
    await h.pump(tester, playlistId: 'q', size: const Size(412, 800), theme: light);
    expect(inBar(tester, 'Queen'), isFalse);

    await h.tap(tester, find.widgetWithText(Tab, 'Artiste'));
    expect(inBar(tester, 'Queen'), isTrue);

    await h.tap(tester, find.widgetWithText(Tab, 'Titres'));
    expect(headerName('Queen'), findsOneWidget);
    expect(inBar(tester, 'Queen'), isFalse);

    // Défilé, puis aller-retour : la barre suit ce que la liste montre au retour.
    await scroll(tester, -600);
    expect(inBar(tester, 'Queen'), isTrue);
    await h.tap(tester, find.widgetWithText(Tab, 'Artiste'));
    await h.tap(tester, find.widgetWithText(Tab, 'Titres'));
    final bool headerShown = headerName('Queen').hitTestable().evaluate().isNotEmpty;
    expect(inBar(tester, 'Queen'), !headerShown);
    await h.teardown(tester);
  });

  testWidgets('reorganising always says so in the bar', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester, theme: light);
    await h.tap(tester, find.text('Réorganiser'));
    expect(barText('Réorganisation'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('every action is there, in order, for each kind of playlist', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Ma playlist');
      await h.playlist(kLikedPlaylistId, 'Titres likés');
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
      await artist(manualOrder: true);
    });
    const String vibe = 'Vibe',
        reorder = 'Réorganiser',
        add = 'Ajouter par artiste',
        rename = 'Renommer',
        cover = 'Changer l\'image',
        export = 'Exporter';
    final Map<String, List<String>> expected = {
      'p': [vibe, reorder, add, rename, cover, export, 'Supprimer'],
      'q': [vibe, reorder, cover, export, _reset],
      kLikedPlaylistId: [vibe, reorder, add, cover, export],
      kAllImportedPlaylistId: [vibe, reorder, add, cover, export, 'Renommage rapide'],
    };
    for (final MapEntry<String, List<String>> playlist in expected.entries) {
      await h.pump(tester, playlistId: playlist.key, theme: light);
      expect(chips(tester), playlist.value, reason: playlist.key);
      for (final Element chip in find.byType(ActionChip).evaluate()) {
        expect(chip.size!.height, greaterThanOrEqualTo(48));
      }
      await h.teardown(tester);
    }
  });

  testWidgets('count and duration: hidden and missing titles are not timed', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(17, hidden: {'t17'});
      // 16 titres lisibles de 180 s, dont un porté à 1 h 05 au total.
      await (h.db.update(h.db.tracks)..where((t) => t.id.equals('t1')))
          .write(const TracksCompanion(durationSeconds: Value(3900 - 15 * 180)));
      await h.db.into(h.db.playlistMissingTracks).insert(PlaylistMissingTracksCompanion.insert(
          playlistId: 'p', title: 'Absent', artist: 'X', position: 17, sanitizedKey: 'a', matchKey: 'a'));
    });
    await h.pump(tester, theme: light);
    expect(find.text('16 titres · 1 h 05 · 1 masqué · 1 introuvable'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('a short playlist counts in minutes, an empty one has no duration', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(16);
      await h.playlist('v', 'Vide');
    });
    await h.pump(tester, theme: light);
    expect(find.text('16 titres · 48 min'), findsOneWidget);
    await h.teardown(tester);

    await h.pump(tester, playlistId: 'v', theme: light);
    expect(find.text('0 titre'), findsOneWidget);
    expect(find.byType(StateMessage), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('the header is under 240 dp at 412 dp, so titles start high', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', _longName);
      await h.track('t1', 'Track 1');
      await h.fill('p', ['t1']);
    });
    await h.pump(tester, size: const Size(412, 915), theme: light);
    expect(tester.getSize(find.byType(PlaylistEditorHeader)).height, lessThan(240));
    await h.teardown(tester);
  });

  // Une ligne qui défile cache des actions : le bord doit en couper une, jamais
  // tomber pile sur la fin d'une puce ou dans un espace.
  testWidgets('when actions overflow, the screen edge cuts through a chip', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Ma playlist');
      await h.playlist(kLikedPlaylistId, 'Titres likés');
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
      await artist(manualOrder: true);
      await h.playlist('r', 'Muse', artistKey: 'muse');
      await h.track('m', 'Uprising', artist: 'Muse');
      await h.fill('r', ['m']);
      await h.fill('p', ['m']);
      await h.fill(kLikedPlaylistId, ['m']);
      await h.fill(kAllImportedPlaylistId, ['m']);
    });
    final List<String> bad = [];
    for (final double width in [360, 412, 448]) {
      for (final String id in ['p', 'q', 'r', kLikedPlaylistId, kAllImportedPlaylistId]) {
        await h.pump(tester, playlistId: id, size: Size(width, 915), theme: light);
        final List<Rect> rects = [
          for (final Element chip in find.byType(ActionChip).evaluate()) tester.getRect(find.byWidget(chip.widget)),
        ];
        final bool overflows = rects.last.right > width;
        // Au moins 12 dp visibles et 12 dp cachés pour la puce coupée.
        if (overflows && !rects.any((r) => r.left + 12 <= width && r.right - 12 >= width)) {
          bad.add('$id à $width : ${[for (final Rect r in rects) '${r.left.round()}-${r.right.round()}']}');
        }
        await h.teardown(tester);
      }
    }
    expect(bad, isEmpty);
  });

  testWidgets('swiping the actions of an artist playlist does not change tab', (tester) async {
    await tester.runAsync(artist);
    await h.pump(tester, playlistId: 'q', size: const Size(360, 800), theme: light);

    final double before = tester.getTopLeft(find.text('Vibe')).dx;
    await tester.drag(find.text('Vibe'), const Offset(-100, 0), warnIfMissed: false);
    await h.settle(tester);
    expect(tester.getTopLeft(find.text('Vibe')).dx, lessThan(before));

    expect(headerName('Queen'), findsOneWidget);
    expect(inBar(tester, 'Queen'), isFalse);
    await h.teardown(tester);
  });

  testWidgets('long names fit at 100 % and 200 %, on both screens, light and dark', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', _longName);
      for (int n = 1; n <= 12; n++) {
        await h.track('t$n', 'Track $n');
      }
      await h.fill('p', [for (int n = 1; n <= 12; n++) 't$n'], hidden: {'t2'});
    });
    for (final ThemeData theme in [light, dark]) {
      for (final Size size in const [Size(360, 640), Size(412, 915)]) {
        for (final double textScale in [1, 2]) {
          await h.pump(tester, size: size, textScale: textScale, theme: theme);
          final Text name = tester.widget<Text>(headerName(_longName));
          expect(name.maxLines, textScale == 2 ? 3 : 2);
          await scroll(tester, -900);
          expect(tester.takeException(), isNull, reason: '$size x$textScale');
          await h.teardown(tester);
        }
      }
    }
  });
}
