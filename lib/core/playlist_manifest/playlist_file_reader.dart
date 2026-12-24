import 'dart:convert';
import 'dart:typed_data';

import '../identity/track_match_key.dart';
import 'manifest_track_ref.dart';
import 'playlist_manifest.dart';

/// Extensions acceptées, en minuscules et sans point.
const Set<String> kPlaylistFileExtensions = {'json', 'spotdl', 'm3u', 'm3u8', 'csv', 'txt'};

const String _damaged = 'Ce fichier est abîmé ou n\'est pas une playlist.';
const String _noTrack = 'Aucun titre trouvé dans ce fichier.';

/// Titre lu : [list] est le nom de sa playlist, [position] sa place dedans, quand le fichier les donne.
typedef _Entry = ({String? list, int? position, ManifestTrackRef ref});

/// `[` seul ne suffit pas : « [NCS] Artiste - Titre » ouvre aussi une liste en texte.
final RegExp _jsonStart = RegExp(r'^(\{|\[\s*(\{|\]|null\b))');
final RegExp _controlCharacter = RegExp(r'[\x00-\x08\x0E-\x1F]');
final RegExp _pathSeparator = RegExp(r'[/\\]');
final RegExp _extension = RegExp(r'\.[A-Za-z0-9]{2,5}$');
final RegExp _audioExtension = RegExp(r'\.(mp3|m4a|flac|ogg|opus|wav|aac|wma)$', caseSensitive: false);
final RegExp _webAddress = RegExp(r'^https?://', caseSensitive: false);
final RegExp _dash = RegExp(r'\s[-–—]\s');
final RegExp _digitsOnly = RegExp(r'^\d{1,3}\.?$');

/// Un numéro n'est retiré que suivi d'un séparateur, ou commençant par zéro : « 99 Luftballons » reste entier.
final RegExp _trackNumber = RegExp(r'^(?:0\d{0,2}(?:\s*[.)\-–—_](?!\d)\s*|\s+)|[1-9]\d{0,2}\s*[.)\-–—]\s+)');

/// Playlists lues dans [bytes], dans l'ordre du fichier, jamais vide.
/// [FormatException] sinon, avec un message en français à afficher tel quel.
List<PlaylistManifest> readPlaylistFile({required String fileName, required Uint8List bytes}) {
  final String text = _decode(bytes);
  // Image, archive, musique… : Windows-1252 lit tout et en ferait des « titres ».
  if (_controlCharacter.hasMatch(text)) throw const FormatException(_damaged);
  final (String title, String format) = _titleAndFormat(fileName);
  final String start = text.trimLeft();

  // Le contenu d'abord : une messagerie renomme volontiers les fichiers.
  if (_jsonStart.hasMatch(start)) return _readJson(start, title);
  if (start.startsWith('#EXTM3U') || start.startsWith('#EXTINF')) return _readM3u(text, title);
  return switch (format) {
    'json' || 'spotdl' => _readJson(start, title),
    'm3u' || 'm3u8' => _readM3u(text, title),
    'csv' => _group(title, _readCsv(text)),
    _ => _group(title, _readTxt(text)),
  };
}

/// Windows-1252 de 0x80 à 0x9F (`’`, `œ`, `€`…) ; au-delà il se confond avec `latin1`.
const List<int> _windows1252 = [
  0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, //
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
];

String _decode(Uint8List bytes) {
  final bool bom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
  final Uint8List body = bom ? Uint8List.sublistView(bytes, 3) : bytes;
  try {
    return utf8.decode(body);
  } on FormatException {
    // Excel en français n'écrit pas en UTF-8.
    return String.fromCharCodes([for (final int b in body) b >= 0x80 && b < 0xA0 ? _windows1252[b - 0x80] : b]);
  }
}

/// Titre tiré du nom du fichier, et format donné par son extension la plus intérieure :
/// « x.csv.txt » est un CSV, « Night drive.spotdl.json » s'appelle « Night drive ».
(String, String) _titleAndFormat(String fileName) {
  String name = fileName.split(_pathSeparator).last.trim();
  String format = 'txt';
  while (true) {
    final int dot = name.lastIndexOf('.');
    final String extension = name.substring(dot + 1).toLowerCase();
    if (dot < 0 || !kPlaylistFileExtensions.contains(extension)) break;
    format = extension;
    name = name.substring(0, dot).trim();
  }
  return (name.isEmpty ? 'Playlist importée' : name, format);
}

