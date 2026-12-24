import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_providers.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/playlists/domain/playlist_editor_entry.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_editor_screen.dart';

import 'transfer_harness.dart';

class _BrokenSync extends ArtistPlaylistRepository {
  _BrokenSync(super.db, super.api);

  @override
  Future<void> sync(String playlistId) async => throw StateError('sync');
}

/// Le premier flux de l'éditeur échoue, les suivants lisent la base.
class _BrokenFirstStream extends DriftPlaylistRepository {
  _BrokenFirstStream(super.db);

  int calls = 0;

  @override
  Stream<List<PlaylistEditorEntry>> watchEditorEntries(String playlistId) =>
      calls++ == 0 ? Stream.error(StateError('lecture')) : super.watchEditorEntries(playlistId);
}

void main() {
  final TransferHarness h = TransferHarness();

  setUp(h.open);
  tearDown(h.close);

  Future<void> refuseWrites(WidgetTester tester) => tester.runAsync(() =>
      h.db.customStatement("CREATE TRIGGER boom BEFORE INSERT ON playlist_tracks BEGIN SELECT RAISE(ABORT, 'x'); END"));

  Finder save() => find.widgetWithText(TextButton, 'Enregistrer');

  testWidgets('a failed save says so, keeps the unsaved order and frees the button', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.drag(tester, 'Track 2', -1);
    await refuseWrites(tester);

    await h.tap(tester, save());

    expect(find.text('Enregistrement impossible, réessaie.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(h.shown(tester), ['Track 2', 'Track 1', 'Track 3']);
    expect(tester.widget<TextButton>(save()).onPressed, isNotNull);
    expect(await h.order(tester), ['t1', 't2', 't3']);

    await h.teardown(tester);
  });

  testWidgets('a failed save while leaving stays on the page', (tester) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.drag(tester, 'Track 2', -1);
    await refuseWrites(tester);

    await h.tap(tester, find.byType(BackButton));
    await h.tap(tester, find.widgetWithText(TextButton, 'Enregistrer').last);

    expect(find.text('Enregistrement impossible, réessaie.'), findsOneWidget);
    expect(h.shown(tester), ['Track 2', 'Track 1', 'Track 3']);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('a failing artist sync still shows what the database holds', (tester) async {
    await tester.runAsync(() => h.ordinary(2));
    await h.pump(tester, overrides: [
      artistPlaylistRepositoryProvider.overrideWith((ref) => _BrokenSync(h.db, h.itunes.api())),
    ]);

    expect(h.shown(tester), ['Track 1', 'Track 2']);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('a failing read shows a message with « Réessayer » instead of an endless wheel', (tester) async {
    await tester.runAsync(() => h.ordinary(2));
    final _BrokenFirstStream repository = _BrokenFirstStream(h.db);
    await h.pump(tester, overrides: [playlistRepositoryProvider.overrideWithValue(repository)]);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Impossible de lire cette playlist.'), findsOneWidget);
    await h.tap(tester, find.text('Réessayer'));
    expect(h.shown(tester), ['Track 1', 'Track 2']);

    await h.teardown(tester);
  });

  testWidgets('a cover that cannot be imported says so', (tester) async {
    const MethodChannel picker = MethodChannel('plugins.flutter.io/image_picker');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(picker, (_) async => '/nulle/part.jpg');
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(picker, null));
    await tester.runAsync(() => h.ordinary(1));
    await h.pump(tester);

    await h.tap(tester, find.text('Changer l\'image'));

    expect(find.text('Impossible d\'importer l\'image'), findsOneWidget);

    await h.teardown(tester);
  });

  /// Titres du fichier Vibe enregistré.
  List<Object?> exported() {
    final Map<String, dynamic> json = jsonDecode(utf8.decode(h.picker.saved.single.bytes)) as Map<String, dynamic>;
    return [for (final Object? track in json['tracks'] as List) (track! as Map)['title']];
  }

  /// Ordre modifié, puis « Exporter » : le dialogue de sortie, et [choice].
  Future<void> exportReordered(WidgetTester tester, String choice) async {
    await tester.runAsync(() => h.ordinary(3));
    await h.pump(tester);
    await h.drag(tester, 'Track 2', -1);
    await h.tap(tester, find.widgetWithText(OutlinedButton, 'Exporter'));
    expect(find.text('Attention, vous n\'avez pas enregistré'), findsOneWidget);
    expect(find.text('Fichier Vibe (.json)'), findsNothing);
    await h.tap(tester, find.widgetWithText(TextButton, choice).last);
    await h.tap(tester, find.text('Fichier Vibe (.json)'));
  }

  testWidgets('exporting an unsaved order: saving first exports what is shown', (tester) async {
    await exportReordered(tester, 'Enregistrer');

    expect(exported(), ['Track 2', 'Track 1', 'Track 3']);
    expect(await h.order(tester), ['t2', 't1', 't3']);

    await h.teardown(tester);
  });

  testWidgets('exporting without saving takes the saved order and keeps the screen', (tester) async {
    await exportReordered(tester, 'Ne pas enregistrer');

    expect(exported(), ['Track 1', 'Track 2', 'Track 3']);
    expect(h.shown(tester), ['Track 2', 'Track 1', 'Track 3']);
    expect(find.byType(PlaylistEditorScreen), findsOneWidget);

    await h.teardown(tester);
  });
}
