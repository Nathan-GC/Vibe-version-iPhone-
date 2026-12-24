import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/core/shared/widgets/mini_player.dart';
import 'package:playlist_app/core/shared/widgets/track_actions_sheet.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_track_repository.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_editor_screen.dart';
import 'package:playlist_app/features/player/widgets/waveform_indicator.dart';

import '../../../core/shared/widgets/track_fixture.dart';
import 'editor_harness.dart';

const String _masquer = 'Masquer dans cette playlist';

void main() {
  final EditorHarness h = EditorHarness();

  setUp(h.open);
  tearDown(h.close);

  bool canSave(WidgetTester tester) =>
      tester.widget<TextButton>(find.widgetWithText(TextButton, 'Enregistrer')).onPressed != null;

  Finder inDialog(String text) => find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  testWidgets('a tap plays from that title in the displayed, unsaved order and stays on the page', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(4, hidden: {'t2'});
      await h.db.into(h.db.playlistMissingTracks).insert(PlaylistMissingTracksCompanion.insert(
          playlistId: 'p', title: 'Absent', artist: 'X', position: 4, sanitizedKey: 'absent', matchKey: 'absent'));
    });
    await h.pump(tester);
    expect(canSave(tester), isFalse);

    await h.drag(tester, 'Track 4', -2);
    expect(h.shown(tester), ['Track 4', 'Track 1', 'Track 3', 'Absent', 'Track 2']);
    expect(canSave(tester), isTrue);

    await h.tap(tester, h.row('Track 1'));

    expect(h.player.played.single.playlistId, 'p');
    expect(h.player.played.single.ids, ['t4', 't1', 't3']);
    expect(h.player.played.single.startIndex, 1);
    expect(find.byType(PlaylistEditorScreen), findsOneWidget);
    expect(await h.order(tester), ['t1', 't2', 't3', 't4'], reason: 'jouer n\'enregistre rien');
    await h.teardown(tester);
  });

  testWidgets('search covers the album from 12 titles on, and a tap plays the whole playlist', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(12);
      await (h.db.update(h.db.tracks)..where((t) => t.id.equals('t7')))
          .write(const TracksCompanion(album: Value('Discovery')));
    });
    await h.pump(tester);

    await tester.enterText(find.byType(TextField), 'discov');
    await h.settle(tester);
    expect(h.shown(tester), ['Track 7']);
    expect(find.byIcon(Icons.drag_handle), findsNothing);

    await h.tap(tester, h.row('Track 7'));

    expect(h.player.played.single.ids, [for (int n = 1; n <= 12; n++) 't$n']);
    expect(h.player.played.single.startIndex, 6);
    await h.teardown(tester);
  });

  testWidgets('a search folds the header away and shows its results from the first one', (tester) async {
    await tester.runAsync(() => h.ordinary(40));
    await h.pump(tester, size: const Size(412, 800));
    // Clavier ouvert.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await h.settle(tester);
    final double header = tester.getTopLeft(find.byType(ListSearchField)).dy;
    // Défilé jusqu'à mettre le champ en haut : il doit rester visible.
    await tester.drag(find.byType(CustomScrollView), Offset(0, -(header - 60)));
    await h.settle(tester);

    await tester.enterText(find.byType(TextField), 'track');
    await h.settle(tester);
    expect(find.text('Changer l\'image'), findsNothing);
    expect(find.byType(ListSearchField).hitTestable(), findsOneWidget);
    expect(h.row('Track 1').hitTestable(), findsOneWidget);

    await tester.enterText(find.byType(TextField), '');
    await h.settle(tester);
    expect(find.text('Changer l\'image', skipOffstage: false), findsOneWidget);
    expect(find.byType(ListSearchField).hitTestable(), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('no search field under 12 titles', (tester) async {
    await tester.runAsync(() => h.ordinary(11));
    await h.pump(tester);
    expect(find.byType(ListSearchField), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('hiding saves at once and leaves the queue; showing again puts the title back in place', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    h.player.show(const PlayerSnapshot(status: PlaybackStatus.paused, currentPlaylistId: 'p'));

    await h.longPress(tester, h.row('Track 2'));
    await h.tap(tester, find.text(_masquer));

    expect((await h.rows(tester)).map((r) => r.hidden), [false, true, false]);
    expect(find.text('Titres masqués (1)'), findsOneWidget);
    expect(h.shown(tester), ['Track 1', 'Track 3', 'Track 2']);
    expect(find.text('2 titres · 6 min · 1 masqué'), findsOneWidget);
    expect(h.player.removed, [
      {'t2'}
    ]);
    expect(canSave(tester), isFalse);

    await h.tap(tester, find.byTooltip('Réafficher'));

    expect((await h.rows(tester)).map((r) => r.hidden), [false, false, false]);
    expect(h.shown(tester), ['Track 1', 'Track 2', 'Track 3']);
    expect(find.textContaining('Titres masqués'), findsNothing);
    expect(canSave(tester), isFalse);
    await h.teardown(tester);
  });

  testWidgets('a hidden title keeps the sheet and can be shown again from it', (tester) async {
    await tester.runAsync(() => h.ordinary(2, hidden: {'t2'}));
    await h.pump(tester);

    await h.longPress(tester, h.row('Track 2'));
    expect(find.text(_masquer), findsNothing);
    await h.tap(tester, find.widgetWithText(ListTile, 'Réafficher'));

    expect((await h.rows(tester)).map((r) => r.hidden), [false, false]);
    await h.teardown(tester);
  });

  testWidgets('hiding leaves the queue alone for the playing title and for another playlist', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    // Autre titre affiché, même identifiant : le mini-lecteur le montre aussi, `h.row` doit rester unique.
    final Track playing =
        (await tester.runAsync(() => h.db.select(h.db.tracks).get()))!.first.copyWith(title: 'En cours');
    h.player.show(PlayerSnapshot(status: PlaybackStatus.playing, currentPlaylistId: 'p', currentTrack: playing));

    await h.longPress(tester, h.row('Track 1'));
    await h.tap(tester, find.text(_masquer));

    h.player.show(const PlayerSnapshot(status: PlaybackStatus.paused, currentPlaylistId: 'autre'));
    await h.longPress(tester, h.row('Track 2'));
    await h.tap(tester, find.text(_masquer));

    expect(h.player.removed, isEmpty);
    expect((await h.rows(tester)).map((r) => r.hidden), [true, true, false]);
    await h.teardown(tester);
  });

  testWidgets('holding the handle still grabs the row instead of opening its actions', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);

    await h.drag(tester, 'Track 3', -2, hold: const Duration(seconds: 1));

    expect(find.byType(TrackActionsSheet), findsNothing);
    expect(h.shown(tester), ['Track 3', 'Track 1', 'Track 2']);
    await h.teardown(tester);
  });

  testWidgets('dragging keeps each hidden title behind the same neighbour', (tester) async {
    // Affiché : 1, 3, 5 ; 2 est derrière 1, 4 derrière 3.
    await tester.runAsync(() => h.ordinary(5, hidden: {'t2', 't4'}));
    await h.pump(tester);

    await h.drag(tester, 'Track 5', -2);
    await h.tap(tester, find.widgetWithText(TextButton, 'Enregistrer'));

    expect(await h.order(tester), ['t5', 't1', 't2', 't3', 't4']);
    expect((await h.rows(tester)).map((r) => r.hidden), [false, false, true, false, true]);
    expect(canSave(tester), isFalse);
    await h.teardown(tester);
  });

  testWidgets('a block move ignores hidden titles, which stay behind their neighbour', (tester) async {
    await tester.runAsync(() => h.ordinary(5, hidden: {'t2'}));
    await h.pump(tester);

    await h.tap(tester, find.text('Réorganiser'));
    expect(h.shown(tester), ['Track 1', 'Track 3', 'Track 4', 'Track 5']);
    await h.tap(tester, h.row('Track 1'));
    await h.tap(tester, h.row('Track 3'));
    await h.tap(tester, find.text('Déplacer…'));
    expect(find.textContaining('De 1 à 3'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '3');
    await h.tap(tester, inDialog('Déplacer'));

    expect(await h.order(tester), ['t4', 't5', 't1', 't2', 't3']);
    expect(find.text('2 titres regroupés en positions 3 à 4'), findsOneWidget);

    await h.tap(tester, find.byType(BackButton));
    expect(find.text('Réorganiser'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('Android back leaves the block move first, then the page', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.tap(tester, find.text('Réorganiser'));
    expect(find.text('Réorganisation'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(find.text('Réorganisation'), findsNothing);
    expect(find.text('Réorganiser'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await h.settle(tester);
    expect(find.byType(PlaylistEditorScreen), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('leaving with a dragged order asks first and can discard it', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.drag(tester, 'Track 3', -2);

    await h.tap(tester, find.byType(BackButton));
    expect(find.text('Attention, vous n\'avez pas enregistré'), findsOneWidget);
    await h.tap(tester, find.text('Ne pas enregistrer'));

    expect(find.byType(PlaylistEditorScreen), findsNothing);
    expect(await h.order(tester), ['t1', 't2', 't3']);
    await h.teardown(tester);
  });

  testWidgets('quick rename asks about a dragged order first, then goes on', (tester) async {
    await tester.runAsync(() async {
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
      for (int n = 1; n <= 3; n++) {
        await h.track('t$n', 'Track $n');
      }
      await h.fill(kAllImportedPlaylistId, ['t1', 't2', 't3']);
    });
    await h.pump(tester, playlistId: kAllImportedPlaylistId);

    // Rien de déplacé : la fenêtre du renommage tout de suite.
    await h.tap(tester, find.text('Renommage rapide'));
    expect(find.text('Attention, vous n\'avez pas enregistré'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);

    await h.drag(tester, 'Track 3', -2);
    await h.tap(tester, find.text('Renommage rapide'));
    expect(find.text('Attention, vous n\'avez pas enregistré'), findsOneWidget);
    await h.tap(tester, inDialog('Enregistrer'));

    expect(await h.order(tester, kAllImportedPlaylistId), ['t3', 't1', 't2']);
    expect(find.byType(PlaylistEditorScreen), findsOneWidget);
    expect(inDialog('Renommage rapide'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await h.settle(tester);
    // La page reste utilisable : l'enregistrement est bien terminé.
    await h.drag(tester, 'Track 2', -2);
    expect(canSave(tester), isTrue);
    await h.teardown(tester);
  });

  testWidgets('the header offers what each kind of playlist allows', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Ma playlist');
      await h.playlist(kLikedPlaylistId, 'Titres likés');
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
    });
    const List<String> always = ['Vibe', 'Changer l\'image', 'Exporter', 'Réorganiser'];
    final Map<String, List<String>> specific = {
      'p': ['Renommer', 'Ajouter par artiste', 'Supprimer'],
      kLikedPlaylistId: ['Ajouter par artiste'],
      kAllImportedPlaylistId: ['Ajouter par artiste', 'Renommage rapide'],
    };
    const List<String> optional = [
      'Renommer',
      'Ajouter par artiste',
      'Supprimer',
      'Renommage rapide',
      'Remettre l\'ordre chronologique',
    ];
    for (final MapEntry<String, List<String>> playlist in specific.entries) {
      await h.pump(tester, playlistId: playlist.key);
      for (final String label in always) {
        expect(find.text(label), findsOneWidget, reason: '${playlist.key} : $label');
      }
      for (final String label in optional) {
        expect(find.text(label), playlist.value.contains(label) ? findsOneWidget : findsNothing,
            reason: '${playlist.key} : $label');
      }
      expect(find.byType(TabBar), findsNothing);
      await h.teardown(tester);
    }
  });

  testWidgets('an empty playlist says how to fill it, with what its page offers', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p', 'Ma playlist');
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
    });
    await h.pump(tester);
    expect(find.textContaining('avec « Ajouter par artiste »'), findsOneWidget);
    await h.teardown(tester);

    await h.pump(tester, playlistId: kAllImportedPlaylistId);
    expect(find.textContaining('« Ajouter par artiste »'), findsNothing);
    expect(find.text('Aucun titre pour l\'instant : ta musique importée arrivera ici.'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('Vibe opens the vibe page of this playlist', (tester) async {
    await tester.runAsync(() => h.ordinary(1));
    await h.pump(tester);

    await h.tap(tester, find.text('Vibe'));

    expect(find.text('VIBE p'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('deleting asks first, then goes back, even with an unsaved order', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.drag(tester, 'Track 3', -2);

    await h.tap(tester, find.text('Supprimer'));
    await h.tap(tester, inDialog('Annuler'));
    expect(find.byType(PlaylistEditorScreen), findsOneWidget);

    await h.tap(tester, find.text('Supprimer'));
    await h.tap(tester, inDialog('Supprimer'));

    expect(find.byType(PlaylistEditorScreen), findsNothing);
    expect(find.text('ouvrir'), findsOneWidget);
    expect(await tester.runAsync(() => h.db.select(h.db.playlists).get()), isEmpty);
    await h.teardown(tester);
  });

  testWidgets('the page follows the playlist when nothing is pending', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(2);
      await h.track('t9', 'Venu d\'ailleurs');
    });
    await h.pump(tester);

    await tester.runAsync(() => PlaylistTrackRepository(h.db).addTrack('p', 't9'));
    await tester.runAsync(() => (h.db.update(h.db.playlistTracks)..where((t) => t.trackId.equals('t1')))
        .write(const PlaylistTracksCompanion(position: Value(10))));
    await h.settle(tester);

    expect(h.shown(tester), ['Track 2', 'Venu d\'ailleurs', 'Track 1']);
    await h.teardown(tester);
  });

  testWidgets('an unsaved order survives a change of the playlist', (tester) async {
    await tester.runAsync(() async {
      await h.ordinary(3);
      await h.track('t9', 'Venu d\'ailleurs');
    });
    await h.pump(tester);
    await h.drag(tester, 'Track 3', -2);

    await tester.runAsync(() => PlaylistTrackRepository(h.db).addTrack('p', 't9'));
    await tester.runAsync(() => PlaylistTrackRepository(h.db).removeTrack('p', 't2'));
    await tester.runAsync(() => (h.db.update(h.db.tracks)..where((t) => t.id.equals('t1')))
        .write(const TracksCompanion(title: Value('Renommé'))));
    await h.settle(tester);

    expect(h.shown(tester), ['Track 3', 'Renommé', 'Venu d\'ailleurs']);
    expect(canSave(tester), isTrue);
    await h.teardown(tester);
  });

  testWidgets('the playing title is highlighted only for the playlist being played', (tester) async {
    await tester.runAsync(() => h.ordinary(2));
    await h.pump(tester);
    // Autre titre affiché, même identifiant : le mini-lecteur le montre aussi, `h.row` doit rester unique.
    final Track first =
        (await tester.runAsync(() => h.db.select(h.db.tracks).get()))!.first.copyWith(title: 'En cours');
    TrackRow rowOf(String title) => tester.widget<TrackRow>(h.row(title));

    h.player.show(PlayerSnapshot(status: PlaybackStatus.playing, currentPlaylistId: 'p', currentTrack: first));
    await h.settle(tester);
    expect(rowOf('Track 1').isCurrent, isTrue);
    expect(rowOf('Track 2').isCurrent, isFalse);
    expect(find.byType(WaveformIndicator), findsOneWidget);

    h.player.show(PlayerSnapshot(status: PlaybackStatus.playing, currentPlaylistId: 'autre', currentTrack: first));
    await h.settle(tester);
    expect(rowOf('Track 1').isCurrent, isFalse);
    expect(find.byType(WaveformIndicator), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('the mini player stays under the « Déplacer… » bar', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester, size: const Size(412, 900));
    h.player.show(PlayerSnapshot(status: PlaybackStatus.paused, currentTrack: fakeTrack(title: 'En cours')));
    await h.settle(tester);
    await h.tap(tester, find.text('Réorganiser'));

    final Finder mini = find.byType(MiniPlayer);
    expect(find.descendant(of: mini, matching: find.text('En cours')), findsOneWidget);
    expect(
      tester.getRect(find.widgetWithText(FilledButton, 'Déplacer…')).bottom,
      lessThanOrEqualTo(tester.getRect(mini).top),
    );
    await h.teardown(tester);
  });

  testWidgets('no overflow at 200% on a 360 dp screen, with missing and hidden titles', (tester) async {
    await tester.runAsync(() async {
      await h.playlist(kAllImportedPlaylistId, 'Tous les titres importés');
      for (int n = 1; n <= 12; n++) {
        await h.track('t$n', 'Un titre vraiment très long numéro $n', artist: 'Un artiste au nom interminable');
      }
      await h.fill(kAllImportedPlaylistId, [for (int n = 1; n <= 12; n++) 't$n'], hidden: {'t2'});
      await h.db.into(h.db.playlistMissingTracks).insert(PlaylistMissingTracksCompanion.insert(
          playlistId: kAllImportedPlaylistId,
          title: 'Absent',
          artist: 'X',
          position: 12,
          sanitizedKey: 'a',
          matchKey: 'a'));
    });
    for (final Brightness brightness in Brightness.values) {
      await h.pump(
        tester,
        playlistId: kAllImportedPlaylistId,
        size: const Size(360, 640),
        textScale: 2,
        theme: ThemeData(brightness: brightness),
      );
      final Finder list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Titres masqués (1)'), 300, scrollable: list);
      await h.settle(tester);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Réorganiser'), -300, scrollable: list);
      await h.tap(tester, find.text('Réorganiser'));
      expect(tester.takeException(), isNull);
      await h.teardown(tester);
    }
  });
}
