import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/media/open_then_crop.dart';

void main() {
  late Completer<String> opening;
  late List<String> discarded;
  bool done = false;
  Object? outcome;

  setUp(() {
    discarded = [];
    done = false;
    outcome = null;
  });

  Future<void> slide(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> choose(WidgetTester tester) async {
    // Ici et non dans `setUp` : sinon il suit l'horloge réelle, pas celle du test.
    opening = Completer<String>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              try {
                outcome = await openThenCrop<String>(
                  Navigator.of(context),
                  open: () => opening.future,
                  discard: discarded.add,
                  builder: (context, media) => Scaffold(
                    body: TextButton(onPressed: () => Navigator.of(context).pop('/cache/$media'), child: Text(media)),
                  ),
                );
              } on Object catch (error) {
                outcome = error;
              }
              done = true;
            },
            child: const Text('choisir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('choisir'));
    await slide(tester);
  }

  testWidgets('the page is there at once, then shows what was opened and gives its result', (tester) async {
    await choose(tester);
    expect(find.text('Recadrer'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    opening.complete('photo');
    await slide(tester);
    expect(find.text('Recadrer'), findsNothing);
    await tester.tap(find.text('photo'));
    await slide(tester);

    expect(outcome, '/cache/photo');
    expect(discarded, isEmpty);
  });

  testWidgets('leaving first gives null, and what opens later is released', (tester) async {
    await choose(tester);
    await tester.tap(find.byTooltip('Annuler'));
    await slide(tester);
    expect((done, outcome), (true, null));

    opening.complete('photo');
    await slide(tester);

    expect(discarded, ['photo']);
  });

  testWidgets('a failure closes the page and comes out of the call', (tester) async {
    await choose(tester);
    opening.completeError(const FormatException('illisible'));
    await slide(tester);

    expect(outcome, isA<FormatException>());
    expect(find.text('Recadrer'), findsNothing);
    expect(find.text('choisir'), findsOneWidget);
  });

  testWidgets('a failure while the page is already leaving does not close the screen below', (tester) async {
    await choose(tester);
    await tester.tap(find.byTooltip('Annuler'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    opening.completeError(const FormatException('illisible'));
    await slide(tester);

    expect((done, outcome), (true, null));
    expect(find.text('choisir'), findsOneWidget);
  });
}