/// Une playlist par nom (casse ignorée, comme son identifiant), dans l'ordre d'apparition.
List<PlaylistManifest> _group(String fallbackTitle, Iterable<_Entry> entries) {
  final Map<String, (String, List<_Entry>)> playlists = {};
  for (final _Entry entry in entries) {
    if (entry.ref.title.isEmpty) continue;
    final String? list = entry.list;
    final String title = list == null || list.isEmpty ? fallbackTitle : list;
    (playlists[title.toLowerCase()] ??= (title, [])).$2.add(entry);
  }
  if (playlists.isEmpty) throw const FormatException(_noTrack);
  return [
    for (final (String title, List<_Entry> group) in playlists.values)
      PlaylistManifest(
        id: 'file-${playlistTitleDigest(title)}',
        title: title,
        description: '',
        version: 1,
        tags: const [],
        vibeStyle: 'newOled',
        tracks: [for (final _Entry entry in _inListOrder(group)) entry.ref],
      ),
  ];
}

/// Ordre des `list_position` quand tous l'ont, sinon celui du fichier.
List<_Entry> _inListOrder(List<_Entry> entries) {
  if (entries.any((e) => e.position == null)) return entries;
  // `sort` n'est pas stable : la place dans le fichier départage les égalités.
  final List<(int, _Entry)> indexed = entries.indexed.toList()
    ..sort((a, b) {
      final int byPosition = a.$2.position!.compareTo(b.$2.position!);
      return byPosition != 0 ? byPosition : a.$1.compareTo(b.$1);
    });
  return [for (final (_, _Entry entry) in indexed) entry];
}

List<PlaylistManifest> _readJson(String text, String title) {
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const FormatException(_damaged);
  }
  if (json is List) return _group(title, _spotdlSongs(json)); // `spotdl save`
  if (json is Map<String, dynamic>) {
    if (json.containsKey('tracks')) {
      try {
        return [PlaylistManifest.fromJson(json)];
      } on TypeError {
        // `fromJson` convertit sans vérifier : un champ du mauvais type vient d'un fichier retouché.
        throw const FormatException(_damaged);
      }
    }
    final Object? songs = json['songs']; // `spotdl sync`
    if (songs is List) return _group(title, _spotdlSongs(songs));
  }
  throw const FormatException(_damaged);
}

String? _text(Object? value) => value is String && value.trim().isNotEmpty ? value.trim() : null;

Iterable<_Entry> _spotdlSongs(List<dynamic> songs) sync* {
  for (final Object? song in songs) {
    if (song is! Map) continue;
    final Object? artists = song['artists'];
    final Object? position = song['list_position'];
    yield (
      list: _text(song['list_name']),
      position: position is int ? position : null,
      ref: ManifestTrackRef(
        title: _text(song['name']) ?? '',
        // L'artiste principal seul : le dégrisage exige une égalité exacte.
        artist: _text(song['artist']) ?? (artists is List ? artists.map(_text).nonNulls.firstOrNull : null) ?? '',
        album: _text(song['album_name']),
      ),
    );
  }
}

List<PlaylistManifest> _readM3u(String text, String fileTitle) {
  final List<_Entry> entries = [];
  String title = fileTitle;
  String? info; // `#EXTINF` en attente de sa ligne de fichier

  void add(String? path) {
    entries.add((list: null, position: null, ref: _m3uTrack(info, path)));
    info = null;
  }

  for (final String raw in const LineSplitter().convert(text)) {
    final String line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      if (info != null) add(null);
      final int comma = line.indexOf(',');
      info = comma < 0 ? null : _text(line.substring(comma + 1));
    } else if (line.startsWith('#PLAYLIST:')) {
      title = _text(line.substring('#PLAYLIST:'.length)) ?? title;
    } else if (!line.startsWith('#') || (!line.startsWith('#EXT') && _audioExtension.hasMatch(line))) {
      // Un artiste peut commencer par `#` (« #1 Dads ») : un fichier audio n'est pas un commentaire.
      add(line);
    }
  }
  if (info != null) add(null);
  return _group(title, entries);
}

