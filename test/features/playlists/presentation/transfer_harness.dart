import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/discovery/presentation/import_screen.dart';

import 'editor_harness.dart';

/// Fichier choisi, en mémoire. [size] simule un gros fichier, qui ne doit alors pas être lu.
final class FakePickedFile extends PlatformFile {
  FakePickedFile(this.name, String content, {this.size}) : bytes = Uint8List.fromList(utf8.encode(content));

  @override
  final String name;
  final Uint8List bytes;
  final int? size;

  @override
  Uri get uri => Uri.file('/cache/$name');

  @override
  Never get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => size ?? bytes.length;

  @override
  Future<int> length() async => size ?? bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => size == null ? bytes : throw StateError('gros fichier lu');

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
}

/// Sélecteur et fenêtres d'enregistrement du système.
class FakeFilePicker extends FilePickerPlatform {
  PlatformFile? next;
  bool pickFails = false;
  FileType? askedType;
  int cacheClears = 0;

  /// Enregistrements demandés, annulés compris.
  final List<({String name, Uint8List bytes, String mimeType})> saved = [];

  /// Rang (à partir de 0) de la fenêtre que l'utilisateur annule.
  int? cancelAt;

  /// Sans sélecteur système.
  bool unavailable = false;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    askedType = type;
    if (pickFails) throw PlatformException(code: 'no_picker');
    return next;
  }

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    if (unavailable) throw PlatformException(code: 'no_picker');
    saved.add((name: fileName, bytes: bytes, mimeType: mimeType));
    return saved.length - 1 == cancelAt ? null : Uri.parse('content://documents/$fileName');
  }

  @override
  Future<void> clearTemporaryFiles() async => cacheClears++;
}

/// La page « Import / Export » sur une base en mémoire.
class TransferHarness extends EditorHarness {
  late FakeFilePicker picker;

  /// Adresses demandées au système, et la réponse qu'il donne.
  late List<Object?> openedUrls;
  late bool canOpenUrl;

  static const MethodChannel _power = MethodChannel('vibe_power/methods');

  @override
  void open({bool autoEnrich = false}) {
    super.open(autoEnrich: autoEnrich);
    picker = FakeFilePicker();
    FilePickerPlatform.instance = picker;
    openedUrls = [];
    canOpenUrl = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_power, (call) async {
      if (call.method != 'openUrl') return null;
      openedUrls.add(call.arguments);
      return canOpenUrl;
    });
  }

  Future<void> pumpImport(
    WidgetTester tester, {
    Size size = const Size(412, 2400),
    double textScale = 1,
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final GoRouter router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const ImportScreen()),
      GoRoute(
        path: '/space/playlist/:id/edit',
        builder: (_, state) => Scaffold(body: Text('EDIT ${state.pathParameters['id']}')),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        playerControllerProvider.overrideWith(FakePlayer.new),
        previewPlayerControllerProvider.overrideWithBuild((_, __) => null),
      ],
      child: MaterialApp.router(routerConfig: router, theme: theme, debugShowCheckedModeBanner: false),
    ));
    await settle(tester);
  }

  /// Fait choisir [content] sous le nom [name], par le bouton de la page.
  Future<void> importFile(WidgetTester tester, String name, String content) async {
    picker.next = FakePickedFile(name, content);
    await tap(tester, find.text('Choisir un fichier'));
  }

  Future<List<Playlist>> playlists(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.playlists).get()))!;

  Future<List<String>> missingTitles(WidgetTester tester, String playlistId) async => [
        for (final PlaylistMissingTrack m in (await tester.runAsync(
            () => (db.select(db.playlistMissingTracks)..where((m) => m.playlistId.equals(playlistId))).get()))!)
          m.title,
      ];
}

/// Contenu d'un `.spotdl` (`save`) : une entrée par `(liste, artiste, titre)`.
String spotdl(List<(String, String, String)> songs) => jsonEncode([
      for (final (String list, String artist, String title) in songs)
        {'name': title, 'artist': artist, 'list_name': list},
    ]);
