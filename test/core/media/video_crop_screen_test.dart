import 'dart:async';
import 'dart:io';

import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/media/crop_frame.dart';
import 'package:playlist_app/core/media/pick_video.dart';
import 'package:playlist_app/core/media/video_crop_screen.dart';
import 'package:playlist_app/core/media/video_export.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:video_player/video_player.dart';

import '../../support/app_fonts.dart';
import '../../support/fake_video_player.dart';

class _Disk extends DiskSpacePlus {
  double? freeMb;

  /// Retient la réponse : le téléphone n'a pas encore commencé la conversion.
  Completer<void>? hold;

  @override
  Future<double?> get getFreeDiskSpace async {
    await hold?.future;
    return freeMb;
  }
}

/// Conversion que le test fait avancer, réussir ou échouer.
class _FakeConverter extends VideoConverter {
  final List<({String source, Rect crop, Size size, Duration start, Duration end})> asked = [];
  Completer<bool> running = Completer<bool>();
  void Function(double progress)? progress;
  String? output;

  @override
  Future<bool> convert({
    required String source,
    required String output,
    required Rect crop,
    required Size size,
    required Duration start,
    required Duration end,
    required void Function(double progress) onProgress,
  }) {
    asked.add((source: source, crop: crop, size: size, start: start, end: end));
    progress = onProgress;
    running = Completer<bool>();
    // Le fichier existe dès le début de la conversion, incomplet.
    File(this.output = output).writeAsStringSync('clip');
    return running.future;
  }

  @override
  Future<void> cancel() async {
    if (!running.isCompleted) running.complete(false);
  }
}

