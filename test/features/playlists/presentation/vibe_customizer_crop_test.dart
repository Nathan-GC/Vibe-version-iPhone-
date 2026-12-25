import 'dart:io';

import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:playlist_app/core/media/photo_crop_screen.dart';
import 'package:playlist_app/core/media/video_crop_screen.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/storage_manager/storage_manager_service.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/player/widgets/fluid_background.dart';
import 'package:playlist_app/features/player/widgets/vibe_video_background.dart';
import 'package:playlist_app/features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/media/media_harness.dart';
import '../../../support/app_fonts.dart';

class _FakeDisk extends DiskSpacePlus {
  @override
  Future<double?> get getFreeDiskSpace async => null;
}

void main() {
  late AppDatabase db;

  setUpAll(loadAppFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<MediaHarness> pumpScreen(
    WidgetTester tester, {
    VibePreset style = VibePreset.custom,
    bool withImage = false,
    int videoBytes = 0,
    Size size = const Size(412, 2400),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final MediaHarness h = MediaHarness(tester);
    String path = '';
    if (withImage) {
      await h.photo(60, 120);
      final String folder = style == VibePreset.neon ? 'window_backgrounds' : 'vibe_backgrounds';
      path = (File(p.join(h.root.path, folder, 'p_1.png'))..createSync(recursive: true)).path;
      h.gallery!.copySync(path);
    }
    String videoPath = '';
    if (videoBytes > 0) {
      final File video = File(p.join(h.root.path, 'vibe_backgrounds', 'p_2.mp4'))..createSync(recursive: true);
      final RandomAccessFile file = video.openSync(mode: FileMode.write);
      file
        ..truncateSync(videoBytes)
        ..closeSync();
      videoPath = video.path;
    }
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(
          id: 'p',
          title: 'Test',
          vibeStyle: Value(style),
          customBackgroundVideoPath: Value(videoPath),
          customBackgroundImagePath: Value(style == VibePreset.custom ? path : ''),
          windowBackgroundImagePath: Value(style == VibePreset.neon ? path : ''),
        ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        storageManagerServiceProvider
            .overrideWithValue(StorageManagerService(diskSpace: _FakeDisk(), appFolderResolver: () async => h.root)),
      ],
      child: const MaterialApp(home: VibeCustomizerScreen(playlistId: 'p')),
    ));
    await h.settle();
    return h;
  }

  Future<void> tap(MediaHarness h, Finder finder) async {
    await h.tester.ensureVisible(finder);
    await h.tester.pump();
    await h.tester.tap(finder);
    await h.settle();
  }

  Future<Playlist> stored(WidgetTester tester) async =>
      (await tester.runAsync(() => db.select(db.playlists).getSingle()))!;

  List<String> cached(MediaHarness h) => [for (final FileSystemEntity f in h.cache.listSync()) p.basename(f.path)];

  Future<void> close(MediaHarness h) async {
    await h.tester.pumpWidget(const SizedBox());
    await h.settle();
  }

  testWidgets('custom vibe: no « Recadrer » without an image', (tester) async {
    final MediaHarness h = await pumpScreen(tester);

    expect(find.byTooltip('Recadrer l\'image'), findsNothing);
    await close(h);
  });

  testWidgets('custom vibe: « Recadrer » waits for « Appliquer », then replaces the image', (tester) async {
    final MediaHarness h = await pumpScreen(tester, withImage: true);
    final String before = (await stored(tester)).customBackgroundImagePath;

    await tap(h, find.byTooltip('Recadrer l\'image'));
    expect(find.byType(PhotoCropScreen), findsOneWidget);
    expect(h.pickerCalls, isEmpty);
    await tap(h, find.text('Valider'));

    expect((await stored(tester)).customBackgroundImagePath, before);
    await tap(h, find.text('Appliquer la Vibe personnalisée'));
    // Copie, écriture puis ménage des fichiers : plusieurs tours de plus.
    await h.settle();
    expect(find.text('Vibe personnalisée appliquée'), findsOneWidget);

    final String after = (await stored(tester)).customBackgroundImagePath;
    expect(after, isNot(before));
    expect(File(after).existsSync(), isTrue);
    await close(h);
    expect(cached(h), isEmpty);
  });

  testWidgets('custom vibe: a pending image is deleted when the editor closes without « Appliquer »', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    await h.photo(60, 120);

    await tap(h, find.text('Image de fond'));
    await tap(h, find.text('Valider'));
    expect(cached(h), [matches(RegExp('^recadrage_'))]);

    await close(h);
    expect(cached(h), isEmpty);
    expect((await stored(tester)).customBackgroundImagePath, '');
  });

  testWidgets('custom vibe: a pending image is deleted when removed or replaced', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    await h.photo(60, 120);
    await tap(h, find.text('Image de fond'));
    await tap(h, find.text('Valider'));
    final List<String> first = cached(h);

    await tap(h, find.text('Image de fond'));
    await tap(h, find.text('Valider'));
    expect(cached(h), hasLength(1));
    expect(cached(h), isNot(first));

    await tap(h, find.byTooltip('Retirer l\'image'));
    expect(cached(h), isEmpty);
    await close(h);
  });

  testWidgets('custom vibe: a photo that cannot be read says so', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    h.gallery = File('${h.root.path}/broken.png')..writeAsStringSync('pas une image');

    await tap(h, find.text('Image de fond'));

    expect(find.text('Impossible d\'importer l\'image'), findsOneWidget);
    expect(find.byTooltip('Retirer l\'image'), findsNothing);
    await close(h);
  });

  for (final VibePreset style in [VibePreset.custom, VibePreset.neon]) {
    testWidgets('${style.name}: the image buttons fit 360 dp with text at 200 %', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final MediaHarness h = await pumpScreen(tester, style: style, withImage: true, size: const Size(360, 3000));

      final Finder crop = style == VibePreset.neon ? find.text('Recadrer') : find.byTooltip('Recadrer l\'image');
      expect(crop, findsOneWidget);
      expect(tester.takeException(), isNull);
      await close(h);
    });
  }

  testWidgets('a video is cropped, shown in the preview, then saved by « Appliquer »', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    h.galleryVideo = 'content://media/1';
    expect(find.byType(VibeVideoBackground), findsNothing);

    await tap(h, find.text('Vidéo de fond'));
    expect(find.byType(VideoCropScreen), findsOneWidget);
    await tap(h, find.text('Valider'));

    expect(h.conversions.single['source'], 'content://media/1');
    final String pending = tester.widget<VibeVideoBackground>(find.byType(VibeVideoBackground)).videoPath;
    expect(cached(h), [p.basename(pending)]);
    expect((await stored(tester)).customBackgroundVideoPath, '');

    await tap(h, find.text('Appliquer la Vibe personnalisée'));
    await h.settle();
    final String saved = (await stored(tester)).customBackgroundVideoPath;
    expect(p.basename(p.dirname(saved)), 'vibe_backgrounds');
    expect(File(saved).existsSync(), isTrue);
    expect(cached(h), isEmpty);
    await close(h);
  });

  testWidgets('a pending video is deleted when removed, or when the editor closes', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    h.galleryVideo = 'content://media/1';
    await tap(h, find.text('Vidéo de fond'));
    await tap(h, find.text('Valider'));
    expect(cached(h), hasLength(1));

    await tap(h, find.byTooltip('Retirer la vidéo'));
    expect(cached(h), isEmpty);
    expect(find.byType(VibeVideoBackground), findsNothing);

    await tap(h, find.text('Vidéo de fond'));
    await tap(h, find.text('Valider'));
    expect(cached(h), hasLength(1));
    await close(h);
    expect(cached(h), isEmpty);
  });

  testWidgets('the video in place is cropped without the gallery, and a heavy one says its weight', (tester) async {
    final MediaHarness h = await pumpScreen(tester, videoBytes: 312000000);
    final String before = (await stored(tester)).customBackgroundVideoPath;
    expect(find.textContaining('Celle-ci pèse 312 Mo : recadre-la pour l\'alléger.'), findsOneWidget);

    await tap(h, find.byTooltip('Recadrer la vidéo'));
    await tap(h, find.text('Valider'));

    expect(h.conversions.single['source'], Uri.file(before).toString());
    expect(File(before).existsSync(), isTrue, reason: 'the old one stays until « Appliquer »');
    expect(find.textContaining('Celle-ci pèse'), findsNothing);
    await close(h);
    expect(File(before).existsSync(), isTrue);
  });

  testWidgets('a video that cannot be read says so and changes nothing', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    h.galleryVideo = 'content://media/1';
    h.video.unreadable = true;

    await tap(h, find.text('Vidéo de fond'));

    expect(find.text('Impossible d\'importer la vidéo'), findsOneWidget);
    expect(find.byType(VideoCropScreen), findsNothing);
    expect(find.byTooltip('Retirer la vidéo'), findsNothing);
    await close(h);
  });

  testWidgets('a stored video that cannot be read leaves the colours in the preview', (tester) async {
    final MediaHarness h = await pumpScreen(tester);
    h.video.unreadable = true;
    await tester.runAsync(() =>
        db.update(db.playlists).write(const PlaylistsCompanion(customBackgroundVideoPath: Value('/nulle/part.mp4'))));
    await h.settle();

    expect(find.byType(VibeVideoBackground), findsNothing);
    expect(find.descendant(of: find.byType(ClipRRect), matching: find.byType(FluidBackground)), findsWidgets);
    expect(find.byTooltip('Retirer la vidéo'), findsOneWidget);
    await close(h);
  });

  testWidgets('window image: « Recadrer » only with an image, saved like a new one', (tester) async {
    final MediaHarness h = await pumpScreen(tester, style: VibePreset.neon, withImage: true);
    final String before = (await stored(tester)).windowBackgroundImagePath;

    await tap(h, find.text('Recadrer'));
    await tap(h, find.text('Valider'));

    final Playlist after = await stored(tester);
    expect(after.windowBackgroundImagePath, isNot(before));
    expect(p.basename(p.dirname(after.windowBackgroundImagePath)), 'window_backgrounds');
    expect(File(after.windowBackgroundImagePath).existsSync(), isTrue);
    expect(after.customBackgroundImagePath, '');
    expect(h.pickerCalls, isEmpty);

    await tap(h, find.text('Retirer'));
    expect(find.text('Recadrer'), findsNothing);
    await close(h);
  });
}
