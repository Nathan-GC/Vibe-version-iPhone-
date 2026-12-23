import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/playlist_cover_image.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/playlists/domain/playlist_editor_entry.dart';

void main() {
  late AppDatabase db;
  late Playlist playlist;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'P'));
    playlist = await (db.select(db.playlists)..where((p) => p.id.equals('p'))).getSingle();
  });

  tearDown(() => db.close());

  Future<void> pumpWith(
    WidgetTester tester,
    List<String> covers, {
    List<String>? albums,
    Set<int> hidden = const {},
  }) async {
    final List<PlaylistEditorEntry> entries = [];
    for (int i = 0; i < covers.length; i++) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
          id: 't$i',
          title: 'T$i',
          album: albums?[i] ?? '',
          artists: const ['A'],
          durationSeconds: 100,
          filePath: '/m/$i.mp3',
          coverArtPath: Value(covers[i])));
      final Track track = await (db.select(db.tracks)..where((t) => t.id.equals('t$i'))).getSingle();
      entries
          .add(PlaylistEditorEntry(track: track, isPendingPlacement: false, position: i, hidden: hidden.contains(i)));
    }
    await tester.pumpWidget(ProviderScope(
      overrides: [playlistEditorEntriesProvider('p').overrideWith((ref) => Stream.value(entries))],
      child: MaterialApp(
        home: SizedBox(width: 200, height: 200, child: PlaylistCoverImage(playlist: playlist)),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  Iterable<Image> images(WidgetTester tester) => tester.widgetList<Image>(find.byType(Image));

  testWidgets('une seule pochette locale -> une image pleine carte', (tester) async {
    await pumpWith(tester, ['', '/c/a.jpg', '/c/a.jpg']);
    expect(images(tester), hasLength(1));
    expect(find.byType(GridView), findsNothing);
  });

  testWidgets('4 pochettes distinctes -> grille 2x2, titres sans pochette en tête ignorés', (tester) async {
    await pumpWith(tester, ['', '/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg']);
    expect(find.byType(GridView), findsOneWidget);
    expect(images(tester), hasLength(4));
  });

  testWidgets('une seule pochette par album, même si chaque titre a son fichier', (tester) async {
    await pumpWith(
      tester,
      ['/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg', '/c/5.jpg', '/c/6.jpg'],
      albums: ['The Wall', 'the wall ', 'Animals', 'Meddle', 'Animals', 'More'],
    );
    final List<String> shown = [
      for (final Image image in images(tester)) (image.image as ResizeImage).imageProvider.toString()
    ];
    expect(shown, [contains('1.jpg'), contains('3.jpg'), contains('4.jpg'), contains('6.jpg')]);
  });

  testWidgets('pochettes http seulement -> repli Vibe, aucun NetworkImage', (tester) async {
    await pumpWith(tester, ['https://x.test/a.jpg', 'http://x.test/b.jpg']);
    expect(images(tester), isEmpty);
    expect(find.byIcon(Icons.queue_music), findsOneWidget);
  });

  testWidgets('aucun NetworkImage même mêlé à des locales', (tester) async {
    await pumpWith(tester, ['https://x.test/a.jpg', '/c/1.jpg']);
    expect(images(tester).map((i) => i.image), everyElement(isNot(isA<NetworkImage>())));
  });

  testWidgets('la pochette d\'un titre masqué n\'entre pas dans la mosaïque', (tester) async {
    await pumpWith(tester, ['/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg'], hidden: {0});
    expect(find.byType(GridView), findsNothing);
    expect(images(tester), hasLength(1));
    expect((images(tester).single.image as ResizeImage).imageProvider.toString(), contains('2.jpg'));
  });
}
