import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/blacklist_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/carousels/data/carousel_repository.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

import 'v22_database.dart';

const List<String> _v22Tables = [
  'tracks',
  'playlists',
  'playlist_tracks',
  'track_artists',
  'playlist_missing_tracks',
  'blacklisted_tracks',
  'track_bass_envelopes',
];

void main() {
  late Directory dir;
  late File dbFile;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vibe_v23_test');
    dbFile = File('${dir.path}/playlist_app.sqlite');
  });
  tearDown(() {
    // Une base dont l'ouverture a échoué garde son fichier ouvert (Windows).
    try {
      dir.deleteSync(recursive: true);
    } on FileSystemException {
      // Dossier temporaire : sans conséquence.
    }
  });

  /// Ouvre (et donc met à jour) la base, puis la referme.
  Future<void> upgrade(File file) async {
    final AppDatabase db = openDatabase(file);
    try {
      await db.customSelect('SELECT 1').get();
    } finally {
      await db.close();
    }
  }

  List<(String, int)> carouselItems(File file) => [
        for (final Map<String, Object?> row in readRows(file,
            "SELECT playlist_id, position FROM carousel_items WHERE carousel_id = 'my-playlists' ORDER BY position"))
          (row['playlist_id']! as String, row['position']! as int),
      ];

  Map<String, List<Map<String, Object?>>> dump(File file) => {
        for (final String table in _v22Tables) table: readRows(file, 'SELECT * FROM $table ORDER BY rowid'),
      };

  const List<String> expectedOrder = [
    // Playlists système : sans position, « Titres likés » avant les importés.
    'liked-tracks',
    'all-imported-tracks',
    // Créées : position, puis ordre de création.
    'local-2',
    'local-1',
    'local-3',
    'local-4',
    'local-5',
    // Importées.
    'fork-a',
    'fork-b',
  ];

  test('upgrading a real v22 database keeps every row and value, and fills the new columns with their defaults',
      () async {
    createV22Database(dbFile, fill: fillV22Library);
    final Map<String, List<Map<String, Object?>>> before = dump(dbFile);

    await upgrade(dbFile);

    expect(readUserVersion(dbFile), 23);
    final Map<String, List<Map<String, Object?>>> after = dump(dbFile);
    for (final String table in _v22Tables) {
      expect(after[table], hasLength(before[table]!.length), reason: table);
      for (int i = 0; i < before[table]!.length; i++) {
        final Map<String, Object?> expected = Map.of(before[table]![i])..remove('carousel_position');
        if (expected['vibe_style'] == 'minimal' || expected['vibe_style'] == 'glassmorphism') {
          expected['vibe_style'] = 'newOled';
        }
        final Map<String, Object?> actual = after[table]![i];
        expect({for (final String key in expected.keys) key: actual[key]}, expected, reason: '$table #$i');
      }
    }

    expect(after['playlists']!.first.containsKey('carousel_position'), isFalse);
    for (final Map<String, Object?> playlist in after['playlists']!) {
      expect(playlist['artist_key'], isNull);
      expect(playlist['manual_order'], 0);
      expect(playlist['window_animation'], 'neon');
      expect(playlist['window_rain'], 1);
    }
    expect(after['playlist_tracks']!.map((row) => row['hidden']), everyElement(0));
    expect(after['tracks']!.map((row) => row['release_date']), everyElement(''));
  });

  test('the upgrade builds "Mes playlists" with every playlist in the D12 order', () async {
    createV22Database(dbFile, fill: fillV22Library);

    await upgrade(dbFile);

    expect(readRows(dbFile, 'SELECT * FROM carousels'), [
      {'id': 'my-playlists', 'kind': 'playlists', 'title': 'Mes playlists', 'position': 0},
    ]);
    expect(carouselItems(dbFile), [for (int i = 0; i < expectedOrder.length; i++) (expectedOrder[i], i)]);

    final AppDatabase db = openDatabase(dbFile);
    addTearDown(db.close);
    final List<Playlist> carousel = await CarouselRepository(db).watchPlaylists(kMyPlaylistsCarouselId).first;
    expect(carousel.map((p) => p.id), expectedOrder);
    expect({
      for (final Playlist p in carousel) p.id: p.vibeStyle
    }, {
      'liked-tracks': VibePreset.retro,
      'all-imported-tracks': VibePreset.newOled,
      'local-2': VibePreset.retro,
      'local-1': VibePreset.newOled,
      'local-3': VibePreset.neon,
      'local-4': VibePreset.organic,
      'local-5': VibePreset.oled,
      'fork-a': VibePreset.newOled,
      'fork-b': VibePreset.custom,
    });
    expect(carousel.first.windowAnimation, WindowAnimation.neon);
    expect(carousel.first.windowRain, isTrue);
    expect(carousel.first.manualOrder, isFalse);
    expect(carousel.first.artistKey, isNull);
  });

  for (final (String name, int? liked, int? imported, List<String> expected) in const [
    ('both ordered', 3, 0, ['all-imported-tracks', 'liked-tracks', 'x']),
    ('only all-imported ordered', null, 2, ['all-imported-tracks', 'liked-tracks', 'x']),
    ('never ordered', null, null, ['liked-tracks', 'all-imported-tracks', 'x']),
  ]) {
    test('the two system playlists stay first and keep their relative carousel order ($name)', () async {
      createV22Database(dbFile, fill: (raw) {
        insertPlaylist(raw, 'x', position: 0);
        insertPlaylist(raw, 'all-imported-tracks', position: imported);
        insertPlaylist(raw, 'liked-tracks', position: liked);
      });

      await upgrade(dbFile);

      expect(carouselItems(dbFile).map((item) => item.$1), expected);
    });
  }

  test('a new database and an upgraded one have the same tables, columns and indexes', () async {
    final File fresh = File('${dir.path}/fresh.sqlite');
    createV22Database(dbFile, fill: fillV22Library);
    await upgrade(dbFile);
    await upgrade(fresh);

    final Map<String, Object> upgraded = readSchema(dbFile);
    final Map<String, Object> created = readSchema(fresh);
    // Seul écart admis : SQLite ne sait pas changer le défaut d'une colonne, les
    // bases migrées gardent 'minimal' (relu en OLED par le convertisseur).
    String vibeDefault(Map<String, Object> schema) =>
        (schema['table playlists']! as Map<String, String>).remove('vibe_style')!;
    expect(vibeDefault(upgraded), "TEXT notnull=1 default='minimal' pk=0");
    expect(vibeDefault(created), "TEXT notnull=1 default='newOled' pk=0");
    expect(upgraded, created);
    expect(
        created.keys, containsAll(['table carousels', 'table carousel_items', 'index idx_playlist_tracks_track_id']));
    expect(created['index idx_playlist_tracks_track_id'], ['playlist_tracks', 'track_id']);
    // Les titres attendus d'une playlist se comptent sans parcourir toute la table.
    expect(created['index idx_playlist_missing_tracks_playlist_id'], ['playlist_missing_tracks', 'playlist_id']);

    expect(readRows(fresh, 'SELECT * FROM carousels'), [
      {'id': 'my-playlists', 'kind': 'playlists', 'title': 'Mes playlists', 'position': 0},
    ]);
    expect(readUserVersion(fresh), 23);
  });

  test('a playlist inserted without a vibe in an upgraded database reads as OLED', () async {
    createV22Database(dbFile);
    final AppDatabase db = openDatabase(dbFile);
    addTearDown(db.close);

    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'P'));

    expect((await db.select(db.playlists).getSingle()).vibeStyle, VibePreset.newOled);
  });

  test('the decade written in place of a missing genre is removed, a genre chosen by hand never is', () async {
    createV22Database(dbFile, fill: (raw) {
      for (final (String id, String tags, String status) in const [
        ('decade', '["Années 1990"]', 'enrichedAutoMusicBrainz'),
        ('decade-first', '["Années 2000","Rock","Énergique"]', 'enrichedAutoItunes'),
        ('genre', '["Rock","Années 2000"]', 'enrichedAutoItunes'),
        ('file-genre', '["Années 80"]', 'pending'),
        ('by-hand', '["Années 1990"]', 'enrichedManualEdit'),
      ]) {
        insertTrack(raw, id);
        raw.execute('UPDATE tracks SET tags = ?, enrichment_status = ? WHERE id = ?', [tags, status, id]);
      }
    });

    await upgrade(dbFile);

    expect({
      for (final Map<String, Object?> row in readRows(dbFile, 'SELECT id, tags FROM tracks')) row['id']: row['tags']
    }, {
      'decade': '[]',
      'decade-first': '["Rock","Énergique"]',
      'genre': '["Rock","Années 2000"]',
      'file-genre': '["Années 80"]',
      'by-hand': '["Années 1990"]',
    });
  });

  test('reopening keeps the user\'s carousel title and order', () async {
    createV22Database(dbFile, fill: fillV22Library);
    await upgrade(dbFile);
    final Database raw = sqlite3.open(dbFile.path);
    raw.execute("UPDATE carousels SET title = 'Renommé'");
    raw.close();

    await upgrade(dbFile);

    expect(readRows(dbFile, 'SELECT title FROM carousels'), [
      {'title': 'Renommé'},
    ]);
    expect(carouselItems(dbFile).map((item) => item.$1), expectedOrder);
  });

  test('an upgrade that fails half-way leaves the database untouched at v22, and succeeds on the next open', () async {
    createV22Database(dbFile, fill: fillV22Library);
    final Database raw = sqlite3.open(dbFile.path);
    raw.execute("CREATE TRIGGER boom BEFORE UPDATE ON playlists BEGIN SELECT RAISE(ABORT, 'boom'); END");
    raw.close();
    final Map<String, Object> schema = readSchema(dbFile);
    final Map<String, List<Map<String, Object?>>> rows = dump(dbFile);

    final AppDatabase failing = openDatabase(dbFile);
    await expectLater(
        failing.select(failing.playlists).get(), throwsA(predicate<Object>((error) => '$error'.contains('boom'))));
    await failing.close();

    expect(readUserVersion(dbFile), 22);
    expect(readSchema(dbFile), schema, reason: 'aucune table ni colonne ajoutée');
    expect(dump(dbFile), rows);

    final Database repair = sqlite3.open(dbFile.path);
    repair.execute('DROP TRIGGER boom');
    repair.close();
    await upgrade(dbFile);

    expect(readUserVersion(dbFile), 23);
    expect(carouselItems(dbFile).map((item) => item.$1), expectedOrder);
  });

  test('two connections upgrading the same v22 database at the same time both succeed', () async {
    createV22Database(dbFile, fill: fillV22Library);
    // Un troisième rédacteur retient le verrou d'écriture : les deux connexions
    // lisent « version 22 » puis attendent toutes les deux pour migrer.
    final Database holder = sqlite3.open(dbFile.path);
    holder.execute('BEGIN IMMEDIATE');
    AppDatabase connect() =>
        AppDatabase.forTesting(NativeDatabase.createInBackground(dbFile, setup: AppDatabase.configureConnection));
    final AppDatabase app = connect();
    final AppDatabase background = connect();
    addTearDown(() async {
      await app.close();
      await background.close();
    });

    final Future<List<List<Playlist>>> both =
        Future.wait([app.select(app.playlists).get(), background.select(background.playlists).get()]);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    holder.execute('COMMIT');
    holder.close();
    final List<List<Playlist>> results = await both;

    expect(results.map((playlists) => playlists.length), [9, 9]);
    expect(readUserVersion(dbFile), 23);
    expect(readRows(dbFile, 'SELECT id FROM carousels'), [
      {'id': 'my-playlists'},
    ]);
    expect(carouselItems(dbFile), [for (int i = 0; i < expectedOrder.length; i++) (expectedOrder[i], i)]);
  });

  test('a v22 blacklist snapshot (no release date) stays readable and restorable after the upgrade', () async {
    createV22Database(dbFile, fill: fillV22Library);
    final AppDatabase db = openDatabase(dbFile);
    addTearDown(db.close);
    final BlacklistRepository blacklist = BlacklistRepository(db, fileExists: (_) async => true);

    final BlacklistedTrack entry = await db.select(db.blacklistedTracks).getSingle();
    expect(BlacklistRepository.trackKeyOf(entry), 'hidden');
    // Tout premier format (1.3.6) : la ligne seule, sans enveloppe.
    final String bare = jsonEncode((jsonDecode(v22Snapshot) as Map<String, dynamic>)['track']);
    expect(BlacklistRepository.trackKeyOf(entry.copyWith(trackSnapshot: bare)), 'hidden');
    // Chaque scan passe par là : un instantané illisible le ferait échouer.
    const ScannedTrack other = ScannedTrack(
      id: 'other',
      title: 'Autre',
      album: '',
      primaryArtist: 'Z',
      artists: ['Z'],
      filePath: '/m/other.mp3',
      durationMs: 1000,
      requiresUserReview: false,
      trimStartMs: 0,
      trimEndMs: 0,
    );
    expect(await blacklist.findMatch(other), isNull);

    expect(await blacklist.restore(entry), RestoreOutcome.restored);
    final Track restored = await (db.select(db.tracks)..where((t) => t.id.equals('hidden'))).getSingle();
    expect(restored.releaseDate, '');
    expect(restored.releaseYear, 2001);
    expect(restored.playCount, 4);
    expect(restored.identityLocked, isTrue);
    final List<PlaylistTrack> links =
        await (db.select(db.playlistTracks)..where((t) => t.trackId.equals('hidden'))).get();
    expect(links.map((l) => l.playlistId), containsAll(['local-1', 'all-imported-tracks']));
    expect(links.map((l) => l.hidden), everyElement(isFalse));
  });

  test('a snapshot missing a field that always existed is still reported as broken', () async {
    final BlacklistedTrack broken = BlacklistedTrack(
      filePath: '/m/x.mp3',
      title: 'x',
      artists: const ['A'],
      reason: BlacklistReason.manual,
      blacklistedAt: DateTime(2026),
      trackSnapshot: v22Snapshot.replaceFirst('"title":"Caché",', ''),
    );

    // La clé reste lisible, les autres imports continuent ; la restauration, elle, le signale.
    expect(BlacklistRepository.trackKeyOf(broken), 'hidden');
    final AppDatabase db = openDatabase(dbFile);
    addTearDown(db.close);
    await expectLater(BlacklistRepository(db).restore(broken), throwsA(isA<TypeError>()));
  });
}
