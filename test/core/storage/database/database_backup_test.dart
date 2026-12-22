import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_backup.dart';
import 'package:sqlite3/sqlite3.dart';

import 'v22_database.dart';

void main() {
  late Directory dir;
  late File dbFile;
  late Directory backups;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('vibe_backup_test');
    dbFile = File('${dir.path}/playlist_app.sqlite');
    backups = Directory('${dir.path}/sauvegardes');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> openAndClose(File file) async {
    final AppDatabase db = openDatabase(file);
    await db.customSelect('SELECT 1').get();
    await db.close();
  }

  List<String> names(Directory directory) =>
      [for (final FileSystemEntity entry in directory.listSync()) entry.uri.pathSegments.lastWhere((s) => s != '')]
        ..sort();

  File backupOf(int version) => File('${backups.path}/playlist_app-v$version.sqlite');

  test('upgrading keeps a readable v22 copy, old vibes included', () async {
    createV22Database(dbFile, fill: fillV22Library);

    await openAndClose(dbFile);

    expect(names(backups), ['playlist_app-v22.sqlite'], reason: 'aucun fichier temporaire restant');
    expect(readUserVersion(backupOf(22)), 22);
    expect(readRows(backupOf(22), "SELECT vibe_style FROM playlists WHERE id IN ('local-1', 'fork-a') ORDER BY id"), [
      {'vibe_style': 'glassmorphism'},
      {'vibe_style': 'minimal'},
    ]);
    expect(readRows(backupOf(22), 'SELECT id FROM tracks'), hasLength(3));
    expect(readSchema(backupOf(22)).containsKey('table carousels'), isFalse);
  });

  test('the copy includes rows still sitting in the WAL journal', () async {
    createV22Database(dbFile);
    final Database writer = sqlite3.open(dbFile.path);
    addTearDown(writer.close);
    writer.execute('PRAGMA wal_autocheckpoint = 0');
    insertPlaylist(writer, 'in-wal');
    expect(File('${dbFile.path}-wal').lengthSync(), greaterThan(0));

    await openAndClose(dbFile);

    expect(readRows(backupOf(22), 'SELECT id FROM playlists'), [
      {'id': 'in-wal'},
    ]);
  });

  test('nothing is copied for a new database nor for an up to date one', () async {
    await openAndClose(dbFile);
    await openAndClose(dbFile);

    expect(backups.existsSync(), isFalse);
  });

  test('an in-memory database is left alone', () {
    final Database memory = sqlite3.openInMemory();
    addTearDown(memory.close);
    memory.userVersion = 22;

    backupBeforeUpgrade(memory, targetVersion: 23);

    expect(Directory('sauvegardes').existsSync(), isFalse);
  });

  test('an existing copy is never overwritten', () async {
    createV22Database(dbFile, fill: fillV22Library);
    backups.createSync();
    backupOf(22).writeAsStringSync('première copie');

    await openAndClose(dbFile);

    expect(backupOf(22).readAsStringSync(), 'première copie');
    expect(names(backups), ['playlist_app-v22.sqlite']);
  });

  test('a copy interrupted by a previous launch is cleaned up', () async {
    createV22Database(dbFile, fill: fillV22Library);
    Directory('${backups.path}/copie-tuee').createSync(recursive: true);
    File('${backups.path}/copie-tuee/copie.sqlite').writeAsStringSync('inachevée');

    await openAndClose(dbFile);

    expect(names(backups), ['playlist_app-v22.sqlite']);
    expect(readUserVersion(backupOf(22)), 22);
  });

  test('only the two most recent versions are kept', () async {
    createV22Database(dbFile, fill: fillV22Library);
    backups.createSync();
    for (final int version in [9, 19, 21]) {
      backupOf(version).writeAsStringSync('v$version');
    }

    await openAndClose(dbFile);

    expect(names(backups), ['playlist_app-v21.sqlite', 'playlist_app-v22.sqlite']);
  });

  test('when the copy cannot be written, the database still opens and upgrades', () async {
    createV22Database(dbFile, fill: fillV22Library);
    File(backups.path).writeAsStringSync('un fichier à la place du dossier');

    final AppDatabase db = openDatabase(dbFile);
    addTearDown(db.close);

    expect(await db.select(db.playlists).get(), hasLength(9));
    expect(readUserVersion(dbFile), 23);
  });

  test('NativeDatabase.createInBackground also makes the copy (backup runs in the database isolate)', () async {
    createV22Database(dbFile, fill: fillV22Library);
    final AppDatabase db = AppDatabase.forTesting(
        NativeDatabase.createInBackground(dbFile, setup: AppDatabase.configureConnection));
    addTearDown(db.close);

    await db.select(db.playlists).get();

    expect(readUserVersion(backupOf(22)), 22);
  });

  group('publishDatabaseBackups', () {
    late Directory internal;
    late Directory external;
    // Base déjà ouverte.
    final Future<void> opened = Future.value();

    setUp(() {
      internal = Directory('${dir.path}/internal')..createSync();
      external = Directory('${dir.path}/external');
      File('${internal.path}/playlist_app-v22.sqlite').writeAsStringSync('v22');
      Directory('${internal.path}/tmp123').createSync();
      File('${internal.path}/tmp123/copie.sqlite').writeAsStringSync('inachevée');
    });

    test('copies the missing backups, without the unfinished ones', () async {
      await publishDatabaseBackups(opened, from: internal, to: external);

      expect(names(external), ['playlist_app-v22.sqlite']);
      expect(File('${external.path}/playlist_app-v22.sqlite').readAsStringSync(), 'v22');
    });

    test('waits for the database to open: opening it is what makes the backup', () async {
      final File backup = File('${internal.path}/playlist_app-v22.sqlite')..deleteSync();
      final Completer<void> opening = Completer<void>();
      final Future<void> published = publishDatabaseBackups(opening.future, from: internal, to: external);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      backup.writeAsStringSync('v22');
      opening.complete();
      await published;

      expect(names(external), ['playlist_app-v22.sqlite']);
    });

    test('still publishes when the database cannot be opened: that is when it is needed', () async {
      await publishDatabaseBackups(Future.error(StateError('base illisible')), from: internal, to: external);

      expect(names(external), ['playlist_app-v22.sqlite']);
    });

    test('never copies a backup again', () async {
      await publishDatabaseBackups(opened, from: internal, to: external);
      File('${external.path}/playlist_app-v22.sqlite').writeAsStringSync('déjà là');

      await publishDatabaseBackups(opened, from: internal, to: external);

      expect(File('${external.path}/playlist_app-v22.sqlite').readAsStringSync(), 'déjà là');
    });

    test('never throws: missing source, unusable destination, or outside Android', () async {
      await publishDatabaseBackups(opened, from: Directory('${dir.path}/absent'), to: external);
      File(external.path).writeAsStringSync('un fichier à la place du dossier');
      await publishDatabaseBackups(opened, from: internal, to: external);
      await publishDatabaseBackups(opened);
    });
  });
}