void main() {
  late Directory cache;
  late FakeVideoPlayer video;
  late _FakeConverter converter;
  late _Disk disk;
  String? result;
  bool left = false;

  setUpAll(loadAppFonts);

  setUp(() {
    cache = Directory.systemTemp.createTempSync('video_crop_test');
    video = FakeVideoPlayer.install()
      ..size = const Size(1920, 1080)
      ..duration = const Duration(seconds: 12);
    converter = _FakeConverter();
    disk = _Disk();
    result = null;
    left = false;
  });

  tearDown(() {
    // Windows garde parfois un fichier ouvert : le dossier temporaire du système fera le ménage.
    try {
      cache.deleteSync(recursive: true);
    } on FileSystemException {
      // Sans conséquence.
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, {Size screen = const Size(412, 915), double textScale = 1}) async {
    const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => cache.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = screen * 2;
    tester.view.display.size = screen * 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final VideoPlayerController preview = (await tester.runAsync(() => openPreview('content://media/1')))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        storageManagerServiceProvider
            .overrideWithValue(StorageManagerService(diskSpace: disk, appFolderResolver: () async => cache)),
      ],
      child: MaterialApp(
        theme: buildLightTheme(seedColor: Colors.green),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<String>(MaterialPageRoute(
                  builder: (_) => VideoCropScreen(source: 'content://media/1', preview: preview, converter: converter),
                ));
                left = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  RangeSlider range(WidgetTester tester) => tester.widget<RangeSlider>(find.byType(RangeSlider));

  Future<void> drag(WidgetTester tester, {required double start, required double end}) async {
    range(tester).onChanged!(RangeValues(start, end));
    await tester.pump();
    range(tester).onChangeEnd!(range(tester).values);
    await settle(tester);
  }

  testWidgets('a short video is kept whole, with its length and expected weight', (tester) async {
    await open(tester);

    expect(find.text('Recadrer'), findsOneWidget);
    expect(range(tester).values, const RangeValues(0, 12000));
    expect(find.textContaining('De 0:00 à 0:12 · 12 s · environ '), findsOneWidget);
    expect(video.playing, isTrue);
    await tap(tester, find.byTooltip('Annuler'));
    expect(left, isTrue);
    expect(result, isNull);
    expect(video.disposed, 1);
  });

  testWidgets('a long video starts with its first thirty seconds, and never keeps more', (tester) async {
    video.duration = const Duration(minutes: 3);
    await open(tester);
    expect(range(tester).values, const RangeValues(0, 30000));

    await drag(tester, start: 0, end: 60000);
    expect(range(tester).values, const RangeValues(30000, 60000), reason: 'the other end follows');
    await drag(tester, start: 10000, end: 60000);
    expect(range(tester).values, const RangeValues(10000, 40000));
    await drag(tester, start: 39900, end: 40000);
    expect(range(tester).values, const RangeValues(39000, 40000), reason: 'at least one second');
    await tap(tester, find.byTooltip('Annuler'));
  });

  testWidgets('the preview loops inside the excerpt', (tester) async {
    await open(tester);
    await drag(tester, start: 3000, end: 8000);
    expect(video.seeks.last, const Duration(seconds: 3));

    video.seeks.clear();
    video.position = const Duration(milliseconds: 8050);
    await settle(tester);

    expect(video.seeks, [const Duration(seconds: 3)]);
    expect(video.playing, isTrue);
    await tap(tester, find.byTooltip('Annuler'));
  });

  testWidgets('validating frees the preview, converts the chosen part and returns the clip', (tester) async {
    await open(tester);
    await drag(tester, start: 2000, end: 9000);

    await tap(tester, find.text('Valider'));

    expect(video.disposed, 1, reason: 'a modest phone cannot decode two 4K videos at once');
    final asked = converter.asked.single;
    expect(asked.source, 'content://media/1');
    expect(asked.start, const Duration(seconds: 2));
    expect(asked.end, const Duration(seconds: 9));
    // 16:9 dans un cadre de téléphone : toute la hauteur, la bande du milieu, sans agrandir.
    expect(asked.crop.top, 0);
    expect(asked.crop.bottom, 1);
    expect(asked.crop.center.dx, closeTo(0.5, 0.001));
    expect(asked.size.height, 1080);
    expect(asked.size.aspectRatio, closeTo(412 / 915, 0.01));
    expect(find.text('Préparation de la vidéo…'), findsOneWidget, reason: 'nothing measured yet');
    converter.progress!(0.42);
    await tester.pump();
    expect(find.text('Préparation de la vidéo… 42 %'), findsOneWidget);
    expect(find.byType(CropFrame), findsNothing);

    converter.running.complete(true);
    await settle(tester);

    expect(result, converter.output);
    expect(File(result!).existsSync(), isTrue);
    expect(result, startsWith(cache.path));
  });

  testWidgets('leaving during the conversion stops it and deletes the unfinished clip', (tester) async {
    await open(tester);
    await tap(tester, find.text('Valider'));
    expect(File(converter.output!).existsSync(), isTrue);

    await tap(tester, find.byTooltip('Annuler'));

    expect(result, isNull);
    expect(converter.running.isCompleted, isTrue);
    expect(File(converter.output!).existsSync(), isFalse);
  });

  testWidgets('« Arrêter » comes back to the frame, ready to try again', (tester) async {
    await open(tester);
    await drag(tester, start: 2000, end: 9000);
    await tap(tester, find.text('Valider'));

    await tap(tester, find.text('Arrêter'));

    expect(left, isFalse);
    expect(File(converter.output!).existsSync(), isFalse);
    expect(find.byType(CropFrame), findsOneWidget);
    expect(range(tester).values, const RangeValues(2000, 9000));
    expect(video.opened, ['content://media/1', 'content://media/1']);
    await tap(tester, find.text('Valider'));
    converter.running.complete(true);
    await settle(tester);
    expect(result, isNotNull);
  });

  testWidgets('stopping or leaving just before the conversion starts is not lost', (tester) async {
    await open(tester);
    disk.hold = Completer<void>();
    await tap(tester, find.text('Valider'));
    await tap(tester, find.text('Arrêter'));
    disk.hold!.complete();
    await settle(tester);
    expect(converter.asked, isEmpty);
    expect(find.text('Valider'), findsOneWidget);

    disk.hold = Completer<void>();
    await tap(tester, find.text('Valider'));
    await tap(tester, find.byTooltip('Annuler'));
    expect(left, isTrue);
    disk.hold!.complete();
    await settle(tester);
    expect(converter.asked, isEmpty);
  });

  testWidgets('a video the phone cannot convert says so, and the page stays', (tester) async {
    await open(tester);
    await tap(tester, find.text('Valider'));

    converter.running.completeError(PlatformException(code: 'ERROR_CODE_DECODING_FORMAT_UNSUPPORTED'));
    await settle(tester);

    expect(find.text('Ton téléphone n\'arrive pas à convertir cette vidéo.'), findsOneWidget);
    expect(left, isFalse);
    expect(find.text('Valider'), findsOneWidget);
    expect(File(converter.output!).existsSync(), isFalse);
    await tap(tester, find.byTooltip('Annuler'));
  });

  testWidgets('without enough room nothing is converted, and the message says why', (tester) async {
    disk.freeMb = 3;
    await open(tester);

    await tap(tester, find.text('Valider'));

    expect(converter.asked, isEmpty);
    expect(find.text('Pas assez de place sur le téléphone.'), findsOneWidget);
    expect(find.text('Valider'), findsOneWidget);
    await tap(tester, find.byTooltip('Annuler'));
  });

  testWidgets('fits a small phone with text at 200 %, also while converting', (tester) async {
    await open(tester, screen: const Size(360, 640), textScale: 2);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(CropFrame)).height, greaterThan(120));

    await tap(tester, find.text('Valider'));
    expect(tester.takeException(), isNull);
    expect(find.text('Arrêter').hitTestable(), findsOneWidget);
    await tap(tester, find.byTooltip('Annuler'));
  });
}
