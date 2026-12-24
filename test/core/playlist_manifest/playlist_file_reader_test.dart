import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_file_reader.dart';
import 'package:playlist_app/core/playlist_manifest/playlist_manifest.dart';

const String _damaged = 'Ce fichier est abîmé ou n\'est pas une playlist.';
const String _noTrack = 'Aucun titre trouvé dans ce fichier.';

List<PlaylistManifest> _readBytes(String fileName, List<int> bytes) =>
    readPlaylistFile(fileName: fileName, bytes: Uint8List.fromList(bytes));

List<PlaylistManifest> _read(String fileName, String content) => _readBytes(fileName, utf8.encode(content));

/// Ce qu'écrit un Excel en français : Windows-1252, où `’`, `œ` et `€` sont sous 0xA0.
List<int> _windows1252(String content) {
  const Map<String, int> specials = {'’': 0x92, 'œ': 0x9C, 'Œ': 0x8C, '€': 0x80};
  return [for (final int rune in content.runes) specials[String.fromCharCode(rune)] ?? rune];
}

List<(String, String, String?)> _tracks(PlaylistManifest manifest) =>
    [for (final t in manifest.tracks) (t.title, t.artist, t.album)];

List<(String, String)> _titleArtist(PlaylistManifest manifest) =>
    [for (final t in manifest.tracks) (t.title, t.artist)];

Matcher _throwsFormat(String message) => throwsA(isA<FormatException>().having((e) => e.message, 'message', message));

Map<String, Object?> _song(String name, String artist, {String? list, int? position, String album = 'LP'}) => {
      'name': name,
      'artists': [artist, 'Sam Lee'],
      'artist': artist,
      'album_name': album,
      'list_name': list,
      'list_position': position,
    };

