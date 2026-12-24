import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/album_group.dart';
import 'package:playlist_app/features/discovery/domain/artist_metadata.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_editor_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../discovery/data/fake_itunes.dart';

/// Lecteur sans moteur audio : retient ce qu'on lui demande.
class FakePlayer extends PlayerController {
  final List<({String playlistId, List<String> ids, int startIndex})> played = [];
  final List<Set<String>> removed = [];

  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  void show(PlayerSnapshot snapshot) => state = snapshot;

  @override
  Future<void> playPlaylist(String playlistId, List<Track> tracks, {int startIndex = 0}) async {
    played.add((playlistId: playlistId, ids: [for (final Track t in tracks) t.id], startIndex: startIndex));
  }

  @override
  Future<void> removeTracks(Set<String> trackIds) async => removed.add(trackIds);
}

/// Base en mémoire et page d'édition poussée sur une page d'accueil, comme dans l'app.
class EditorHarness {
  late AppDatabase db;
  late FakeItunes itunes;
  late FakePlayer player;

  void open({bool autoEnrich = false}) {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    itunes = FakeItunes();
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': autoEnrich});
  }

  /// Sans délai, un test en échec (page encore montée) bloquait les suivants.
  Future<void> close() => db.close().timeout(const Duration(seconds: 3), onTimeout: () {});

  Future<void> track(
    String id,
    String title, {
    String artist = 'A',
    String album = '',
    String releaseDate = '',
  }) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
        id: id,
        title: title,
        album: album,
        artists: [artist],
        durationSeconds: 180,
        filePath: '/m/$id.mp3',
        releaseDate: Value(releaseDate)));
    await db.into(db.trackArtists).insert(TrackArtistsCompanion.insert(trackId: id, artistName: artist, position: 0));
  }

  Future<void> playlist(String id, String title, {String? artistKey, bool manualOrder = false}) =>
      db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: id, title: title, artistKey: Value(artistKey), manualOrder: Value(manualOrder)));

  /// Range [trackIds] dans [playlistId], déjà enregistrés (ni ambre ni ajout récent).
  Future<void> fill(String playlistId, List<String> trackIds, {Set<String> hidden = const {}}) async {
    for (int i = 0; i < trackIds.length; i++) {
      await db.into(db.playlistTracks).insert(PlaylistTracksCompanion.insert(
          playlistId: playlistId,
          trackId: trackIds[i],
          position: i,
          isPendingPlacement: const Value(false),
          hidden: Value(hidden.contains(trackIds[i]))));
    }
  }

  /// Playlist ordinaire « p » de [count] titres `t1`…, nommés « Track n ».
  Future<void> ordinary(int count, {Set<String> hidden = const {}}) async {
    await playlist('p', 'Ma playlist');
    for (int n = 1; n <= count; n++) {
      await track('t$n', 'Track $n');
    }
    await fill('p', [for (int n = 1; n <= count; n++) 't$n'], hidden: hidden);
  }

  Future<List<PlaylistTrack>> rows(WidgetTester tester, [String playlistId = 'p']) async =>
      (await tester.runAsync(() => (db.select(db.playlistTracks)
            ..where((t) => t.playlistId.equals(playlistId))
            ..orderBy([(t) => OrderingTerm.asc(t.position)]))
          .get()))!;

  Future<List<String>> order(WidgetTester tester, [String playlistId = 'p']) async =>
      [for (final PlaylistTrack row in await rows(tester, playlistId)) row.trackId];

  /// Sans `pumpAndSettle` : l'égaliseur du titre en cours ne s'arrête jamais.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> pump(
    WidgetTester tester, {
    String playlistId = 'p',
    Size size = const Size(412, 2400),
    double textScale = 1,
    ThemeData? theme,
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    player = FakePlayer();
    final GoRouter router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => Scaffold(
          body: TextButton(
            onPressed: () => context.push(PlaylistEditorScreen.locationFor(playlistId)),
            child: const Text('ouvrir'),
          ),
        ),
      ),
      GoRoute(
        path: '/space/playlist/:id/edit',
        builder: (_, state) => PlaylistEditorScreen(playlistId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/space/playlist/:id/vibe',
        builder: (_, state) => Scaffold(body: Text('VIBE ${state.pathParameters['id']}')),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(() => player),
        previewPlayerControllerProvider.overrideWithBuild((_, __) => null),
        artistMetadataApiProvider.overrideWithValue(itunes.api()),
        // En-tête et discographie ne sont pas le sujet : aucune requête pour eux.
        artistMetadataProvider.overrideWith((ref, name) async => null as ArtistMetadata?),
        artistDiscographyProvider.overrideWith((ref, name) async => const <AlbumGroup>[]),
        ...overrides,
      ],
      child: MaterialApp.router(routerConfig: router, theme: theme, debugShowCheckedModeBanner: false),
    ));
    await tester.tap(find.text('ouvrir'));
    await tester.pump();
    await settle(tester);
  }

  /// La ligne d'un titre (et non le même texte ailleurs, dans la barre du haut par exemple).
  Finder row(String title) => find.widgetWithText(TrackRow, title);

  /// Titres des lignes, dans l'ordre affiché.
  List<String> shown(WidgetTester tester) =>
      [for (final TrackRow r in tester.widgetList<TrackRow>(find.byType(TrackRow))) r.title];

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await settle(tester);
  }

  Future<void> longPress(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.longPress(finder);
    await settle(tester);
  }

  /// Glisse la ligne [title] de [rows] lignes (négatif : vers le haut) par sa
  /// poignée, tenue [hold] sans bouger avant.
  Future<void> drag(
    WidgetTester tester,
    String title,
    int rows, {
    Duration hold = const Duration(milliseconds: 100),
  }) async {
    final Finder handle = find.descendant(of: row(title), matching: find.byIcon(Icons.drag_handle));
    final double extent = tester.getSize(row(title)).height;
    final TestGesture gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(hold);
    // Par petits pas : la liste ne décale qu'au fil des mouvements.
    const int steps = 12;
    for (int i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(0, (rows * extent + rows.sign * 8) / steps));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await settle(tester);
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }
}
