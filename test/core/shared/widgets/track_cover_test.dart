import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';

/// PNG 1x1 valide.
final List<int> _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Au mieux : Windows peut garder le fichier ouvert le temps du décodage.
void _delete(Directory dir) {
  try {
    dir.deleteSync(recursive: true);
  } on FileSystemException {
    // Dossier temporaire du système : sans conséquence.
  }
}

void main() {
  Future<void> pump(WidgetTester tester, String path, {double size = 48}) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: TrackCover(path: path, size: size)))));
  }

  testWidgets('shows a music note for an empty or remote path, at the requested size', (tester) async {
    for (final String path in ['', 'https://example.com/a.jpg']) {
      await pump(tester, path, size: 56);
      expect(find.byIcon(Icons.music_note), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(tester.getSize(find.byType(TrackCover)), const Size(56, 56));
    }
  });

  testWidgets('online: loads the picture, or shows the note when there is none', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: TrackCover.online(url: 'https://example.com/a.jpg')));
    final ResizeImage image = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((image.imageProvider as NetworkImage).url, 'https://example.com/a.jpg');
    // Aucun réseau pendant les tests : l'image échoue, la note reste.
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.music_note), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const MaterialApp(home: TrackCover.online(url: null)));
    expect(find.byIcon(Icons.music_note), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('online: asks iTunes for the displayed size, not for a full cover', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    Future<String> urlAt(String url, double size) async {
      await tester.pumpWidget(MaterialApp(home: Center(child: TrackCover.online(url: url, size: size))));
      return ((tester.widget<Image>(find.byType(Image)).image as ResizeImage).imageProvider as NetworkImage).url;
    }

    const String base = 'https://is1-ssl.mzstatic.com/image/thumb/a/602527724171.jpg';
    // Arrondi au-dessus : 48 et 64 dp partagent la même image déjà chargée.
    expect(await urlAt('$base/1000x1000bb.jpg', 48), '$base/200x200bb.jpg');
    expect(await urlAt('$base/1000x1000bb.jpg', 64), '$base/200x200bb.jpg');
    expect(await urlAt('$base/1000x1000bb.jpg', 140), '$base/600x600bb.jpg');
    // Une autre source n'a pas de taille dans son adresse.
    expect(await urlAt('https://coverartarchive.org/release/1/front-500', 48),
        'https://coverartarchive.org/release/1/front-500');
  });

  testWidgets('falls back to the note without error when the file is gone or unreadable', (tester) async {
    final Directory dir = Directory.systemTemp.createTempSync('cover');
    addTearDown(() => _delete(dir));
    final File broken = File('${dir.path}/broken.jpg')..writeAsStringSync('pas une image');
    for (final String path in ['${dir.path}/missing.jpg', broken.path]) {
      await pump(tester, path);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.music_note), findsOneWidget);
      expect(tester.getSize(find.byType(TrackCover)), const Size(48, 48));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('decodes a local file at displayed height x pixel ratio, width free', (tester) async {
    final Directory dir = Directory.systemTemp.createTempSync('cover');
    addTearDown(() => _delete(dir));
    final File file = File('${dir.path}/a.png')..writeAsBytesSync(_png);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetDevicePixelRatio);
    await pump(tester, file.path);
    final ResizeImage image = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect(image.height, 144);
    expect(image.width, isNull);
  });

  testWidgets('is decorative: nothing in the semantics tree', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pump(tester, '');
    expect(find.descendant(of: find.byType(TrackCover), matching: find.byType(ExcludeSemantics)), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('.+')), findsNothing);
    handle.dispose();
  });
}
