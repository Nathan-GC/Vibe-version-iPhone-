import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_state_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final PlayerStateStorage storage = PlayerStateStorage();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('save then load gives the whole session back', () async {
    await storage.save(
      queueTrackIds: ['t3', 't1', 't2'],
      orderedTrackIds: ['t1', 't2', 't3'],
      currentTrackId: 't2',
      currentPlaylistId: 'playlist-42',
      repeatMode: 'shuffle',
    );

    final PersistedPlayerState restored = (await storage.load())!;

    expect(restored.queueTrackIds, ['t3', 't1', 't2']);
    expect(restored.orderedTrackIds, ['t1', 't2', 't3']);
    expect(restored.currentTrackId, 't2');
    expect(restored.currentPlaylistId, 'playlist-42');
    expect(restored.repeatMode, 'shuffle');
  });

  test('a new title keeps the saved queue, and clears a playlist that is gone', () async {
    await storage.save(
        queueTrackIds: ['t1', 't2'], currentTrackId: 't1', currentPlaylistId: 'playlist-42', repeatMode: 'repeatOne');
    await storage.save(currentTrackId: 't2', currentPlaylistId: null, repeatMode: 'repeatOne');

    final PersistedPlayerState restored = (await storage.load())!;

    expect(restored.queueTrackIds, ['t1', 't2']);
    expect(restored.currentTrackId, 't2');
    expect(restored.currentPlaylistId, isNull);
  });

  test('the session of version 1.6.1, saved by rank, is still found', () async {
    SharedPreferences.setMockInitialValues({
      'player.queue_track_ids': ['t1', 't2', 't3'],
      'player.current_index': 1,
      'player.current_playlist_id': 'playlist-42',
    });

    final PersistedPlayerState restored = (await storage.load())!;

    expect(restored.currentTrackId, 't2');
    expect(restored.currentPlaylistId, 'playlist-42');
    expect(restored.orderedTrackIds, isEmpty);
  });

  test('nothing saved, or an emptied queue: no session', () async {
    expect(await storage.load(), isNull);
    await storage.save(queueTrackIds: [], currentTrackId: null, currentPlaylistId: null, repeatMode: 'playlistOrder');
    expect(await storage.load(), isNull);
  });
}
