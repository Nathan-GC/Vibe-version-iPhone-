import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/playlist_manifest/manifest_track_ref.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_manifest.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_manifest_service.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_editor_screen.dart';

void main() {
  PlaylistManifest manifest(String id) => PlaylistManifest(
        id: id,
        title: 'Mix',
        description: '',
        version: 1,
        tags: const [],
        vibeStyle: 'newOled',
        tracks: const [ManifestTrackRef(title: 'T', artist: 'A')],
      );

  test('an imported id keeps only address-safe characters, and the source is still recognised', () async {
    final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final PlaylistManifestService service = PlaylistManifestService(db);

    final Playlist odd = await service.importAsNewPlaylist(manifest('a/b?c#d%é'), [null]);
    final Playlist other = await service.importAsNewPlaylist(manifest('x y'), [null]);
    final Playlist safe = await service.importAsNewPlaylist(manifest('local-1_a'), [null]);

    expect(odd.id, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
    expect(other.id, isNot(odd.id));
    expect(odd.sourceManifestId, 'a/b?c#d%é');
    expect((await DriftPlaylistRepository(db).findImportTarget('a/b?c#d%é'))?.id, odd.id);
    expect(safe.id, startsWith('local-1_a-fork-'));
  });

  testWidgets('a playlist already stored with an odd id still opens by its address', (tester) async {
    const String id = 'a/b?c#d%é e-fork-1';
    String? opened;
    final GoRouter router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const SizedBox()),
      GoRoute(
        path: '/space/playlist/:playlistId/edit',
        builder: (_, state) {
          opened = state.pathParameters['playlistId'];
          return const SizedBox();
        },
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));

    router.push(PlaylistEditorScreen.locationFor(id));
    await tester.pumpAndSettle();

    expect(opened, id);
    expect(PlaylistEditorScreen.locationFor(id, page: 'vibe'), endsWith('/vibe'));
  });
}
