/// Journal des erreurs (D59) : local, lu et copié par l'utilisateur, jamais envoyé.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart' show SqliteException;

/// Note une erreur. Appelable de partout : ne lève jamais et ne fait pas attendre.
void recordError(String place, Object error, [StackTrace? stack]) => ErrorJournal.instance.record(place, error, stack);

class ErrorEntry {
  const ErrorEntry({
    required this.date,
    required this.place,
    required this.message,
    this.stack = const [],
    this.count = 1,
  });

  factory ErrorEntry._fromJson(Map<String, dynamic> json) => ErrorEntry(
        date: DateTime.parse(json['d'] as String),
        place: json['p'] as String,
        message: json['m'] as String,
        stack: (json['s'] as List<dynamic>).cast<String>().toList(),
        count: json['n'] as int,
      );

  /// Dernière fois que l'erreur est survenue.
  final DateTime date;
  final String place;
  final String message;
  final List<String> stack;
  final int count;

  bool _sameAs(ErrorEntry other) => place == other.place && message == other.message;

  /// [later] répète cette erreur : sa date, et les deux compteurs.
  ErrorEntry _repeatedBy(ErrorEntry later) =>
      ErrorEntry(date: later.date, place: place, message: message, stack: later.stack, count: count + later.count);

  Map<String, Object> _toJson() => {'d': date.toIso8601String(), 'p': place, 'm': message, 's': stack, 'n': count};
}

class ErrorJournal {
  ErrorJournal({Future<Directory> Function()? directory, DateTime Function()? clock})
      : _directory = directory ?? getApplicationSupportDirectory,
        _clock = clock ?? DateTime.now;

  /// Celui de [recordError] ; remplaçable en test.
  static ErrorJournal instance = ErrorJournal();

  static const int maxEntries = 200;
  static const int _maxStackLines = 6;

  final Future<Directory> Function() _directory;
  final DateTime Function() _clock;

  // De la plus ancienne à la plus récente.
  final List<ErrorEntry> _entries = [];
  File? _file;
  Future<void>? _opened;
  Future<void>? _writes;
  bool _writePending = false;

  void record(String place, Object error, [StackTrace? stack]) {
    try {
      final String? message = describeError(error);
      if (message == null) return;
      final StackTrace? trace = stack ?? (error is Error ? error.stackTrace : null);
      _append(
        _entries,
        ErrorEntry(
          date: _clock(),
          place: place,
          message: message,
          stack: [
            ...'${trace ?? ''}'
                .split('\n')
                .where((line) => line.contains('package:playlist_app/'))
                .take(_maxStackLines)
                .map((line) => line.trim()),
          ],
        ),
      );
      _trim();
      _save();
    } catch (_) {
      // Le journal ne doit jamais ajouter une erreur à celle qu'il note.
    }
  }

  /// De la plus récente à la plus ancienne.
  Future<List<ErrorEntry>> read() async {
    await _open();
    return _entries.reversed.toList();
  }

  Future<void> clear() async {
    await _open();
    _entries.clear();
    _save();
    await flush();
  }

  /// Attend les écritures en cours.
  Future<void> flush() async => _writes;

  static void _append(List<ErrorEntry> entries, ErrorEntry entry) {
    if (entries.isNotEmpty && entries.last._sameAs(entry)) {
      entries.last = entries.last._repeatedBy(entry);
    } else {
      entries.add(entry);
    }
  }

  void _trim() {
    if (_entries.length > maxEntries) _entries.removeRange(0, _entries.length - maxEntries);
  }

  // Ouvert à la première erreur ou à la première lecture : rien au démarrage.
  Future<void> _open() => _opened ??= _load();

