import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/media/photo_crop_screen.dart';
import 'package:playlist_app/core/media/photo_export.dart';

import '../../support/fake_video_player.dart';
import 'test_images.dart';

const MethodChannel _picker = MethodChannel('plugins.flutter.io/image_picker');
const MethodChannel _paths = MethodChannel('plugins.flutter.io/path_provider');
const MethodChannel _videos = MethodChannel('vibe_media');

/// Galerie, cache de l'app, encodeur JPEG et conversion vidéo factices, pour
/// passer par la page « Recadrer » en test.
class MediaHarness {
  MediaHarness(this.tester) {
    root = Directory.systemTemp.createTempSync('media_harness');
    cache = Directory('${root.path}/cache')..createSync();
    tester.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(_picker, _pick)
      ..setMockMethodCallHandler(_videos, _video)
      ..setMockMethodCallHandler(_paths, (call) async => call.method == 'getTemporaryDirectory' ? cache.path : null);
    jpegWriter = _write;
    addTearDown(() {
      jpegWriter = writeJpeg;
      tester.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(_picker, null)
        ..setMockMethodCallHandler(_videos, null)
        ..setMockMethodCallHandler(_paths, null);
      // Windows garde parfois une image ouverte : le dossier temporaire du
      // système fera le ménage.
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        // Sans conséquence.
      }
    });
  }

  final WidgetTester tester;
  late final Directory root;
  late final Directory cache;

  /// Ce que la galerie propose ; null : sélecteur annulé.
  File? gallery;

  /// Appels reçus par le sélecteur, et la copie qu'il a laissée dans le cache.
  final List<MethodCall> pickerCalls = [];
  File? pickerCopy;

  /// Tailles demandées à l'encodeur, une par enregistrement.
  final List<(int, int)> writes = [];
  bool writeFails = false;

  /// Adresse de la vidéo que la galerie propose ; null : sélecteur annulé.
  String? galleryVideo;

  /// Le lecteur de l'aperçu et du fond.
  final FakeVideoPlayer video = FakeVideoPlayer.install();

  /// Conversions demandées au téléphone.
  final List<Map<Object?, Object?>> conversions = [];

  /// Retient l'encodeur tant qu'il n'est pas complété.
  Completer<void>? hold;

  Future<Object?> _pick(MethodCall call) async {
    pickerCalls.add(call);
    final File? source = gallery;
    if (source == null) return null;
    pickerCopy = source.copySync('${cache.path}/picked_${pickerCalls.length}.png');
    return pickerCopy!.path;
  }

  Future<Object?> _video(MethodCall call) async {
    if (call.method == 'pickVideo') return galleryVideo;
    if (call.method != 'exportVideo') return null;
    final Map<Object?, Object?> asked = call.arguments as Map<Object?, Object?>;
    conversions.add(asked);
    File(asked['output']! as String).writeAsStringSync('clip');
    return true;
  }

  Future<void> _write(Uint8List rgba, int width, int height, String path) async {
    writes.add((width, height));
    await hold?.future;
    if (writeFails) throw const FileSystemException('disque plein');
    // Une vraie image : les aperçus la relisent.
    gallery == null ? File(path).writeAsBytesSync(kRotatedJpeg) : gallery!.copySync(path);
  }

  Future<File> photo(int width, int height) async =>
      gallery = (await tester.runAsync(() => writePng(root, 'gallery.png', width, height)))!;

  /// Décodage et fichiers se font hors de l'horloge simulée ; pas de
  /// `pumpAndSettle`, l'indicateur d'enregistrement tourne sans fin.
  Future<void> settle() async {
    for (int i = 0; i < 16; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 500));
  }
}