/// `#EXTINF` donne l'artiste de l'ALBUM, le nom de fichier de spotDL les artistes du titre.
ManifestTrackRef _m3uTrack(String? info, String? path) {
  final String? name = path == null ? null : _fileName(path);
  if (info == null) return name == null ? const ManifestTrackRef(title: '', artist: '') : _fromFileName(name);

  final int dash = info.indexOf(' - ');
  final String artist = dash < 0 ? '' : info.substring(0, dash).trim();
  final String title = dash < 0 ? info : info.substring(dash + 3).trim();
  final String? fileArtists = name == null ? null : _artistsBefore(name, title);
  if (fileArtists == null) return ManifestTrackRef(title: title, artist: artist);

  final String expected = _spotdlSafe(artist).toLowerCase();
  final String found = fileArtists.toLowerCase();
  final bool leads = artist.isNotEmpty && (found == expected || found.startsWith('$expected, '));
  // Sinon une compilation (« Various Artists ») : le premier artiste du fichier.
  return ManifestTrackRef(title: title, artist: leads ? artist : fileArtists.split(', ').first);
}

/// Nom de fichier sans dossiers ni extension ; `null` pour une adresse web, qui n'en donne pas.
String? _fileName(String path) {
  if (_webAddress.hasMatch(path)) return null;
  String name = path.split(_pathSeparator).last;
  if (path.startsWith('file:')) {
    try {
      name = Uri.decodeComponent(name);
    } on ArgumentError {
      // « % » isolé : nom laissé tel quel.
    } on FormatException {
      // Octets qui ne sont pas de l'UTF-8 : idem.
    }
  }
  return name.replaceFirst(_extension, '').trim();
}

/// Ce que spotDL fait d'un nom avant de l'écrire dans un nom de fichier.
String _spotdlSafe(String value) =>
    value.replaceAll('"', '\'').replaceAll(':', '-').replaceAll(RegExp(r'[/\\?*|<>]'), '').trim();

/// Artistes d'un nom « Artistes - [title] », `null` s'il n'a pas cette forme.
String? _artistsBefore(String name, String title) {
  final String safe = _spotdlSafe(name);
  final String suffix = ' - ${_spotdlSafe(title)}';
  final int start = safe.length - suffix.length;
  if (start <= 0 || safe.substring(start).toLowerCase() != suffix.toLowerCase()) return null;
  final String artists = safe.substring(0, start).replaceFirst(_trackNumber, '').trim();
  // « 07 - Titre » : un numéro de piste, pas un artiste.
  return artists.isEmpty || _digitsOnly.hasMatch(artists) ? null : artists;
}

/// Sans `#EXTINF` : « Titre », « Artiste - Titre » ou « Artiste - … - Titre ».
ManifestTrackRef _fromFileName(String name) {
  final List<String> parts = name.replaceFirst(_trackNumber, '').split(' - ');
  return ManifestTrackRef(title: parts.last.trim(), artist: parts.length > 1 ? parts.first.trim() : '');
}

/// Une ligne « Artiste - Titre » ; sans tiret entouré d'espaces, un titre seul.
_Entry _fromLine(String line) {
  // L'extension : la liste peut être celle des fichiers d'un dossier.
  final String text = line.replaceFirst(_trackNumber, '').replaceFirst(_audioExtension, '').trim();
  final Match? dash = _dash.firstMatch(text);
  return (
    list: null,
    position: null,
    ref: ManifestTrackRef(
      title: dash == null ? text : text.substring(dash.end).trim(),
      artist: dash == null ? '' : text.substring(0, dash.start).trim(),
    ),
  );
}

Iterable<_Entry> _readTxt(String text) {
  final List<String> lines = [
    for (final String line in const LineSplitter().convert(text))
      if (line.trim().isNotEmpty) line.trim(),
  ];
  if (lines.isEmpty) return const [];
  final List<List<String>> first = _csvRows(lines.first);
  if (first.isNotEmpty) {
    final List<int> columns = _columns(first.first);
    if (columns[0] >= 0 && columns[1] >= 0) return _readCsv(text);
  }
  return [
    for (final String line in lines)
      if (!line.startsWith('#')) _fromLine(line),
  ];
}

