import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/documents_library_sync.dart';
import 'package:playlist_app/core/storage/scanner/full_device_scan_service.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';

/// Scan scripté : rend [results] un par un, comme le ferait un vrai passage sur
/// le dossier Documents (fichiers nouveaux/modifiés uniquement).
class _ScriptedScan extends FullDeviceScanService {
  _ScriptedScan(this.results, {this.skipped = 0, this.unreadable = 0});

  final List<ScannedTrack> results;
  final int skipped;
  final int unreadable;

  @override
  Future<List<ScannedTrack>> scan({
    required TrackRepository trackRepository,
    Future<void> Function(ScannedTrack track)? onTrack,
    void Function(FullDeviceScanProgress progress)? onProgress,
  }) async {
    for (final ScannedTrack track in results) {
      await onTrack?.call(track);
    }
    onProgress?.call(FullDeviceScanProgress(
      phase: FullDeviceScanPhase.done,
      processed: results.length,
      total: results.length,
      skippedIncompleteDownloads: skipped,
      unreadable: unreadable,
    ));
    return results;
  }
}

ScannedTrack _track(String id, {bool renamed = false}) => ScannedTrack(
      id: id,
      title: 'Title $id',
      album: '',
      primaryArtist: 'Artist',
      artists: const ['Artist'],
      filePath: '/Documents/$id.mp3',
      durationMs: 180000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
      wasRenamedFromFilename: renamed,
      lastModifiedEpochMs: 1000,
    );

void main() {
  late AppDatabase db;
  late TrackRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
  });

  tearDown(() => db.close());

  test('persists every new file, then hands over only the tracks renamed from their filename', () async {
    final List<Set<String>> handed = [];
    final DocumentsSyncResult result = await DocumentsLibrarySync(
      scanService: _ScriptedScan(
        [_track('tagged'), _track('renamed-1', renamed: true), _track('renamed-2', renamed: true)],
        skipped: 2,
        unreadable: 1,
      ),
      repository: repository,
      enrichRenamed: handed.add,
    ).run();

    expect(result.added, 3);
    expect(result.skippedIncompleteDownloads, 2);
    expect(result.unreadable, 1);
    expect(handed, [
      {'renamed-1', 'renamed-2'},
    ]);
    expect((await repository.fetchAllTracks()).map((t) => t.id).toSet(), {'tagged', 'renamed-1', 'renamed-2'});
  });

  test('nothing new in the Documents folder: no write, no network call', () async {
    final List<Set<String>> handed = [];
    final DocumentsSyncResult result = await DocumentsLibrarySync(
      scanService: _ScriptedScan(const []),
      repository: repository,
      enrichRenamed: handed.add,
    ).run();

    expect(result.added, 0);
    expect(handed, isEmpty);
    expect(await repository.fetchAllTracks(), isEmpty);
  });
}
