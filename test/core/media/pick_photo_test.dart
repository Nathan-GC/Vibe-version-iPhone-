import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/media/pick_photo.dart';
import 'package:playlist_app/core/media/photo_crop_screen.dart';

import 'media_harness.dart';

void main() {
  bool done = false;
  String? result;
  Object? failure;

  setUp(() {
    done = false;
    result = null;
    failure = null;
  });

  /// Depuis un navigateur imbriqué, comme depuis un onglet.
  Future<void> open(MediaHarness h, PhotoUse use, {String? current}) async {
    // La vue de test par défaut (2400 × 1800 px) se dessine en une seconde.
    h.tester.view.physicalSize = const Size(412, 800);
    h.tester.view.devicePixelRatio = 1;
    addTearDown(h.tester.view.reset);
    await h.tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) => TextButton(
              onPressed: () async {
                try {
                  result = await pickPhoto(Navigator.of(context), use, current: current);
                  done = true;
                } on Object catch (error) {
                  failure = error;
                }
              },
              child: const Text('choisir'),
            ),
          ),
        ),
        bottomNavigationBar: const SizedBox(height: 80, child: Text('onglets')),
      ),
    ));
    await h.tester.tap(find.text('choisir'));
    await h.settle();
  }

  Future<void> validate(MediaHarness h) async {
    await h.tester.tap(find.text('Valider'));
    await h.settle();
  }

  Future<void> quit(MediaHarness h) async {
    await h.tester.tap(find.byTooltip('Annuler'));
    await h.settle();
  }

  testWidgets('a cover: square of 1200 px, a new JPEG in the cache, the picker copy gone', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    await h.photo(2000, 1500);
    await open(h, PhotoUse.cover);

    // La page couvre aussi la barre d'onglets.
    expect(find.byType(PhotoCropScreen), findsOneWidget);
    expect(find.text('onglets'), findsNothing);
    await validate(h);

    expect(h.writes, [(1200, 1200)]);
    expect(result, matches(RegExp(r'recadrage_\d+\.jpg$')));
    expect(File(result!).parent.path.replaceAll(r'\', '/'), h.cache.path.replaceAll(r'\', '/'));
    expect(File(result!).existsSync(), isTrue);
    expect(h.pickerCopy!.existsSync(), isFalse);
    expect(find.byType(PhotoCropScreen), findsNothing);
  });

  testWidgets('the original is asked as it is, without access to the whole library', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    await open(h, PhotoUse.cover);

    final Map<Object?, Object?> asked = h.pickerCalls.single.arguments as Map<Object?, Object?>;
    expect((asked['imageQuality'], asked['maxWidth'], asked['maxHeight']), (null, null, null));
    expect(asked['requestFullMetadata'], false);
  });

  testWidgets('a background takes the shape and size of the phone screen', (tester) async {
    tester.view.display.size = const Size(540, 1200);
    addTearDown(tester.view.display.reset);
    final MediaHarness h = MediaHarness(tester);
    await h.photo(2000, 2000);
    await open(h, PhotoUse.background);
    await validate(h);

    expect(h.writes, [(540, 1200)]);
  });

  testWidgets('a cancelled picker opens nothing', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    await open(h, PhotoUse.cover);

    expect(find.byType(PhotoCropScreen), findsNothing);
    expect((done, result), (true, null));
  });

  testWidgets('leaving the page gives null and removes the picker copy', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    await h.photo(400, 300);
    await open(h, PhotoUse.cover);
    await quit(h);

    expect((done, result), (true, null));
    expect(h.writes, isEmpty);
    expect(h.pickerCopy!.existsSync(), isFalse);
  });

  testWidgets('the current image is cropped without the picker and never deleted', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    // Même dans le cache : ce n'est pas une copie du sélecteur.
    final File current = (await h.photo(400, 300)).copySync('${h.cache.path}/current.png');
    await open(h, PhotoUse.cover, current: current.path);
    await quit(h);
    expect(current.existsSync(), isTrue);

    await h.tester.tap(find.text('choisir'));
    await h.settle();
    await validate(h);

    expect(h.pickerCalls, isEmpty);
    expect(result, isNot(current.path));
    expect(current.existsSync(), isTrue);
  });

  testWidgets('an unreadable photo throws and its copy is removed', (tester) async {
    final MediaHarness h = MediaHarness(tester);
    h.gallery = File('${h.root.path}/broken.png')..writeAsStringSync('pas une image');
    await open(h, PhotoUse.cover);

    expect(failure, isNotNull);
    expect(find.byType(PhotoCropScreen), findsNothing);
    expect(find.text('Recadrer'), findsNothing);
    expect(find.text('choisir'), findsOneWidget, reason: 'only the crop page closes');
    expect(h.pickerCopy!.existsSync(), isFalse);
  });
}
