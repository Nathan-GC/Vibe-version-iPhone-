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

  testWidgets('without a colour, the field keeps those of the theme; with one, everything wears it', (tester) async {
    final TextEditingController controller = TextEditingController(text: 'abba');
    addTearDown(controller.dispose);
    final ThemeData theme = ThemeData.light();
    Future<EditableText> pump(Color? color) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(body: ListSearchField(controller: controller, onChanged: (_) {}, color: color)),
      ));
      await tester.pumpAndSettle();
      return tester.widget<EditableText>(find.byType(EditableText));
    }

    InputDecoration decoration() => tester.widget<TextField>(find.byType(TextField)).decoration!;

    EditableText input = await pump(null);
    expect(input.style.color, theme.colorScheme.onSurface);
    expect(input.cursorColor, theme.colorScheme.primary);
    expect(IconTheme.of(tester.element(find.byIcon(Icons.search))).color, theme.colorScheme.onSurfaceVariant);
    expect(decoration().enabledBorder, isNull);
    expect(decoration().focusedBorder, isNull);
    expect(decoration().hintStyle, isNull);

    input = await pump(Colors.red);
    expect(input.style.color, Colors.red);
    expect(input.cursorColor, Colors.red);
    expect(IconTheme.of(tester.element(find.byIcon(Icons.search))).color, Colors.red);
    expect(IconTheme.of(tester.element(find.byIcon(Icons.clear))).color, Colors.red);
    expect((decoration().enabledBorder! as OutlineInputBorder).borderSide.color, Colors.red.withValues(alpha: 0.5));
    expect((decoration().focusedBorder! as OutlineInputBorder).borderSide.color, Colors.red);
  });

  testWidgets('typing or clearing brings the filtered list back to its first results', (tester) async {
    final TextEditingController controller = TextEditingController();
    final ScrollController results = ScrollController();
    addTearDown(controller.dispose);
    addTearDown(results.dispose);
    Future<void> pump({required bool empty}) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                ListSearchField(controller: controller, results: results, onChanged: (_) {}),
                Expanded(
                  child: empty
                      ? const SizedBox()
                      : ListView.builder(
                          controller: results,
                          itemExtent: 50,
                          itemCount: 100,
                          itemBuilder: (_, i) => Text('$i'),
                        ),
                ),
              ],
            ),
          ),
        ));

    await pump(empty: false);
    results.jumpTo(2000);
    await tester.enterText(find.byType(TextField), 'abba');
    expect(results.offset, 0);

    await tester.pump();
    results.jumpTo(2000);
    await tester.tap(find.byTooltip('Effacer'));
    expect(results.offset, 0);

    // Aucun résultat : le message remplace la liste, il n'y a rien à remonter.
    await pump(empty: true);
    await tester.enterText(find.byType(TextField), 'zzz');
    expect(tester.takeException(), isNull);
  });

  test('a screen offers search from 12 tracks', () => expect(kSearchFieldMinTracks, 12));
}
