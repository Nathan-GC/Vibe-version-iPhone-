import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';

import '../shared/widgets/track_fixture.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late QueueController queue;

  List<String> order() => [for (final Track t in container.read(queueControllerProvider)) t.id];

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
    addTearDown(container.dispose);
    queue = container.read(queueControllerProvider.notifier);
  });

  final List<Track> tracks = [for (int i = 0; i < 6; i++) fakeTrack(id: 't$i', title: 'Titre $i')];

  test('shuffling keeps the current title first, and unshuffling gives the order back', () {
    queue.restore(tracks);
    queue.shuffle(keepFirst: 't3');
    expect(order().first, 't3');
    expect(order().toSet(), {'t0', 't1', 't2', 't3', 't4', 't5'});

    queue.unshuffle();
    expect(order(), ['t0', 't1', 't2', 't3', 't4', 't5']);
  });

  test('a title removed while shuffled does not come back with the order', () {
    queue.restore(tracks);
    queue.shuffle();
    queue.removeIds({'t1', 't4'});

    queue.unshuffle();
    expect(order(), ['t0', 't2', 't3', 't5']);
  });

  test('a queue replaced while shuffled is not swapped back for the old one', () {
    queue.restore(tracks);
    queue.shuffle();
    queue.restore(tracks.sublist(0, 2));

    queue.unshuffle();
    expect(order(), ['t0', 't1']);
  });

  test('the displayed queue is there at once, then says what the database says', () async {
    for (final Track track in tracks) {
      await db.into(db.tracks).insert(track);
    }
    await (db.update(db.tracks)..where((t) => t.id.equals('t1'))).write(const TracksCompanion(title: Value('Corrigé')));
    await (db.delete(db.tracks)..where((t) => t.id.equals('t2'))).go();
    queue.restore([tracks[2], tracks[1], tracks[0]]);

    final List<List<String>> shown = [];
    container.listen(queueTracksProvider, (_, next) => shown.add([for (final Track t in next) t.title]),
        fireImmediately: true);
    expect(shown.single, ['Titre 2', 'Titre 1', 'Titre 0']);

    await pumpEventQueue();
    // Celui qui a quitté la base garde sa place : la lecture va jusqu'à lui.
    expect(shown.last, ['Titre 2', 'Corrigé', 'Titre 0']);

    await (db.update(db.tracks)..where((t) => t.id.equals('t0'))).write(const TracksCompanion(title: Value('Autre')));
    await pumpEventQueue();
    expect(shown.last, ['Titre 2', 'Corrigé', 'Autre']);
  });

  test('a new order shows at once, without the old one in between', () async {
    for (final Track track in tracks) {
      await db.into(db.tracks).insert(track);
    }
    queue.restore(tracks);
    final ProviderSubscription<List<Track>> shown = container.listen(queueTracksProvider, (_, __) {});
    await pumpEventQueue();

    queue.shuffle(keepFirst: 't5');

    expect([for (final Track t in shown.read()) t.id], order());
  });
}
