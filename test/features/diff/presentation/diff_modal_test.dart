import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/playlist_manifest/manifest_track_ref.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/diff/domain/diff_result.dart';
import 'package:playlist_app/features/diff/presentation/diff_modal.dart';

import '../../../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  const ManifestTrackRef a = ManifestTrackRef(title: 'Teardrop', artist: 'Massive Attack');
  const ManifestTrackRef b = ManifestTrackRef(title: 'Intro', artist: 'The xx');

  Future<void> show(WidgetTester tester, DiffResult diff) {
    return tester.pumpWidget(MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(body: DiffModal(playlistTitle: 'Mix', diff: diff)),
    ));
  }

  DiffResult diff({
    List<ManifestTrackRef> added = const [],
    List<ManifestTrackRef> removed = const [],
    bool orderChanged = false,
  }) =>
      DiffResult(added: added, removed: removed, contentChanged: true, orderChanged: orderChanged);

  testWidgets('the title names the playlist, with no version anywhere', (tester) async {
    await show(tester, diff(added: [a]));
    expect(find.text('Mettre à jour « Mix » ?'), findsOneWidget);
    expect(find.textContaining('version'), findsNothing);
    expect(find.textContaining(RegExp(r'v\d')), findsNothing);
  });

  testWidgets('on a phone, the artist of an added title stays readable', (tester) async {
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, diff(added: [const ManifestTrackRef(title: 'Bohemian Rhapsody', artist: 'Queen')]));
    final RenderParagraph text = tester.renderObject(find.text('Bohemian Rhapsody — Queen'));
    expect(text.didExceedMaxLines, isFalse);
  });

  testWidgets('same tracks in a new order: dedicated sentence, no columns', (tester) async {
    await show(tester, diff(orderChanged: true));
    expect(find.text('Mêmes morceaux, dans un nouvel ordre.'), findsOneWidget);
    expect(find.text('+ Ajoutés'), findsNothing);
  });

  testWidgets('added/removed and reordered: columns plus the order line', (tester) async {
    await show(tester, diff(added: [a], removed: [b], orderChanged: true));
    expect(find.text('+ Ajoutés'), findsOneWidget);
    expect(find.text('- Retirés'), findsOneWidget);
    expect(find.text("L'ordre des titres change aussi."), findsOneWidget);
  });

  testWidgets('added/removed without reordering: no order line', (tester) async {
    await show(tester, diff(added: [a]));
    expect(find.text("L'ordre des titres change aussi."), findsNothing);
    expect(find.text('Mêmes morceaux, dans un nouvel ordre.'), findsNothing);
  });

  testWidgets('each action closes the dialog with its own choice', (tester) async {
    DiffChoice? choice;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => choice = await showDialog<DiffChoice>(
            context: context,
            builder: (_) => DiffModal(playlistTitle: 'Mix', diff: diff(added: [a])),
          ),
          child: const Text('ouvrir'),
        ),
      ),
    ));
    for (final (String label, DiffChoice? expected) in [
      ('Mettre à jour', DiffChoice.update),
      ('Créer une autre playlist', DiffChoice.copy),
      ('Annuler', null),
    ]) {
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(choice, expected, reason: label);
    }
  });

  testWidgets('long lists show 50 titles each, then how many are left', (tester) async {
    List<ManifestTrackRef> many(String prefix, int count) =>
        [for (int i = 1; i <= count; i++) ManifestTrackRef(title: '$prefix $i', artist: 'X')];
    await show(tester, diff(added: many('A', 60), removed: many('R', 51)));

    expect(find.text('A 50 — X'), findsOneWidget);
    expect(find.text('A 51 — X'), findsNothing);
    expect(find.text('R 51 — X'), findsNothing);
    expect(find.text('et 10 autres'), findsOneWidget);
    expect(find.text('et 1 autre'), findsOneWidget);
  });
}
