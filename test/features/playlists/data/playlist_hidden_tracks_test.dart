import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/playlist_manifest/manifest_track_ref.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_manifest.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/playlists/data/drift_playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_manifest_service.dart';
import 'package:playlist_app/features/playlists/data/playlist_repository.dart';
import 'package:playlist_app/features/playlists/data/playlist_track_repository.dart';
import 'package:playlist_app/features/playlists/domain/playlist_editor_entry.dart';

/// Titres masqués (D21, D22) : sautés à la lecture, gardés à leur place, et
/// conservés par tout ce qui réécrit `playlist_tracks`.
void main() {
  late AppDatabase db;
  late DriftPlaylistRepository playlists;
  late PlaylistTrackRepository tracksRepository;
  late PlaylistManifestService manifests;

  ScannedTrack scanned(String id, {String? path}) => ScannedTrack(
        id: id,
        title: id,
        album: '',
        primaryArtist: 'A',
        artists: const ['A'],
        filePath: path ?? '/music/$id.mp3',
        durationMs: 180000,
        requiresUserReview: false,
        trimStartMs: 0,
        trimEndMs: 0,
      );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    playlists = DriftPlaylistRepository(db);
    tracksRepository = PlaylistTrackRepository(db);
    manifests = PlaylistManifestService(db);
    for (final String id in ['t1', 't2', 't3']) {
      await TrackRepository(db).upsertTrack(scanned(id));
    }
    for (final String id in ['p', 'q']) {
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: id, title: id));
      await tracksRepository.addTracks(id, ['t1', 't2', 't3']);
    }
  });

  tearDown(() => db.close());

  Future<List<PlaylistTrack>> rows([String playlistId = 'p']) => (db.select(db.playlistTracks)
        ..where((t) => t.playlistId.equals(playlistId))
        ..orderBy([(t) => OrderingTerm.asc(t.position)]))
      .get();

  Future<List<String>> hiddenIds([String playlistId = 'p']) async => [
        for (final PlaylistTrack row in await rows(playlistId))
          if (row.hidden) row.trackId,
      ];

  Future<List<PlaylistEditorEntry>> entries() => playlists.watchEditorEntries('p').first;

  Future<List<String>> playable([String playlistId = 'p']) async =>
      [for (final Track track in await playlists.fetchOrderedTracks(playlistId)) track.id];

  Future<void> hide(String trackId, [String playlistId = 'p']) =>
      playlists.setHidden(playlistId, trackId, hidden: true);

  Future<void> addGreyed(int position) =>
      db.into(db.playlistMissingTracks).insert(PlaylistMissingTracksCompanion.insert(
          playlistId: 'p', position: position, title: 'Absent', artist: 'B', sanitizedKey: 'k', matchKey: 'm'));

  test('entries carry the flag, keep their place, and a greyed title is never hidden', () async {
    await addGreyed(3);
    await hide('t2');

    final List<PlaylistEditorEntry> loaded = await entries();

    expect(loaded.map((e) => e.title), ['t1', 't2', 't3', 'Absent']);
    expect(loaded.map((e) => e.hidden), [false, true, false, false]);
  });

  test('setHidden only writes the flag, for this playlist only, and unhiding restores the place', () async {
    await (db.update(db.playlistTracks)..where((t) => t.playlistId.equals('p') & t.trackId.equals('t2')))
        .write(const PlaylistTracksCompanion(isPendingPlacement: Value(true)));
    final List<PlaylistTrack> before = await rows();

    await hide('t2');

    expect(await rows(), [before[0], before[1].copyWith(hidden: true), before[2]]);
    expect(await hiddenIds('q'), isEmpty);
    expect(await playable('q'), ['t1', 't2', 't3']);

    await playlists.setHidden('p', 't2', hidden: false);

    expect(await rows(), before);
    expect(await playable(), ['t1', 't2', 't3']);
  });

  test('the editor entries stream emits again when a title is hidden', () async {
    final Future<void> expectation = expectLater(
      playlists.watchEditorEntries('p').map((list) => list.map((e) => e.hidden ? 1 : 0).join()),
      emitsThrough('010'),
    );
    await pumpEventQueue();
    await hide('t2');
    await expectation;
  });

  test('playback skips hidden titles', () async {
    await hide('t2');

    expect(await playable(), ['t1', 't3']);
  });

  test('a full save keeps the flag read from the database, not the one of a stale entry', () async {
    final List<PlaylistEditorEntry> stale = await entries(); // ouverte avant le masquage
    await hide('t2');

    await playlists.commitOrder('p', stale.reversed.toList());

    expect([for (final r in await rows()) r.trackId], ['t3', 't2', 't1']);
    expect(await hiddenIds(), ['t2']);
  });

  test('a partial save keeps the flag too', () async {
    await hide('t2');

    await playlists.commitOrder('p', (await entries()).reversed.toList(), keepPending: true);

    expect(await hiddenIds(), ['t2']);
  });

  test('a row left out of the saved list keeps its flag', () async {
    final List<PlaylistEditorEntry> listed = (await entries()).take(1).toList();
    await hide('t3');

    await playlists.commitOrder('p', listed);

    expect([for (final r in await rows()) r.trackId], ['t1', 't2', 't3']);
    expect(await hiddenIds(), ['t3']);
  });

  test('accepting a playlist update keeps hidden the titles still in it', () async {
    await hide('t2');
    await hide('t3');
    const PlaylistManifest incoming = PlaylistManifest(
      id: 'p',
      title: 'p',
      description: '',
      version: 2,
      tags: [],
      vibeStyle: 'oled',
      tracks: [ManifestTrackRef(title: 't2', artist: 'A'), ManifestTrackRef(title: 't1', artist: 'A')],
    );

    await manifests.applyUpdate('p', incoming, ['t2', 't1']);

    expect([for (final r in await rows()) r.trackId], ['t2', 't1']);
    expect(await hiddenIds(), ['t2']);
  });

  test('the JSON export is unchanged by hiding: same titles, same places, no mention of it', () async {
    final String before = PlaylistManifestService.manifestJson(await manifests.buildManifest('p'));

    await hide('t2');
    final String after = PlaylistManifestService.manifestJson(await manifests.buildManifest('p'));

    expect(after, before);
    expect(after, contains('t2'));
    expect(after, isNot(contains('hidden')));
  });

  test('renaming the track id on rescan keeps the flag', () async {
    await hide('t2');

    // Même fichier relu avec une autre clé (tags modifiés).
    final String? id = await TrackRepository(db).upsertTrack(scanned('t2-renamed', path: '/music/t2.mp3'));

    expect(id, 't2-renamed');
    expect(await hiddenIds(), ['t2-renamed']);
  });

  test('adding a hidden title by hand shows it again at its place', () async {
    await hide('t2');

    expect(await tracksRepository.addTrack('p', 't2'), AddTrackResult.shownAgain);

    expect([for (final r in await rows()) r.trackId], ['t1', 't2', 't3']);
    expect(await hiddenIds(), isEmpty);
    // Pas « ajouté depuis la sauvegarde » : « quitter sans enregistrer » ne doit pas le retirer.
    expect((await rows())[1].addedSinceSave, (await rows('q'))[1].addedSinceSave);
    expect(await tracksRepository.addTrack('p', 't2'), AddTrackResult.alreadyPresent);
  });

  test('a bulk add never shows a hidden title again', () async {
    await hide('t2');

    expect(await tracksRepository.addTracks('p', ['t2']), 0);

    expect(await hiddenIds(), ['t2']);
  });

  test('a title hidden in "Titres likés" stays liked', () async {
    await playlists.ensureLikedPlaylist();
    await tracksRepository.addTrack(kLikedPlaylistId, 't1');

    await hide('t1', kLikedPlaylistId);

    expect(await tracksRepository.watchContainsTrack(kLikedPlaylistId, 't1').first, isTrue);
  });
}