/// Noms d'en-tête reconnus, repliés : titre, artiste, album, playlist, type.
const List<List<String>> _columnNames = [
  ['trackname', 'track', 'title', 'titre', 'song', 'songname', 'name', 'morceau', 'chanson'],
  ['artistname', 'artistnames', 'artist', 'artists', 'artiste', 'artistes'],
  ['album', 'albumname'],
  ['playlistname', 'playlist'],
  ['type'],
];

/// Place de chacune des [_columnNames] dans l'en-tête, -1 si absente.
List<int> _columns(List<String> header) {
  final List<String> names = [
    for (final String cell in header) foldDiacritics(cell).replaceAll(RegExp(r'[^a-z0-9]'), ''),
  ];
  return [
    for (final List<String> aliases in _columnNames)
      aliases.map(names.indexOf).firstWhere((i) => i >= 0, orElse: () => -1),
  ];
}

String _cell(List<String> row, int column) => column >= 0 && column < row.length ? row[column] : '';

Iterable<_Entry> _readCsv(String text) {
  final List<List<String>> rows = _csvRows(text);
  if (rows.isEmpty) return const [];
  List<int> columns = _columns(rows.first);
  final bool hasHeader = columns[0] >= 0;
  if (!hasHeader) {
    if (rows.first.length == 1) return rows.map((row) => _fromLine(row.first));
    columns = const [0, 1, 2, 3, -1];
  }
  final [int title, int artist, int album, int playlist, int type] = columns;
  return [
    for (final List<String> row in rows.skip(hasHeader ? 1 : 0))
      // Tune My Music liste aussi les artistes suivis : ce ne sont pas des titres.
      if (_cell(row, type).toLowerCase() != 'artist')
        (
          list: _cell(row, playlist),
          position: null,
          ref: ManifestTrackRef(
            title: _cell(row, title),
            // Exportify sépare les artistes par « ; » ; une virgule peut faire partie d'un nom.
            artist: _cell(row, artist).split(';').first.trim(),
            album: _text(_cell(row, album)),
          ),
        ),
  ];
}

/// Le séparateur le plus fréquent de la première ligne hors guillemets ; vide s'il n'y en a aucun
/// (une seule colonne : les virgules des lignes suivantes font partie du texte).
String _separatorOf(String text) {
  final Map<String, int> counts = {',': 0, ';': 0, '\t': 0};
  bool quoted = false;
  bool cellStart = true; // un guillemet n'ouvre une citation qu'en début de cellule, comme dans [_csvRows]
  bool started = false;
  for (int i = 0; i < text.length; i++) {
    final String char = text[i];
    if (quoted) {
      if (char != '"') continue;
      if (i + 1 < text.length && text[i + 1] == '"') {
        i++;
      } else {
        quoted = false;
      }
      continue;
    }
    if (char == '\n' || char == '\r') {
      if (started) break;
      continue;
    }
    started = true;
    if (char == '"' && cellStart) quoted = true;
    final bool separates = counts.containsKey(char);
    if (separates) counts[char] = counts[char]! + 1;
    cellStart = separates || (cellStart && char == ' ');
  }
  final MapEntry<String, int> best = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
  return best.value == 0 ? '' : best.key;
}

/// Lignes d'un CSV, cellules nettoyées, lignes vides écartées.
List<List<String>> _csvRows(String text) {
  final String separator = _separatorOf(text);
  final List<List<String>> rows = [];
  List<String> row = [];
  final StringBuffer field = StringBuffer();
  bool quoted = false;

  void endField() {
    row.add(field.toString().trim());
    field.clear();
  }

  void endRow() {
    endField();
    if (row.any((cell) => cell.isNotEmpty)) rows.add(row);
    row = [];
  }

  for (int i = 0; i < text.length; i++) {
    final String char = text[i];
    if (quoted) {
      if (char != '"') {
        field.write(char);
      } else if (i + 1 < text.length && text[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (char == '"' && field.toString().trim().isEmpty) {
      // Un guillemet au milieu d'une cellule (12" Mix) reste du texte.
      field.clear();
      quoted = true;
    } else if (char == separator) {
      endField();
    } else if (char == '\n' || char == '\r') {
      endRow(); // en CRLF, le `\n` ne donne qu'une ligne vide, écartée
    } else {
      field.write(char);
    }
  }
  endRow();
  return rows;
}