  Future<void> _load() async {
    final List<ErrorEntry> saved = [];
    try {
      final File file = File('${(await _directory()).path}/journal_erreurs.jsonl');
      _file = file;
      if (!await file.exists()) return;
      for (final String line in utf8.decode(await file.readAsBytes(), allowMalformed: true).split('\n')) {
        try {
          saved.add(ErrorEntry._fromJson(jsonDecode(line) as Map<String, dynamic>));
        } catch (_) {
          // Ligne abîmée : les autres restent lisibles.
        }
      }
    } catch (_) {
      // Dossier indisponible ou fichier illisible : on garde ce qui est en mémoire.
    }
    // Ce qui est arrivé pendant la lecture vient après.
    final List<ErrorEntry> meanwhile = [..._entries];
    _entries
      ..clear()
      ..addAll(saved);
    for (final ErrorEntry entry in meanwhile) {
      _append(_entries, entry);
    }
    _trim();
  }

  // Une écriture à la fois ; une seule en attente suffit, elle prendra tout.
  void _save() {
    if (_writePending) return;
    _writePending = true;
    _writes = (_writes ?? _open()).then((_) => _write());
  }

  Future<void> _write() async {
    try {
      await _open();
      _writePending = false;
      final File? file = _file;
      if (file == null) return;
      final String content = _entries.map((entry) => '${jsonEncode(entry._toJson())}\n').join();
      // Écrit à côté puis renommé : une app tuée ne laisse pas un fichier à moitié.
      final File temporary = File('${file.path}.tmp');
      await temporary.writeAsString(content, flush: true);
      await temporary.rename(file.path);
    } catch (_) {
      // Disque plein, par exemple : la prochaine erreur réessaiera.
      _writePending = false;
    }
  }
}

const int _maxMessageLength = 300;

/// Type et message sans rien de personnel (ni chemin, ni titre, ni compte), ou
/// null si ce n'est pas une erreur de l'app. Dans le doute, on retire.
String? describeError(Object error) {
  try {
    Object cause = error;
    while (cause is DriftRemoteException) {
      cause = cause.remoteCause;
    }
    return switch (cause) {
      // Hors ligne, délai dépassé, annulation.
      SocketException() || HandshakeException() || HttpException() => null,
      DioException() => _describeDio(cause),
      SqliteException() => _truncate(
          'SqliteException(${cause.extendedResultCode}): ${_clean(cause.message)}'
          '${cause.causingStatement == null ? '' : ' — SQL : ${_cleanSql(cause.causingStatement!)}'}',
        ),
      // `source` (le texte lu) n'est jamais repris.
      FormatException() => _truncate('FormatException: ${_clean(cause.message)}'),
      FileSystemException() => _truncate(
          '${cause.runtimeType}: ${_clean(cause.message)} ${_placeholder(cause.path ?? '')}'
          '${cause.osError == null ? '' : ' (${_clean(cause.osError!.message)}, errno ${cause.osError!.errorCode})'}',
        ),
      // `details` peut tout contenir.
      PlatformException() => _truncate('PlatformException(${_clean(cause.code)}): ${_clean(cause.message ?? '')}'),
      String() => _clean(cause),
      _ => _describeOther(cause),
    };
  } catch (_) {
    return '${error.runtimeType}';
  }
}

String? _describeDio(DioException error) {
  final bool unreadable = error.error is FormatException || error.error is TypeError;
  if (error.type == DioExceptionType.cancel || (error.response == null && !unreadable)) return null;
  final int? status = error.response?.statusCode;
  final String reason = unreadable || status == null || status < 400 ? 'réponse illisible' : 'HTTP $status';
  return 'DioException: $reason (${error.requestOptions.uri.host})';
}

String _describeOther(Object error) {
  final String type = '${error.runtimeType}';
  final String message = _clean('$error');
  // Type privé (`_Exception`…) ou déjà annoncé par le message.
  return _truncate(type.startsWith('_') || message.startsWith(type) ? message : '$type: $message');
}

String _truncate(String text) => text.length <= _maxMessageLength ? text : '${text.substring(0, _maxMessageLength)}…';

