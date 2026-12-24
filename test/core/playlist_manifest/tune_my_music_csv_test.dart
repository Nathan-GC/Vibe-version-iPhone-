import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/playlist_manifest/manifest_track_ref.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_file_reader.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_manifest.dart';
import 'package:playlist_app/core/playlist_manifest/tune_my_music_csv.dart';

void main() {
  const String header = '\uFEFFTitle,Artist,Album,Playlist name';

  List<ManifestTrackRef> many(int count) =>
      [for (int i = 0; i < count; i++) ManifestTrackRef(title: 'Titre $i', artist: 'Ann')];

  test('BOM, header, CRLF, quotes only where needed', () {
    final String csv = tuneMyMusicCsvFiles(playlistTitle: 'Route, nuit', tracks: const [
      ManifestTrackRef(title: 'Say "Hello"', artist: 'Earth, Wind & Fire', album: 'L’été'),
      ManifestTrackRef(title: 'Cœur d\'artichaut', artist: ''),
    ]).single;

    expect(
      csv,
      '$header\r\n'
      '"Say ""Hello""","Earth, Wind & Fire",L’été,"Route, nuit"\r\n'
      'Cœur d\'artichaut,,,"Route, nuit"\r\n',
    );
    expect(utf8.encode(csv).take(4), [0xEF, 0xBB, 0xBF, 'T'.codeUnitAt(0)]);
  });

  test('500 titles fit in one file, the 501st starts a second one with its header', () {
    expect(tuneMyMusicCsvFiles(playlistTitle: 'p', tracks: many(500)), hasLength(1));

    final List<String> files = tuneMyMusicCsvFiles(playlistTitle: 'p', tracks: many(501));

    expect(files, hasLength(2));
    expect(files.first.split('\r\n'), hasLength(502)); // en-tête, 500 titres, fin
    expect(files.last, '$header\r\nTitre 500,Ann,,p\r\n');
    expect(kTuneMyMusicMaxTracks, 500);
  });

  test('without any title, one file with the header alone', () {
    expect(tuneMyMusicCsvFiles(playlistTitle: 'p', tracks: const []), ['$header\r\n']);
  });

  test('read back, the file gives the same titles, artists, albums and playlist name', () {
    const List<ManifestTrackRef> tracks = [
      ManifestTrackRef(title: 'Say "Hello"', artist: 'Earth, Wind & Fire', album: 'A;B'),
      ManifestTrackRef(title: 'Two\nlines', artist: 'Tyler, The Creator'),
      ManifestTrackRef(title: 'Cœur d\'artichaut', artist: ''),
    ];

    final PlaylistManifest read = readPlaylistFile(
      fileName: 'export.csv',
      bytes: utf8.encode(tuneMyMusicCsvFiles(playlistTitle: 'Route; "nuit", 夜', tracks: tracks).single),
    ).single;

    expect(read.title, 'Route; "nuit", 夜');
    expect([for (final t in read.tracks) (t.title, t.artist, t.album)],
        [for (final t in tracks) (t.title, t.artist, t.album)]);
  });
}
