import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/purge/orphan_detector_service.dart';
import 'package:playlist_app/core/purge/orphan_purge_service.dart';
import 'package:playlist_app/core/purge/orphan_track.dart';
import 'package:playlist_app/core/purge/purge_providers.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/library/presentation/orphan_cleanup_screen.dart';

import '../../../core/shared/widgets/track_fixture.dart';

class _Detector implements OrphanDetectorService {
  _Detector(this.tracks);

  List<Track> tracks;
  int reads = 0;

  @override
  Future<List<Track>> findOrphanTracks() async => [...tracks];

  @override
  Future<List<OrphanTrack>> findOrphans() async {
    reads++;
    return [for (final Track t in tracks) OrphanTrack(track: t, fileSizeBytes: 0)];
  }
}

class _Purge implements OrphanPurgeService {
  final List<List<String>> calls = [];
  Completer<void>? gate;
  Object? error;

  @override
  Future<PurgeResult> deleteTracks(List<Track> tracks) async {
    calls.add([for (final Track t in tracks) t.id]);
    await gate?.future;
    if (error != null) throw error!;
    return PurgeResult(deleted: tracks, blacklisted: const []);
  }
}

class _Player extends PlayerController {
  final List<Set<String>> removed = [];

  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  @override
  Future<void> removeTracks(Set<String> trackIds) async => removed.add(trackIds);
}

void main() {
  late _Detector detector;
  late _Purge purge;
  late _Player player;

  setUp(() {
    detector = _Detector([fakeTrack(id: 'a', title: 'Titre A'), fakeTrack(id: 'b', title: 'Titre B')]);
    purge = _Purge();
    player = _Player();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        orphanDetectorServiceProvider.overrideWithValue(detector),
        orphanPurgeServiceProvider.overrideWithValue(purge),
        playerControllerProvider.overrideWith(() => player),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const OrphanCleanupScreen())),
              child: const Text('ouvrir'),
            ),
          ),
        ),
      ),
    ));
    await open(tester);
  }

  Future<void> deleteAll(WidgetTester tester) async {
    await tester.tap(find.text('Tout sélectionner'));
    await tester.pump();
    await tester.tap(find.textContaining('Supprimer 2'));
    await tester.pumpAndSettle();
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer').last);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('reopening the page reads the library again, with nothing checked', (tester) async {
    await pumpHome(tester);
    await tester.tap(find.text('Titre A'));
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    detector.tracks = [detector.tracks.first];

    await open(tester);

    expect(detector.reads, 2);
    expect(find.text('Titre B'), findsNothing);
    expect(find.textContaining('Supprimer 1'), findsNothing);
  });

  testWidgets('a track added to a playlist meanwhile is kept, and said so; nothing more is deleted', (tester) async {
    await pumpHome(tester);
    await deleteAll(tester);
    detector.tracks = [detector.tracks.first, fakeTrack(id: 'c', title: 'Titre C')];

    await confirm(tester);
    await tester.pumpAndSettle();

    expect(purge.calls, [
      ['a']
    ]);
    expect(player.removed, [
      {'a'}
    ]);
    expect(find.text('1 titre(s) gardé(s) : ils sont maintenant dans une playlist.'), findsOneWidget);
  });

  testWidgets('page left during the deletion: no error, the player drops the deleted tracks', (tester) async {
    purge.gate = Completer<void>();
    await pumpHome(tester);
    await deleteAll(tester);
    await confirm(tester);

    await tester.pageBack();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    purge.gate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(player.removed, [
      {'a', 'b'}
    ]);
  });

  testWidgets('a failed deletion: message, list read again, button usable again', (tester) async {
    purge.error = StateError('disque');
    await pumpHome(tester);
    await deleteAll(tester);

    await confirm(tester);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('Suppression impossible'), findsOneWidget);
    expect(detector.reads, 2);
    await tester.tap(find.text('Titre A'));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
  });

  testWidgets('a second tap during the deletion does nothing', (tester) async {
    purge.gate = Completer<void>();
    await pumpHome(tester);
    await deleteAll(tester);
    await confirm(tester);
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.textContaining('Supprimer 2'), warnIfMissed: false);
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);

    purge.gate!.complete();
    await tester.pumpAndSettle();
    expect(purge.calls, hasLength(1));
  });
}
