import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_actions.dart';

void main() {
  late AppDatabase db;
  late Playlist playlist;
  bool? deleted;

  setUp(() async {
    deleted = null;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'a', title: 'Alpha'));
    playlist = await db.select(db.playlists).getSingle();
  });

  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => Column(
              children: [
                TextButton(onPressed: () => renamePlaylist(context, ref, playlist), child: const Text('R')),
                TextButton(
                  onPressed: () async => deleted = await confirmAndDeletePlaylist(context, ref, playlist),
                  child: const Text('S'),
                ),
              ],
            ),
          ),
        ),
      ));

  Future<void> teardownTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<List<String>> titles(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.playlists).get()))!.map((p) => p.title).toList();

  testWidgets('rename saves the new title', (tester) async {
    await pump(tester);
    await tester.tap(find.text('R'));
    await settle(tester);
    expect(find.text('Renommer la playlist'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Alpha');
    await tester.enterText(find.byType(TextField), ' Bravo ');
    await tester.pump();
    await tester.tap(find.text('Enregistrer'));
    await settle(tester);
    expect(await titles(tester), ['Bravo']);
    await teardownTree(tester);
  });

  testWidgets('delete asks first and reports what happened', (tester) async {
    await pump(tester);
    await tester.tap(find.text('S'));
    await settle(tester);
    expect(find.textContaining('"Alpha" sera définitivement supprimée'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    expect(deleted, isFalse);
    expect(await titles(tester), ['Alpha']);

    await tester.tap(find.text('S'));
    await settle(tester);
    await tester.tap(find.text('Supprimer'));
    await settle(tester);
    expect(deleted, isTrue);
    expect(await titles(tester), isEmpty);
    await teardownTree(tester);
  });

  test('system playlists are the liked and all-imported ones', () {
    expect(isSystemPlaylist(playlist), isFalse);
    expect(isSystemPlaylist(playlist.copyWith(id: kLikedPlaylistId)), isTrue);
    expect(isSystemPlaylist(playlist.copyWith(id: kAllImportedPlaylistId)), isTrue);
  });
}
