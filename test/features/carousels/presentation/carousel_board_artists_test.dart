import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_providers.dart';
import 'package:playlist_app/features/carousels/presentation/carousel_board.dart';

import 'carousel_harness.dart';

/// Le tableau posé comme sur la page Découverte : carrousels d'artistes.
void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  Future<void> addTrack(String id) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
        id: id, title: id, album: '', artists: const ['Queen'], durationSeconds: 100, filePath: '/m/$id.mp3'));
    await db.into(db.trackArtists).insert(TrackArtistsCompanion.insert(trackId: id, artistName: 'Queen', position: 0));
  }

  testWidgets('artists: playing updates the content first, no dragging, own delete message', (tester) async {
    final RecordingPlayer player = RecordingPlayer();
    final ProviderContainer container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      playerControllerProvider.overrideWith(() => player),
    ]);
    addTearDown(container.dispose);
    late Playlist queen;
    await tester.runAsync(() async {
      await db
          .into(db.carousels)
          .insert(CarouselsCompanion.insert(id: 'rock', kind: CarouselKind.artists, title: 'Rock', position: 0));
      await addTrack('un');
      queen = await container.read(artistPlaylistRepositoryProvider).ensure('Queen');
      await db
          .into(db.carouselItems)
          .insert(CarouselItemsCompanion.insert(carouselId: 'rock', playlistId: queen.id, position: 0));
      // Arrivé après coup : la lecture doit le prendre.
      await addTrack('deux');
    });
    final GoRouter router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => Scaffold(
          body: CarouselBoard(
            kind: CarouselKind.artists,
            createHint: 'Ex. : Rock',
            onAdd: (_, __) async {},
            entriesOf: (ref, id, {required editing}) => ref.watch(artistCarouselProvider(id)).whenData(
                (cards) => [for (final c in cards) (playlist: c.playlist, subtitle: '${c.trackCount} titres')]),
          ),
        ),
      ),
      GoRoute(path: '/player', builder: (_, __) => const Scaffold(body: Text('LECTEUR'))),
    ]);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await settle(tester);

    await tester.tap(find.byTooltip('Modifier le carrousel Rock'));
    await settle(tester);
    expect(find.byType(ReorderableListView), findsNothing);
    expect(find.byTooltip('Retirer Queen du carrousel'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer le carrousel'));
    await settle(tester);
    expect(find.text('Tes artistes et leurs titres restent dans ta bibliothèque.'), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await settle(tester);
    await tester.tap(find.text('Terminé'));
    await settle(tester);

    await tester.tap(find.text('Queen'));
    // Mise à jour puis lecture : plusieurs allers-retours avec la base.
    for (int i = 0; i < 10 && player.played.isEmpty; i++) {
      await settle(tester);
    }
    expect(player.played, [queen.id]);
    final List<PlaylistTrack> rows = (await tester.runAsync(() => db.select(db.playlistTracks).get()))!;
    expect(rows.map((r) => r.trackId), unorderedEquals(['un', 'deux']));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  });
}
