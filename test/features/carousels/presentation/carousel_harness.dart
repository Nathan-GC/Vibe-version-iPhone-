import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/playlists/presentation/personal_space_screen.dart';

/// Lecteur sans moteur audio : retient ce qu'on lui demande de jouer.
class RecordingPlayer extends PlayerController {
  final List<String> played = [];

  /// File demandée à chaque lecture : les titres et celui par lequel commencer.
  final List<({List<String> ids, int start})> queues = [];

  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  @override
  Future<void> playPlaylist(String playlistId, List<Track> tracks, {int startIndex = 0}) async {
    played.add(playlistId);
    queues.add((ids: [for (final Track t in tracks) t.id], start: startIndex));
  }
}

/// Base en mémoire et page Espace montée comme dans l'app : un onglet d'une coque
/// qui intercepte le retour Android.
class SpaceHarness {
  late AppDatabase db;
  late RecordingPlayer player;

  /// Retours Android arrivés jusqu'à la coque (donc non gérés par la page).
  int shellPops = 0;

  void open() => db = AppDatabase.forTesting(NativeDatabase.memory());

  /// Sans délai, un test en échec (page encore montée) bloquait les suivants.
  Future<void> close() => db.close().timeout(const Duration(seconds: 3), onTimeout: () {});

  Future<void> playlist(String id, String title, {int tracks = 0, String? manifestId, String? creator}) async {
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: id,
          title: title,
          sourceManifestId: Value(manifestId),
          originalCreator: Value(creator),
        ));
    for (int i = 0; i < tracks; i++) {
      await db.into(db.tracks).insert(TracksCompanion.insert(
          id: '$id-$i', title: 'T$i', album: '', artists: const ['A'], durationSeconds: 100, filePath: '/$id/$i.mp3'));
      await db
          .into(db.playlistTracks)
          .insert(PlaylistTracksCompanion.insert(playlistId: id, trackId: '$id-$i', position: i));
    }
  }

  Future<void> carousel(String id, String title, {int position = 1, List<String> playlists = const []}) async {
    await db
        .into(db.carousels)
        .insert(CarouselsCompanion.insert(id: id, kind: CarouselKind.playlists, title: title, position: position));
    for (int i = 0; i < playlists.length; i++) {
      await db
          .into(db.carouselItems)
          .insert(CarouselItemsCompanion.insert(carouselId: id, playlistId: playlists[i], position: i));
    }
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
  }

  /// [screen] : la page de l'onglet, Espace par défaut.
  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(412, 1600),
    double textScale = 1,
    Widget screen = const PersonalSpaceScreen(),
    ThemeData? theme,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    player = RecordingPlayer();
    final GoRouter router = GoRouter(
      initialLocation: '/space',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) => shellPops++,
            child: Scaffold(body: shell),
          ),
          branches: [
            StatefulShellBranch(routes: [GoRoute(path: '/space', builder: (_, __) => screen)]),
          ],
        ),
        GoRoute(path: '/discovery/import', builder: (_, __) => const Scaffold(body: Text('IMPORT'))),
        GoRoute(path: '/space/library', builder: (_, __) => const Scaffold(body: Text('BIBLIOTHEQUE'))),
        GoRoute(path: '/space/cleanup', builder: (_, __) => const Scaffold(body: Text('NETTOYAGE'))),
        GoRoute(
          path: '/discovery/artist/:name',
          builder: (_, state) => Scaffold(body: Text('FICHE ${state.pathParameters['name']}')),
        ),
        GoRoute(path: '/player', builder: (_, __) => const Scaffold(body: Text('LECTEUR'))),
        GoRoute(
          path: '/space/playlist/:id/edit',
          builder: (_, state) => Scaffold(body: Text('EDITEUR ${state.pathParameters['id']}')),
        ),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => player),
        ...overrides,
      ],
      child: MaterialApp.router(routerConfig: router, theme: theme),
    ));
    await settle(tester);
  }

  Future<void> tapAndSettle(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<List<String>> carouselTitles(WidgetTester tester) async => (await tester.runAsync(() async {
        final List<Carousel> all = await db.select(db.carousels).get();
        all.sort((a, b) => a.position.compareTo(b.position));
        return [for (final Carousel c in all) c.title];
      }))!;

  Future<List<String>> itemsOf(WidgetTester tester, String carouselId) async => (await tester.runAsync(() async {
        final List<CarouselItem> items =
            await (db.select(db.carouselItems)..where((i) => i.carouselId.equals(carouselId))).get();
        items.sort((a, b) => a.position.compareTo(b.position));
        return [for (final CarouselItem i in items) i.playlistId];
      }))!;
}
