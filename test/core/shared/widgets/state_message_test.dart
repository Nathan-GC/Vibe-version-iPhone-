import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/state_message.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';

import '../../../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<void> pump(WidgetTester tester, Widget message, {Size size = const Size(360, 640), double scale = 1}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: applyAccent(buildLightTheme(), kAccentColorChoices.first),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: message),
    ));
  }

  testWidgets('nothing here yet: what will be here, and the way to start', (tester) async {
    int taps = 0;
    await pump(
      tester,
      StateMessage(
        icon: Icons.library_music_outlined,
        title: 'Ta bibliothèque est vide',
        message: 'Importe des fichiers audio pour les écouter ici.',
        actionLabel: 'Importer',
        onAction: () => taps++,
      ),
    );
    expect(find.byIcon(Icons.library_music_outlined), findsOneWidget);
    expect(tester.getSize(find.byType(FilledButton)).height, greaterThanOrEqualTo(48));
    await tester.tap(find.text('Importer'));
    expect(taps, 1);
  });

  testWidgets('a failure offers to try again, and never shows its technical cause', (tester) async {
    int retries = 0;
    await pump(tester, StateMessage.error('Tes playlists n\'ont pas pu être lues.', onRetry: () => retries++));
    expect(find.text('Tes playlists n\'ont pas pu être lues.'), findsOneWidget);
    await tester.tap(find.text('Réessayer'));
    expect(retries, 1);

    await pump(tester, const StateMessage.error('Illisible.'));
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('as tall as its text, so that a sheet does not grow for it', (tester) async {
    await pump(tester, const Align(alignment: Alignment.topCenter, child: StateMessage(message: 'Rien.')));
    expect(tester.getSize(find.byType(StateMessage)).height, lessThan(100));
    expect(tester.getCenter(find.text('Rien.')).dx, 180);
  });

  testWidgets('wears the given colour, on a ground where those of the theme would not read', (tester) async {
    await pump(
      tester,
      const StateMessage(icon: Icons.queue_music, title: 'Titre', message: 'Phrase', color: Color(0xFF00FF88)),
    );
    for (final String text in ['Titre', 'Phrase']) {
      expect(tester.widget<Text>(find.text(text)).style!.color, const Color(0xFF00FF88));
    }
    expect(tester.widget<Icon>(find.byType(Icon)).color, const Color(0xFF00FF88));
  });

  testWidgets('at 200 % in a short space it scrolls instead of overflowing', (tester) async {
    await pump(
      tester,
      StateMessage(
        icon: Icons.library_music_outlined,
        title: 'Ta bibliothèque est vide',
        message: 'Importe des fichiers audio pour les écouter ici, ou une playlist reçue d\'un ami.',
        actionLabel: 'Importer',
        onAction: () {},
      ),
      size: const Size(320, 240),
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(find.text('Importer'), 100);
  });
}