const String _extensions = 'mp3|m4a|aac|flac|wav|ogg|opus|wma|aiff|alac|amr|mid|mp4|mov|m4v|webm|mkv|3gp|'
    'jpg|jpeg|png|webp|gif|bmp|heic|json|m3u8|m3u|lrc|txt|db|sqlite|apk|zip|giga|part|tmp';

final RegExp _extension = RegExp('\\.($_extensions)(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true);

/// Début d'un chemin absolu, segments avec espaces et accents compris.
final RegExp _pathStart = RegExp(
  r'(?<![\p{L}\p{N}_.])(?:file:/|content:/|[A-Za-z]:[\\/]|\\\\|/(?=[^/]+/|storage|data|sdcard|mnt))',
  unicode: true,
);

/// « ‹fichier .mp3› » : l'extension seule.
String _placeholder(String path) {
  final Iterable<RegExpMatch> found = _extension.allMatches(path);
  return found.isEmpty ? '‹fichier›' : '‹fichier .${found.last.group(1)!.toLowerCase()}›';
}

String _hidePaths(String text) {
  String result = text;
  final Match? start = _pathStart.firstMatch(result);
  if (start != null) {
    final String rest = result.substring(start.start);
    final Iterable<RegExpMatch> found = _extension.allMatches(rest);
    // Sans extension connue, rien ne dit où le chemin finit : jusqu'au bout.
    int end = found.isEmpty ? rest.length : found.last.end;
    if (rest.substring(end).contains(RegExp(r'[\\/]'))) end = rest.length;
    result = result.substring(0, start.start) + _placeholder(rest.substring(0, end)) + rest.substring(end);
  }
  // Nom de fichier sans dossier : c'est souvent « Artiste - Titre », et on ne
  // sait pas où il commence.
  final Iterable<RegExpMatch> bare =
      _extension.allMatches(result).where((m) => !result.substring(0, m.start).endsWith('‹fichier '));
  if (bare.isNotEmpty) result = _placeholder(bare.last.group(0)!) + result.substring(bare.last.end);
  return result;
}

/// De la première marque ouvrante à la dernière fermante (ou à la fin).
final List<RegExp> _quoted = [
  RegExp(r'«(?:.*»|.*$)'),
  RegExp(r"(?<![\p{L}\p{N}])'(?:.*'(?![\p{L}\p{N}])|.*$)", unicode: true),
  RegExp(r'"(?:.*"|.*$)'),
  RegExp(r'“(?:.*”|.*$)'),
  RegExp(r'‘(?:.*’(?![\p{L}\p{N}])|.*$)', unicode: true),
  RegExp(r'`(?:.*`|.*$)'),
];

/// Première ligne, sans adresse complète, chemin, courriel ni texte cité.
String _clean(String text) {
  String result = text.trim().split(RegExp(r'[\r\n]')).first;
  result = result.split(RegExp(r',?\s*parameters:')).first;
  // Fichiers du code (assertions de Flutter) : rien de personnel.
  result = result.replaceAllMapped(RegExp(r"'(package:[^'\s]+)'"), (m) => m[1]!);
  result = result.replaceAllMapped(
    RegExp(r'''https?://(?:[^\s/?#'"]*@)?([^\s/?#:'"]+)[^\s'"]*'''),
    (m) => m[1]!,
  );
  result = _hidePaths(result);
  result = result.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '‹adresse›');
  result = result.replaceAllMapped(RegExp('[\'"]?(‹fichier[^›]*›)[\'"]?'), (m) => m[1]!);
  for (final RegExp quoted in _quoted) {
    result = result.replaceAll(quoted, '« … »');
  }
  return _truncate(result);
}

/// L'ordre SQL garde ses noms de colonnes, pas ses valeurs écrites en dur.
String _cleanSql(String sql) => sql
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r"'(?:.*'|.*$)"), '…')
    .replaceAll(RegExp(r'"(?![A-Za-z_][A-Za-z0-9_]*")[^"]*"(?=\W|$)'), '…');