void main() {
  group('common rules', () {
    test('a playlist read from a plain file takes the file name, neutral defaults and no author', () {
      final PlaylistManifest manifest =
          _read('Night drive.spotdl.json', jsonEncode([_song('Halo', 'Jane Doe')])).single;

      expect(manifest.title, 'Night drive');
      expect(manifest.vibeStyle, 'newOled');
      expect(manifest.version, 1);
      expect(manifest.description, isEmpty);
      expect(manifest.tags, isEmpty);
      expect(manifest.creatorHandle, isNull);
      expect(manifest.originalCreator, isNull);
    });

    test('the id is stable, ignores the case of the title and fits in a route', () {
      String idOf(String title) => _read('$title.txt', 'Jane Doe - Halo').single.id;

      final List<String> ids = [
        for (final String title in ['Night drive', 'AC?DC #1', 'Été', 'Ébè', '🔥', '夜', '朝']) idOf(title),
      ];

      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, everyElement(matches(r'^[A-Za-z0-9_-]+$')));
      expect(idOf('NIGHT DRIVE'), ids.first);
      expect(idOf('Night drive'), ids.first);
      final PlaylistManifest slashed = _read(
        'x.spotdl',
        jsonEncode([_song('Halo', 'Jane Doe', list: 'Rock / Metal?')]),
      ).single;
      expect(slashed.id, matches(r'^[A-Za-z0-9_-]+$'));
    });

    test('a file without any title is refused, whatever its format', () {
      for (final (String name, String content) in [
        ('vide.txt', ''),
        ('commentaires.txt', '# rien\n\n'),
        ('vide.csv', 'Track name,Artist name,Album,Playlist name\r\n'),
        ('vide.m3u8', '#EXTM3U\n'),
        ('vide.spotdl', '[]'),
        ('nuls.spotdl', '[null, null]'),
      ]) {
        expect(() => _read(name, content), _throwsFormat(_noTrack), reason: name);
      }
    });

    test('a binary file is refused', () {
      final List<int> jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0x01, 0x92, 0x0A];

      for (final String name in ['photo.txt', 'photo.csv', 'photo.m3u', 'photo.json']) {
        expect(() => _readBytes(name, jpeg), _throwsFormat(_damaged), reason: name);
      }
    });

    test('a UTF-8 BOM is not read as part of the first title', () {
      final PlaylistManifest manifest =
          _readBytes('x.txt', [0xEF, 0xBB, 0xBF, ...utf8.encode('Jane Doe - Été')]).single;

      expect(_titleArtist(manifest), [('Été', 'Jane Doe')]);
    });
  });

  group('Vibe JSON', () {
    test('an object with tracks is read as before, id and author kept', () {
      final PlaylistManifest manifest = _read(
        'peu importe.json',
        jsonEncode({
          'id': 'shared-mix',
          'title': 'Mix partagé',
          'author': 'Alice',
          'version': 3,
          'vibeStyle': 'oled',
          'tracks': [
            {'title': 'Halo', 'artist': 'Beyoncé', 'album': 'I Am'},
          ],
        }),
      ).single;

      expect(manifest.id, 'shared-mix');
      expect(manifest.title, 'Mix partagé');
      expect(manifest.creatorHandle, 'Alice');
      expect(manifest.version, 3);
      expect(_tracks(manifest), [('Halo', 'Beyoncé', 'I Am')]);
    });

    test('without id, titles without any latin letter get distinct ids, the others keep theirs', () {
      String idOf(String title) => PlaylistManifest.fromJson({'title': title}).id;

      expect(idOf('夜'), isNot(idOf('朝')));
      expect(idOf('夜'), idOf('夜'));
      expect(idOf('夜'), matches(r'^[A-Za-z0-9_-]+$'));
      expect(idOf('Ωmega ω'), matches(r'^[A-Za-z0-9_-]+$'));
      // Identifiants déjà enregistrés chez les utilisateurs : inchangés.
      expect(idOf('Mix partagé'), 'manifest-mix-partag-');
      expect(idOf('Été'), 'manifest--t-');
      expect(idOf('夜 2024'), 'manifest--2024');
    });

    test('truncated JSON, wrong types and foreign objects are refused without a type error', () {
      for (final String content in [
        '{"title": "Mix", "tracks": [{"title": "Ha',
        '[{"name": "Halo"',
        '{"title": 12, "tracks": []}',
        '{"title": "Mix", "tracks": "Halo"}',
        '{"title": "Mix", "tracks": [{"title": 4}]}',
        '{"name": "package", "dependencies": {}}',
      ]) {
        expect(() => _read('x.json', content), _throwsFormat(_damaged), reason: content);
      }
    });

    test('without any title it is still read: its vibe travels with it', () {
      final PlaylistManifest manifest = _read('x.json', '{"title": "Mix", "tracks": [], "vibeStyle": "retro"}').single;

      expect((manifest.title, manifest.vibeStyle), ('Mix', 'retro'));
      expect(manifest.tracks, isEmpty);
    });

    test('a playlist without title keeps the current message', () {
      expect(() => _read('x.json', '{"tracks": []}'), _throwsFormat('Titre de playlist manquant'));
    });
  });

  group('spotDL', () {
    test('a save file gives one playlist per list_name, ordered by list_position, nulls skipped', () {
      final List<PlaylistManifest> playlists = _read(
        'export.spotdl',
        jsonEncode([
          _song('Second', 'Jane Doe', list: 'Route', position: 2),
          null,
          _song('Calme', 'Ann', list: 'Nuit', position: 1),
          _song('Premier', 'Jane Doe', list: 'Route', position: 1),
          _song('Isolé', 'Bo'),
        ]),
      );

      expect(playlists.map((p) => p.title), ['Route', 'Nuit', 'export']);
      expect(_tracks(playlists[0]), [('Premier', 'Jane Doe', 'LP'), ('Second', 'Jane Doe', 'LP')]);
      expect(_tracks(playlists[1]), [('Calme', 'Ann', 'LP')]);
      expect(_tracks(playlists[2]), [('Isolé', 'Bo', 'LP')]);
    });

    test('the file order is kept when one list_position is missing', () {
      final PlaylistManifest manifest = _read(
        'x.spotdl',
        jsonEncode([
          _song('B', 'Jane Doe', list: 'Route', position: 2),
          _song('C', 'Jane Doe', list: 'Route'),
          _song('A', 'Jane Doe', list: 'Route', position: 1),
        ]),
      ).single;

      expect(manifest.tracks.map((t) => t.title), ['B', 'C', 'A']);
    });

    test('a sync file is read from its songs', () {
      final PlaylistManifest manifest = _read(
        'sync.spotdl',
        jsonEncode({
          'type': 'sync',
          'query': ['https://open.spotify.com/playlist/abc'],
          'songs': [_song('Halo', 'Beyoncé', list: 'Route', position: 1, album: 'I Am')],
        }),
      ).single;

      expect(manifest.title, 'Route');
      expect(_tracks(manifest), [('Halo', 'Beyoncé', 'I Am')]);
    });

    test('wrong types drop the title or leave the field empty, never a type error', () {
      final PlaylistManifest manifest = _read(
        'x.spotdl',
        jsonEncode([
          {'name': 42, 'artist': 'Jane Doe'},
          {'artist': 'Jane Doe'},
          {'name': '   ', 'artist': 'Jane Doe'},
          'texte',
          [1, 2],
          {
            'name': ' Halo ',
            'artist': 7,
            'artists': [3, ' Beyoncé ', 'Jay-Z'],
            'album_name': ['I Am'],
            'list_name': 5,
            'list_position': 'un',
          },
          {'name': 'Seul', 'artists': 'Beyoncé'},
        ]),
      ).single;

      expect(manifest.title, 'x');
      expect(_tracks(manifest), [('Halo', 'Beyoncé', null), ('Seul', '', null)]);
    });
  });

  group('M3U', () {
    test('a spotDL playlist keeps the EXTINF artist when it leads the file artists', () {
      final PlaylistManifest manifest = _read(
        'Night drive.m3u8',
        '#EXTM3U\r\n#EXTINF:215,Jane Doe - Night Drive\r\nJane Doe, Sam Lee - Night Drive.mp3\r\n',
      ).single;

      expect(manifest.title, 'Night drive');
      expect(_tracks(manifest), [('Night Drive', 'Jane Doe', null)]);
    });

    test('on a compilation the first artist of the file name replaces the album artist', () {
      final PlaylistManifest manifest = _read(
        'x.m3u',
        '#EXTM3U\n'
            '#EXTINF:215,Various Artists - Night Drive\n'
            'Jane Doe, Sam Lee - Night Drive.mp3\n'
            '#EXTINF:180,Various Artists - Part: "One" / Two?\n'
            "Ann - Part- 'One'  Two.mp3\n",
      ).single;

      expect(_titleArtist(manifest), [('Night Drive', 'Jane Doe'), ('Part: "One" / Two?', 'Ann')]);
    });

    test('a comma inside the artist name is not a separator', () {
      final PlaylistManifest manifest = _read(
        'x.m3u',
        '#EXTM3U\n#EXTINF:1,Tyler, The Creator - X\nTyler, The Creator, Kali Uchis - X.mp3\n',
      ).single;

      expect(_titleArtist(manifest), [('X', 'Tyler, The Creator')]);
    });

    test('the EXTINF artist stays when the file name says something else', () {
      final PlaylistManifest manifest = _read(
        'x.m3u',
        '#EXTM3U\n'
            '#EXTINF:1,AC/DC - Thunderstruck\nACDC - Thunderstruck.mp3\n'
            '#EXTINF:1,Jane Doe - Night Drive\nD:\\Musique\\07 - Night Drive.mp3\n'
            '#EXTINF:1,Jane Doe - Song - Remastered\n01 - Jane Doe, Sam Lee - Song - Remastered.mp3\n'
            '#EXTINF:1,Ann - Blue\nabc123.mp3\n',
      ).single;

      expect(_titleArtist(manifest), [
        ('Thunderstruck', 'AC/DC'),
        ('Night Drive', 'Jane Doe'),
        ('Song - Remastered', 'Jane Doe'),
        ('Blue', 'Ann'),
      ]);
    });

    test('an EXTINF without artist takes it from the file name when the title matches', () {
      final PlaylistManifest manifest = _read(
        'x.m3u',
        '#EXTM3U\n'
            '#EXTINF:1,Night Drive\nJane Doe, Sam Lee - Night Drive.mp3\n'
            '#EXTINF:1,Blue\nblue.mp3\n',
      ).single;

      expect(_titleArtist(manifest), [('Night Drive', 'Jane Doe'), ('Blue', '')]);
    });

    test('without EXTINF the file name gives artist and title', () {
      final PlaylistManifest manifest = _read(
        'vieux.m3u',
        'C:\\Users\\moi\\Music\\01 - Jane Doe - Night Drive.mp3\n'
            '/sdcard/Music/1. Halo.flac\n'
            '02 Ann - Blue.m4a\n'
            'Nena - 99 Luftballons.mp3\n'
            '99 Luftballons.mp3\n'
            '22.mp3\n'
            'Daft Punk - Discovery - 03 - Digital Love.mp3\n'
            '#1 Dads - So Soldier.mp3\n'
            'file:///storage/Music/Jane%20Doe%20-%20Caf%C3%A9.mp3\n'
            'https://radio.example/stream\n',
      ).single;

      expect(_titleArtist(manifest), [
        ('Night Drive', 'Jane Doe'),
        ('Halo', ''),
        ('Blue', 'Ann'),
        ('99 Luftballons', 'Nena'),
        ('99 Luftballons', ''),
        ('22', ''),
        ('Digital Love', 'Daft Punk'),
        ('So Soldier', '#1 Dads'),
        ('Café', 'Jane Doe'),
      ]);
    });

    test('an EXTINF followed by a web address or by nothing is still a title', () {
      final PlaylistManifest manifest = _read(
        'x.m3u',
        '#EXTINF:1,Jane Doe - Live\nhttps://radio.example/a%20-%20b\n#EXTINF:1,Ann - Last\n',
      ).single;

      expect(_titleArtist(manifest), [('Live', 'Jane Doe'), ('Last', 'Ann')]);
    });

    test('#PLAYLIST names the playlist, whatever the extension', () {
      final PlaylistManifest manifest =
          _read('x.m3u.txt', '#EXTM3U\n#PLAYLIST:Route de nuit\n#EXTINF:1,Ann - Blue\nAnn - Blue.mp3\n').single;

      expect(manifest.title, 'Route de nuit');
    });
  });

  group('CSV', () {
    test('a Tune My Music file gives one playlist per playlist name, artists rows skipped', () {
      final List<PlaylistManifest> playlists = _read(
        'My library.csv',
        'Track name,Artist name,Album,Playlist name,Type,ISRC\r\n'
            'Halo,Beyoncé,I Am,Route,Playlist,USSM1\r\n'
            '"September","Earth, Wind & Fire"\r\n'
            'Blue,"Earth, Wind & Fire",,Nuit,Playlist,\r\n'
            ',Daft Punk,,Nuit,Artist,\r\n'
            'Daft Punk,,,Route,Artist,\r\n'
            '\r\n'
            'Teardrop,Massive Attack,Mezzanine,Route,Playlist,,extra\r\n',
      );

      expect(playlists.map((p) => p.title), ['Route', 'My library', 'Nuit']);
      expect(_tracks(playlists[0]), [('Halo', 'Beyoncé', 'I Am'), ('Teardrop', 'Massive Attack', 'Mezzanine')]);
      expect(_tracks(playlists[1]), [('September', 'Earth, Wind & Fire', null)]);
      expect(_tracks(playlists[2]), [('Blue', 'Earth, Wind & Fire', null)]);
    });

    test('Title, Artist, Album after a BOM: without a playlist column, the file name is the title', () {
      final PlaylistManifest manifest = _readBytes('nouveaux_titres.csv', [
        0xEF, 0xBB, 0xBF, //
        ...utf8.encode('Title,Artist,Album\r\n"Stay, Don\'t Go",Zoé,Été\r\nHalo,Ann,\r\n'),
      ]).single;

      expect(manifest.title, 'nouveaux_titres');
      expect(_tracks(manifest), [('Stay, Don\'t Go', 'Zoé', 'Été'), ('Halo', 'Ann', null)]);
    });

    test('a French Excel file: semicolons, Windows-1252 and accented headers', () {
      final PlaylistManifest manifest = _readBytes(
        'Mes titres.csv',
        _windows1252('TITRE;Artiste;Album\r\nCœur d\'artichaut;Zoé;5 €\r\nL’été;Ann;\r\n;;\r\n'),
      ).single;

      expect(manifest.title, 'Mes titres');
      expect(_tracks(manifest), [('Cœur d\'artichaut', 'Zoé', '5 €'), ('L’été', 'Ann', null)]);
    });

    test('quotes, separators and line breaks inside a field', () {
      final PlaylistManifest manifest = _read(
        'x.csv',
        'Title\tArtist\n"Say ""Hello""\tnow"\t"Jane\nDoe"\n12" Mix\tAnn\n',
      ).single;

      expect(_titleArtist(manifest), [('Say "Hello"\tnow', 'Jane\nDoe'), ('12" Mix', 'Ann')]);
    });

    test('Exportify columns: only the first of the ; separated artists is kept', () {
      final PlaylistManifest manifest = _read(
        'x.csv',
        '"Track URI","Track Name","Artist URI(s)","Artist Name(s)","Album Name"\n'
            '"spotify:track:1","Halo","spotify:artist:1","Beyoncé;Jay-Z","I Am"\n',
      ).single;

      expect(_tracks(manifest), [('Halo', 'Beyoncé', 'I Am')]);
    });

    test('without header the columns are title, artist, album, playlist', () {
      final List<PlaylistManifest> playlists = _read('x.csv', 'Halo;Beyoncé;I Am;Route\nBlue;Ann\n');

      expect(playlists.map((p) => p.title), ['Route', 'x']);
      expect(_tracks(playlists[0]), [('Halo', 'Beyoncé', 'I Am')]);
      expect(_tracks(playlists[1]), [('Blue', 'Ann', null)]);
    });

    test('a quote in the middle of the first line does not hide the separator', () {
      final PlaylistManifest manifest = _read('x.csv', '12" Mix,Ann\nTeardrop,Bo\n').single;

      expect(_titleArtist(manifest), [('12" Mix', 'Ann'), ('Teardrop', 'Bo')]);
    });

    test('a single column without header is Artist - Title', () {
      final PlaylistManifest manifest = _read('x.csv.txt', 'Jane Doe - Night Drive\nHalo\n').single;

      expect(_titleArtist(manifest), [('Night Drive', 'Jane Doe'), ('Halo', '')]);
    });

    test('a CSV renamed .txt is recognised by its header', () {
      final PlaylistManifest manifest = _read('x.txt', 'Track name,Artist name\nHalo,Beyoncé\n').single;

      expect(manifest.title, 'x');
      expect(_titleArtist(manifest), [('Halo', 'Beyoncé')]);
    });
  });

  group('TXT', () {
    test('one title per line, leading numbers, comments and dashes of every length', () {
      final PlaylistManifest manifest = _read(
        'titres.txt',
        '# ma liste\r\n'
            '1. Jane Doe - Night Drive\r\n'
            '\r\n'
            '02 Ann – Blue\r\n'
            '3) Bo — Red\r\n'
            'Nena - 99 Luftballons\r\n'
            '99 Luftballons\r\n'
            '22\r\n'
            'Tyler, The Creator - Song - Remastered\r\n'
            '[NCS] Zed - Intro\r\n'
            '05 - Ann - Green.mp3\r\n',
      ).single;

      expect(manifest.title, 'titres');
      expect(_titleArtist(manifest), [
        ('Night Drive', 'Jane Doe'),
        ('Blue', 'Ann'),
        ('Red', 'Bo'),
        ('99 Luftballons', 'Nena'),
        ('99 Luftballons', ''),
        ('22', ''),
        ('Song - Remastered', 'Tyler, The Creator'),
        ('Intro', '[NCS] Zed'),
        ('Green', 'Ann'),
      ]);
    });

    test('a list starting with a bracket is not mistaken for JSON', () {
      final PlaylistManifest manifest = _read('x.txt', '[NCS] Zed - Intro\n').single;

      expect(_titleArtist(manifest), [('Intro', '[NCS] Zed')]);
    });
  });

  test('every accepted extension is listed', () {
    expect(kPlaylistFileExtensions, {'json', 'spotdl', 'm3u', 'm3u8', 'csv', 'txt'});
  });
}
