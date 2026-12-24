import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'transfer_harness.dart';

/// Repli propre à l'iPhone : Android annonce seulement « Export impossible »
/// (voir playlist_export_flow_test), son dossier interne étant invisible.
void main() {
  final TransferHarness h = TransferHarness();

  setUp(h.open);
  tearDown(h.close);

  testWidgets('iOS: a refused save goes to the Files app folder, and the message says where', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final Directory documents = Directory.systemTemp.createTempSync('vibe_export_ios');
    addTearDown(() {
      try {
        documents.deleteSync(recursive: true);
      } on FileSystemException {
        // Antivirus encore sur le fichier tout juste écrit (Windows) : dossier temporaire.
      }
    });
    const MethodChannel paths = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, (_) async => documents.path);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    await tester.runAsync(() => h.ordinary(1));
    await h.pumpImport(tester);
    h.picker.unavailable = true;

    await h.tap(tester, find.text('Choisir une playlist'));
    await h.tap(tester, find.widgetWithText(ListTile, 'Ma playlist'));
    await h.tap(tester, find.text('Tune My Music (.csv)'));
    // De vraies écritures sur le disque, plus lentes sur une machine chargée.
    for (int i = 0; i < 20 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await h.settle(tester);
    }

    expect(File('${documents.path}/exports/Ma playlist.csv').existsSync(), isTrue);
    expect(
      find.text('Exportée dans Fichiers › Sur mon iPhone › Vibe › exports › Ma playlist.csv'),
      findsOneWidget,
    );

    await h.teardown(tester);
    debugDefaultTargetPlatformOverride = null;
  });
}
