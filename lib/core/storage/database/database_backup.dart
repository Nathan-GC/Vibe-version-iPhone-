import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/common.dart' show CommonDatabase;

/// Dossier des copies, à côté de la base puis dans le dossier externe de l'app.
const String _folder = 'sauvegardes';

/// Début du nom des dossiers temporaires, le temps d'une copie.
const String _staging = 'copie-';

/// Nombre de versions conservées à côté de la base.
const int _keptVersions = 2;

final RegExp _backupName = RegExp(r'^playlist_app-v(\d+)\.sqlite$');

/// Copie la base dans `sauvegardes/playlist_app-v<version>.sqlite` avant sa
/// mise à jour vers [targetVersion] — rien pour une base neuve, à jour ou en
/// mémoire. Appelée dans l'isolate de la base (ni plugin, ni Riverpod).
///
/// Une copie existante n'est jamais réécrite : une base abîmée depuis ne doit
/// pas remplacer une bonne copie. Toute erreur (disque plein, dossier
/// impossible) est notée et l'ouverture continue.
void backupBeforeUpgrade(CommonDatabase database, {required int targetVersion}) {
  try {
    final int version = database.userVersion;
    if (version <= 0 || version >= targetVersion) return;
    final String path =
        database.select('PRAGMA database_list').firstWhere((row) => row['name'] == 'main')['file'] as String;
    if (path.isEmpty) return;

    final Directory folder = Directory('${File(path).parent.path}/$_folder')..createSync();
    final File backup = File('${folder.path}/playlist_app-v$version.sqlite');
    if (!backup.existsSync()) _copy(database, backup, version);
    _prune(folder);
  } catch (error) {
    debugPrint('Copie de la base avant mise à jour impossible : $error');
  }
}

void _copy(CommonDatabase database, File backup, int version) {
  // Dossier temporaire unique, puis renommage : l'app et la tâche de fond
  // peuvent copier en même temps, et une copie inachevée ne doit jamais porter
  // le nom définitif.
  final Directory staging = backup.parent.createTempSync(_staging);
  try {
    final String copy = '${staging.path}/copie.sqlite';
    // Contrairement à une copie du fichier, lit aussi le journal WAL.
    database.execute('VACUUM INTO ?', [copy]);
    // L'autre connexion a pu migrer entre la lecture de la version et la copie :
    // une base déjà migrée ne doit pas prendre le nom de l'ancienne version.
    database.execute('ATTACH DATABASE ? AS copie', [copy]);
    final Object? copiedVersion;
    try {
      copiedVersion = database.select('PRAGMA copie.user_version').single['user_version'];
    } finally {
      database.execute('DETACH DATABASE copie');
    }
    if (copiedVersion == version && !backup.existsSync()) File(copy).renameSync(backup.path);
  } finally {
    staging.deleteSync(recursive: true);
  }
}

/// Ne garde que les dernières versions, et retire ce qu'une copie interrompue
/// (app tuée) a laissé.
void _prune(Directory folder) {
  final List<FileSystemEntity> entries = folder.listSync();
  for (final Directory leftover in entries.whereType<Directory>()) {
    if (_nameOf(leftover).startsWith(_staging)) leftover.deleteSync(recursive: true);
  }
  final List<(int, File)> backups = [
    for (final File file in entries.whereType<File>())
      if (_versionOf(file) case final int version) (version, file),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  for (final (_, File file) in backups.skip(_keptVersions)) {
    file.deleteSync();
  }
}

// L'adresse d'un dossier finit par « / » : son dernier morceau est vide.
String _nameOf(FileSystemEntity entry) => entry.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);

/// Version d'une copie d'après son nom, null pour tout autre fichier.
int? _versionOf(File file) {
  final String? digits = _backupName.firstMatch(_nameOf(file))?.group(1);
  return digits == null ? null : int.parse(digits);
}

/// Dépose les copies absentes dans le dossier externe de l'app
/// (`Android/data/<paquet>/files/sauvegardes/`), visible en USB alors que le
/// dossier interne est illisible sur un téléphone normal. Android seulement ;
/// ne lève jamais. [from] et [to] : pour les tests.
///
/// [opened] : ouverture de la base, attendue car c'est elle qui fait la copie.
/// Son échec n'empêche pas le dépôt : c'est justement là qu'il est utile.
Future<void> publishDatabaseBackups(Future<void> opened, {Directory? from, Directory? to}) async {
  try {
    await opened;
  } catch (error) {
    debugPrint('Base impossible à ouvrir, ses copies sont déposées quand même : $error');
  }
  try {
    if (!Platform.isAndroid && (from == null || to == null)) return;
    // Le dossier de la base est celui que `drift_flutter` utilise par défaut.
    final Directory source = from ?? Directory('${(await getApplicationDocumentsDirectory()).path}/$_folder');
    Directory? target = to;
    if (target == null) {
      final Directory? external = await getExternalStorageDirectory();
      if (external == null) return;
      target = Directory('${external.path}/$_folder');
    }
    if (!await source.exists()) return;

    await for (final FileSystemEntity entry in source.list()) {
      if (entry is! File || _versionOf(entry) == null) continue;
      final File copy = File('${target.path}/${_nameOf(entry)}');
      if (await copy.exists()) continue;
      await target.create(recursive: true);
      // Même précaution : un envoi interrompu ne doit pas passer pour fait.
      final File partial = await entry.copy('${copy.path}.partiel');
      await partial.rename(copy.path);
    }
  } catch (error) {
    debugPrint('Dépôt des copies de la base impossible : $error');
  }
}
