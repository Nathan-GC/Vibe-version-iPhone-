import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/identity/track_match_key.dart';
import 'package:playlist_app/core/networking/metadata_api_client/online_track_result.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/track_enricher.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';

/// Ce qu'une écriture ne doit pas faire : réveiller des listes pour rien,
/// effacer une correction de l'utilisateur, confondre deux titres voisins.
void main() {
  late AppDatabase db;
  late TrackRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TrackRepository(db);
  });

  tearDown(() => db.close());

  Future<void> insert(
    String id, {
    String? title,
    List<String> artists = const ['A'],
    String album = '',
    EnrichmentStatus status = EnrichmentStatus.pending,
  }) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
          id: id,
          title: title ?? id,
          album: album,
          artists: artists,
          durationSeconds: 180,
          filePath: '/m/$id.mp3',
          enrichmentStatus: Value(status),
        ));
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: id, artistName: artists[i], position: i));
    }
  }

  Future<List<String>> indexedArtists(String id) async => [
        for (final TrackArtist row in await (db.select(db.trackArtists)
              ..where((t) => t.trackId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get())
          row.artistName,
      ];

  Future<void> expectMissing(String title, String artist) => db.into(db.playlistMissingTracks).insert(
        PlaylistMissingTracksCompanion.insert(
          playlistId: 'p',
          position: 3,
          title: title,
          artist: artist,
          sanitizedKey: 'autre-cle',
          matchKey: buildTrackMatchKey(title: title, artist: artist),
        ),
      );

  group('écritures qui ne changent rien à l\'écran', () {
    late int emissions;
    late StreamSubscription<List<Track>> subscription;

    setUp(() async {
      await insert('t1');
      emissions = 0;
      subscription = db.select(db.tracks).watch().listen((_) => emissions++);
      await pumpEventQueue();
      expect(emissions, 1);
    });

    tearDown(() => subscription.cancel());

    test('recordPlay compte l\'écoute sans réveiller les listes', () async {
      await repository.recordPlay('t1');
      await repository.recordPlay('t1');
      await pumpEventQueue();

      expect(emissions, 1);
      final Track track = (await repository.findById('t1'))!;
      expect(track.playCount, 2);
      expect(track.lastPlayedAt!.difference(DateTime.now()).abs(), lessThan(const Duration(seconds: 5)));
    });

    test('saveAudioAnalysis enregistre l\'analyse sans réveiller les listes', () async {
      await repository.saveAudioAnalysis('t1', envelope: Uint8List.fromList([1, 2]), estimatedBpm: 96);
      await pumpEventQueue();

      expect(emissions, 1);
      expect((await repository.findById('t1'))!.estimatedBpm, 96);
      expect(await repository.bassEnvelopeFor('t1'), [1, 2]);
    });
  });

  group('findLocalMatch', () {
    test('un titre court ne ramène pas un titre plus long du même artiste', () async {
      await insert('home', title: 'Homecoming', artists: ['Queen']);

      expect(await repository.findLocalMatch('Home', 'Queen'), isNull);
    });

    test('accents, mention d\'édition et artistes invités n\'empêchent pas de reconnaître le titre', () async {
      await insert('ete', title: 'L\'Été - Remastered 2011', artists: ['Beyoncé', 'Jay-Z']);

      expect((await repository.findLocalMatch('L\'ete (feat. Jay-Z)', 'Beyonce & Jay-Z'))?.id, 'ete');
    });

    test('une autre version ou un artiste au nom voisin ne compte pas', () async {
      await insert('live', title: 'Under Pressure (Live)', artists: ['Queen']);
      await insert('naija', title: 'Medicine', artists: ['Queen Naija']);

      expect(await repository.findLocalMatch('Under Pressure', 'Queen'), isNull);
      expect(await repository.findLocalMatch('Medicine', 'Queen'), isNull);
    });
  });

  group('updateMetadata', () {
    test('corriger l\'année garde les artistes invités', () async {
      await insert('t1', title: 'Get Lucky', artists: ['Daft Punk', 'Pharrell Williams']);

      await repository.updateMetadata(
        't1',
        title: 'Get Lucky',
        artist: 'Daft Punk',
        releaseYear: 2013,
        enrichmentStatus: EnrichmentStatus.enrichedManualEdit,
      );

      final Track track = (await repository.findById('t1'))!;
      expect(track.releaseYear, 2013);
      expect(track.artists, ['Daft Punk', 'Pharrell Williams']);
      expect(await indexedArtists('t1'), ['Daft Punk', 'Pharrell Williams']);
    });

    test('un autre artiste saisi remplace les anciens', () async {
      await insert('t1', artists: ['Tyler', 'The Creator']);

      await repository.updateMetadata(
        't1',
        title: 't1',
        artist: 'Tyler, The Creator',
        enrichmentStatus: EnrichmentStatus.enrichedManualEdit,
      );

      expect((await repository.findById('t1'))!.artists, ['Tyler, The Creator']);
      expect(await indexedArtists('t1'), ['Tyler, The Creator']);
    });
  });

  group('statut d\'enrichissement', () {
    Future<EnrichmentStatus> after(EnrichmentStatus before, {required bool success}) async {
      final String id = '${before.name}-$success';
      await insert(id, status: before);
      for (int i = 0; i < TrackRepository.maxEnrichmentAttempts; i++) {
        await repository.recordEnrichmentOutcome(id, success: success, source: EnrichmentSource.itunes);
      }
      return (await repository.findById(id))!.enrichmentStatus;
    }

    test('un échec ne renvoie jamais un titre déjà enrichi en « Échec »', () async {
      expect(await after(EnrichmentStatus.enrichedManualEdit, success: false), EnrichmentStatus.enrichedManualEdit);
      expect(await after(EnrichmentStatus.enrichedAutoItunes, success: false), EnrichmentStatus.enrichedAutoItunes);
      expect(await after(EnrichmentStatus.pending, success: false), EnrichmentStatus.needsManualReview);
    });

    test('une réussite garde la trace d\'une saisie de l\'utilisateur', () async {
      expect(await after(EnrichmentStatus.enrichedManualEdit, success: true), EnrichmentStatus.enrichedManualEdit);
      expect(await after(EnrichmentStatus.pending, success: true), EnrichmentStatus.enrichedAutoItunes);
    });

    test('applyRescanResult laisse un titre corrigé à la main pendant le nouveau scan', () async {
      await insert('t1', title: 'Corrigé', status: EnrichmentStatus.enrichedManualEdit);

      final bool applied = await repository.applyRescanResult(
        't1',
        title: 'Relu sur le fichier',
        artists: const ['B'],
        match: const OnlineTrackResult(title: 'X', artist: 'Y'),
        swapped: false,
      );

      expect(applied, isFalse);
      expect((await repository.findById('t1'))!.title, 'Corrigé');
    });
  });

  group('un titre attendu par une playlist importée est dégrisé', () {
    setUp(() => db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'P')));

    Future<List<String>> inPlaylist() async => [
          for (final PlaylistTrack row in await db.select(db.playlistTracks).get()) row.trackId,
        ];

    test('après la remise à l\'endroit de son titre et de son artiste', () async {
      await insert('t1', title: 'Beyoncé', artists: ['Halo']);
      await expectMissing('Halo', 'Beyoncé');

      expect(
        await repository.correctReversedTitleArtist('t1', const OnlineTrackResult(title: 'Halo', artist: 'Beyoncé')),
        isTrue,
      );

      expect(await inPlaylist(), ['t1']);
      expect(await db.select(db.playlistMissingTracks).get(), isEmpty);
    });

    test('après la fusion de son artiste', () async {
      await insert('t1', title: 'Creep', artists: ['Radiohed']);
      await expectMissing('Creep', 'Radiohead');

      await repository.renameOrMergeArtists(['Radiohed'], 'Radiohead');

      expect(await inPlaylist(), ['t1']);
      expect(await indexedArtists('t1'), ['Radiohead']);
      expect(await db.select(db.playlistMissingTracks).get(), isEmpty);
    });
  });
}
