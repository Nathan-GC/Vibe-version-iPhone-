import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/diagnostics/error_journal.dart';
import 'package:playlist_app/core/media/pick_photo.dart';
import 'package:playlist_app/core/media/photo_crop_screen.dart';

import '../../support/app_fonts.dart';
import 'media_harness.dart';

class _Journal extends ErrorJournal {
  final List<String> places = [];

  @override
  void record(String place, Object error, [StackTrace? stack]) => places.add(place);
}

void main() {
  setUpAll(loadAppFonts);

  final List<String?> results = [];
  late _Journal journal;
  late ErrorJournal previous;

  setUp(() {
    results.clear();
    previous = ErrorJournal.instance;
    ErrorJournal.instance = journal = _Journal();
  });
  tearDown(() => ErrorJournal.instance = previous);

  Future<MediaHarness> open(WidgetTester tester, {Size size = const Size(412, 800), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final MediaHarness h = MediaHarness(tester);
    await h.photo(400, 300);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => pickPhoto(Navigator.of(context), PhotoUse.cover).then(results.add),
          child: const Text('choisir'),
        ),
      ),
    ));
    await tester.tap(find.text('choisir'));
    await h.settle();
    return h;
  }

  testWidgets('says what to do', (tester) async {
    await open(tester);

    expect(find.widgetWithText(AppBar, 'Recadrer'), findsOneWidget);
    expect(find.text('Déplace la photo, pince pour zoomer.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Valider'), findsOneWidget);
  });

  testWidgets('a double tap saves once; meanwhile the button waits and nothing moves', (tester) async {
    final MediaHarness h = await open(tester);
    h.hold = Completer<void>();
    final Finder picture = find.byType(RawImage);

    await tester.tap(find.byType(FilledButton));
    await tester.tap(find.byType(FilledButton), warnIfMissed: false);
    await h.settle();

    expect(h.writes, hasLength(1));
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final Rect before = tester.getRect(picture);
    await tester.drag(picture, const Offset(80, 0), warnIfMissed: false);
    await tester.pump();
    expect(tester.getRect(picture), before);
    // Retour du téléphone : la page reste jusqu'à la fin de l'écriture.
    await tester.binding.handlePopRoute();
    await h.settle();
    expect(find.byType(PhotoCropScreen), findsOneWidget);

    h.hold!.complete();
    await h.settle();

    expect(h.writes, hasLength(1));
    expect(results.single, endsWith('.jpg'));
    expect(find.byType(PhotoCropScreen), findsNothing);
  });

  testWidgets('a failed write says so, stays on the page and can be retried', (tester) async {
    final MediaHarness h = await open(tester);
    h.writeFails = true;

    await tester.tap(find.byType(FilledButton));
    await h.settle();

    expect(find.text('Impossible d\'enregistrer la photo'), findsOneWidget);
    expect(find.byType(PhotoCropScreen), findsOneWidget);
    expect(results, isEmpty);
    expect(journal.places, ['Pochette']);

    h.writeFails = false;
    ScaffoldMessenger.of(tester.element(find.byType(PhotoCropScreen))).removeCurrentSnackBar();
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await h.settle();

    expect(results.single, endsWith('.jpg'));
  });

  testWidgets('fits a 360 × 640 dp screen with text at 200 %', (tester) async {
    await open(tester, size: const Size(360, 640), textScale: 2);

    expect(tester.takeException(), isNull);
    expect(tester.getRect(find.byType(FilledButton)).bottom, lessThanOrEqualTo(640));
    expect(tester.getSize(find.byType(FilledButton)).width, 360 - 2 * 16);
    expect(tester.getSize(find.byType(RawImage)).height, greaterThan(150));
  });
}
