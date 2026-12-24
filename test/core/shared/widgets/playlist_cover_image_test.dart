import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/playlist_cover_image.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';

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
    for (int i = 0; i < covers.length; i++) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
          id: 't$i',
          title: 'T$i',
          album: albums?[i] ?? '',
          artists: const ['A'],
          durationSeconds: 100,
          filePath: '/m/$i.mp3',
          coverArtPath: Value(covers[i])));
      await db.into(db.playlistTracks).insert(PlaylistTracksCompanion.insert(
          playlistId: 'p', trackId: 't$i', position: i, hidden: Value(hidden.contains(i))));
    }
    await tester.pumpWidget(ProviderScope(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
      child: MaterialApp(
        home: Center(child: SizedBox(width: 200, height: 200, child: PlaylistCoverImage(playlist: playlist))),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump();
    await tester.pump();
  }

  Iterable<Image> images(WidgetTester tester) => tester.widgetList<Image>(find.byType(Image));

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('une seule pochette locale -> une image pleine carte', (tester) async {
    await pumpWith(tester, ['', '/c/a.jpg', '/c/a.jpg']);
    expect(images(tester), hasLength(1));
    expect(tester.getSize(find.byType(Image)), const Size(200, 200));
    await unmount(tester);
  });

  testWidgets('4 pochettes distinctes -> grille 2x2, titres sans pochette en tête ignorés', (tester) async {
    await pumpWith(tester, ['', '/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg']);
    final Offset corner = tester.getTopLeft(find.byType(PlaylistCoverImage));
    expect(
      [for (int i = 0; i < 4; i++) tester.getRect(find.byType(Image).at(i)).shift(-corner)],
      const [
        Rect.fromLTWH(0, 0, 100, 100),
        Rect.fromLTWH(100, 0, 100, 100),
        Rect.fromLTWH(0, 100, 100, 100),
        Rect.fromLTWH(100, 100, 100, 100),
      ],
    );
    await unmount(tester);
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
    await unmount(tester);
  });

  testWidgets('pochettes http seulement -> repli Vibe, aucun NetworkImage', (tester) async {
    await pumpWith(tester, ['https://x.test/a.jpg', 'http://x.test/b.jpg']);
    expect(images(tester), isEmpty);
    expect(find.byIcon(Icons.queue_music), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('aucun NetworkImage même mêlé à des locales', (tester) async {
    await pumpWith(tester, ['https://x.test/a.jpg', '/c/1.jpg']);
    expect(images(tester).map((i) => i.image), everyElement(isNot(isA<NetworkImage>())));
    await unmount(tester);
  });

  testWidgets('la pochette d\'un titre masqué n\'entre pas dans la mosaïque', (tester) async {
    await pumpWith(tester, ['/c/1.jpg', '/c/2.jpg', '/c/3.jpg', '/c/4.jpg'], hidden: {0});
    expect(images(tester), hasLength(1));
    expect((images(tester).single.image as ResizeImage).imageProvider.toString(), contains('2.jpg'));
    await unmount(tester);
  });
}
