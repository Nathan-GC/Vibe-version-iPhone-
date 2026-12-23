import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';

void main() {
  testWidgets('clear button appears only with text, empties, notifies and keeps focus', (tester) async {
    final TextEditingController controller = TextEditingController();
    addTearDown(controller.dispose);
    final List<String> changes = [];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListSearchField(controller: controller, onChanged: changes.add, hintText: 'Chercher'),
      ),
    ));
    expect(find.byIcon(Icons.search), findsOneWidget);
    expect(find.text('Chercher'), findsOneWidget);
    expect(find.byTooltip('Effacer'), findsNothing);

    await tester.enterText(find.byType(TextField), 'abba');
    await tester.pump();
    expect(changes, ['abba']);

    await tester.tap(find.byTooltip('Effacer'));
    await tester.pump();
    expect(controller.text, '');
    expect(changes, ['abba', '']);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(find.byTooltip('Effacer'), findsNothing);
  });

  testWidgets('a tap elsewhere puts the keyboard away for good', (tester) async {
    final TextEditingController controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            ListSearchField(controller: controller, onChanged: (_) {}),
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showModalBottomSheet<void>(context: context, builder: (_) => const Text('feuille')),
                child: const Text('ouvrir'),
              ),
            ),
          ],
        ),
      ),
    ));
    await tester.showKeyboard(find.byType(TextField));
    expect(tester.testTextInput.isVisible, isTrue);

    // Le focus gardé par le champ faisait revenir le clavier en fermant la feuille.
    await tester.tap(find.text('ouvrir'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('feuille'), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('shows the clear button for a text set before mounting', (tester) async {
    final TextEditingController controller = TextEditingController(text: 'abba');
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ListSearchField(controller: controller, onChanged: (_) {})),
    ));
    expect(find.byTooltip('Effacer'), findsOneWidget);
  });

  test('a screen offers search from 12 tracks', () => expect(kSearchFieldMinTracks, 12));
}
