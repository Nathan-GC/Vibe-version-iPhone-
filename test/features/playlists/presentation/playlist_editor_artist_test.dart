import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/discovery/presentation/artist_profile_screen.dart';

import '../../discovery/data/fake_itunes.dart';
import 'editor_harness.dart';

const String _reset = 'Remettre l\'ordre chronologique';

void main() {
  final EditorHarness h = EditorHarness();

  setUp(h.open);
  tearDown(h.close);

  /// Deux titres de Queen, dans la playlist d'artiste « q ».
  Future<void> seed({bool manualOrder = false, List<String> ids = const ['new', 'old']}) async {
    await h.track('old', 'Killer Queen', artist: 'Queen', releaseDate: '1974-10-11');
    await h.track('new', 'Innuendo', artist: 'Queen', releaseDate: '1991-02-05');
    await h.playlist('q', 'Queen', artistKey: 'queen', manualOrder: manualOrder);
    await h.fill('q', ids);
  }

  testWidgets('an artist playlist is synced on opening and has its two pages', (tester) async {
    await tester.runAsync(() => seed(ids: ['new']));
    await h.pump(tester, playlistId: 'q');

    expect(find.widgetWithText(Tab, 'Titres'), findsOneWidget);
    expect(find.widgetWithText(Tab, 'Artiste'), findsOneWidget);
    expect(h.shown(tester), ['Killer Queen', 'Innuendo']);
    for (final String label in ['Renommer', 'Supprimer', 'Ajouter par artiste', _reset, 'Renommage rapide']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    for (final String label in ['Vibe', 'Changer l\'image', 'Exporter', 'Réorganiser']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }

    await h.longPress(tester, h.row('Innuendo'));
    expect(find.text('Retirer de cette playlist'), findsNothing);
    expect(find.text('Masquer dans cette playlist'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('nothing goes online before the Artiste page is opened', (tester) async {
    await tester.runAsync(() => seed());
    h.itunes.search = itunesBody([('Queen', 'Under Pressure', '1981-10-26')]);
    await h.pump(tester, playlistId: 'q');
    expect(h.itunes.requests, isEmpty);
    expect(find.byType(ArtistProfileView), findsNothing);

    await h.tap(tester, find.widgetWithText(Tab, 'Artiste'));

    expect(find.byType(ArtistProfileView), findsOneWidget);
    expect(h.itunes.requests, isNotEmpty);
    expect(find.text('Titres les plus connus'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('dates are fetched in the background on opening when automatic enrichment is on', (tester) async {
    h.open(autoEnrich: true);
    await tester.runAsync(() async {
      await h.track('a', 'Bohemian Rhapsody', artist: 'Queen');
      await h.track('b', 'Innuendo', artist: 'Queen', releaseDate: '1991-02-05');
      await h.playlist('q', 'Queen', artistKey: 'queen');
    });
    h.itunes.search = itunesBody([('Queen', 'Bohemian Rhapsody', '1975-10-31')]);

    await h.pump(tester, playlistId: 'q');

    expect(h.itunes.requests, hasLength(1));
    expect(h.shown(tester), ['Bohemian Rhapsody', 'Innuendo']);
    expect(find.byType(ArtistProfileView), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('resetting the order offline sorts with the known dates and says so', (tester) async {
    await tester.runAsync(() => seed(manualOrder: true));
    h.itunes.failSearch = true;
    await h.pump(tester, playlistId: 'q');
    expect(h.shown(tester), ['Innuendo', 'Killer Queen']);

    await h.tap(tester, find.text(_reset));

    expect(h.shown(tester), ['Killer Queen', 'Innuendo']);
    expect(find.text('Hors ligne : ordre établi avec les dates déjà connues.'), findsOneWidget);
    expect(find.text(_reset), findsNothing);
    expect(await h.order(tester, 'q'), ['old', 'new']);
    await h.teardown(tester);
  });

  testWidgets('resetting over an unsaved order asks before losing it', (tester) async {
    await tester.runAsync(() => seed(manualOrder: true, ids: ['old', 'new']));
    await h.pump(tester, playlistId: 'q');
    await h.drag(tester, 'Innuendo', -1);

    await h.tap(tester, find.text(_reset));
    await h.tap(tester, find.text('Annuler'));
    expect(h.shown(tester), ['Innuendo', 'Killer Queen']);

    await h.tap(tester, find.text(_reset));
    await h.tap(tester, find.descendant(of: find.byType(AlertDialog), matching: find.text('Remettre')));

    expect(h.shown(tester), ['Killer Queen', 'Innuendo']);
    final List<Playlist> playlists = (await tester.runAsync(() => h.db.select(h.db.playlists).get()))!;
    expect(playlists.single.manualOrder, isFalse);
    await h.teardown(tester);
  });

  testWidgets('saving a dragged order offers to reset it', (tester) async {
    await tester.runAsync(() => seed(ids: ['old', 'new']));
    await h.pump(tester, playlistId: 'q');
    expect(find.text(_reset), findsNothing);

    await h.drag(tester, 'Innuendo', -1);
    await h.tap(tester, find.widgetWithText(TextButton, 'Enregistrer'));

    expect(await h.order(tester, 'q'), ['new', 'old']);
    expect(find.text(_reset), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('both pages fit a 360 dp screen at 200%', (tester) async {
    await tester.runAsync(() => seed(manualOrder: true));
    h.itunes.search = itunesBody([('Queen', 'Un titre en ligne vraiment très long à afficher', '1981-10-26')]);
    await h.pump(tester, playlistId: 'q', size: const Size(360, 700), textScale: 2);
    expect(tester.takeException(), isNull);

    await h.tap(tester, find.widgetWithText(Tab, 'Artiste'));
    expect(tester.takeException(), isNull);
    await h.teardown(tester);
  });
}
