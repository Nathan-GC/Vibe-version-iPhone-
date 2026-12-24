import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/diagnostics/error_journal.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/settings/presentation/error_journal_screen.dart';
import 'package:playlist_app/features/settings/presentation/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  late ErrorJournal previous;
  String? copied;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    previous = ErrorJournal.instance;
    // Sans dossier : tout reste en mémoire, aucune lecture de disque à attendre.
    ErrorJournal.instance = ErrorJournal(
      directory: () async => throw MissingPluginException(),
      clock: () => DateTime(2026, 12, 24, 9, 5),
    );
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      },
    );
  });
  tearDown(() => ErrorJournal.instance = previous);

  Future<void> pump(WidgetTester tester,
      {ThemeData? theme, double textScale = 1, Size size = const Size(412, 900)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final GoRouter router = GoRouter(routes: [
      GoRoute(path: '/', builder: (context, state) => const SettingsScreen()),
      GoRoute(path: '/settings/journal', builder: (context, state) => const ErrorJournalScreen()),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(theme: theme ?? buildDarkTheme(), routerConfig: router),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openJournal(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('Journal des erreurs'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Journal des erreurs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Journal des erreurs'));
    await tester.pumpAndSettle();
  }

  testWidgets('the row counts the errors, the page lists them from the newest', (tester) async {
    recordError('Lecture', StateError('ancien'));
    for (int i = 0; i < 12; i++) {
      recordError('Import', StateError('récent'));
    }
    await pump(tester);
    await tester.scrollUntilVisible(find.text('Journal des erreurs'), 200, scrollable: find.byType(Scrollable).first);
    expect(find.text('2 erreurs'), findsOneWidget);

    await openJournal(tester);

    expect(find.text('Ce journal reste sur ton téléphone. Copie-le pour signaler un problème.'), findsOneWidget);
    expect(find.text('24/12/2026 09:05 · Import · ×12'), findsOneWidget);
    expect(find.text('24/12/2026 09:05 · Lecture'), findsOneWidget);
    expect(
      tester.getTopLeft(find.textContaining('Import')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Lecture')).dy),
    );
  });

  testWidgets('copy puts the version, the system and every error in the clipboard', (tester) async {
    recordError('Lecture', StateError('x'), StackTrace.fromString('#0 a (package:playlist_app/a.dart:1:1)'));
    await pump(tester);
    await openJournal(tester);

    await tester.tap(find.text('Copier'));
    await tester.pumpAndSettle();

    expect(find.text('Journal copié'), findsOneWidget);
    expect(copied, startsWith('Vibe/'));
    expect(copied, contains('24/12/2026 09:05 · Lecture'));
    expect(copied, contains('StateError: Bad state: x'));
    expect(copied, contains('package:playlist_app/a.dart'));
  });

  testWidgets('clearing asks first, and the row says there is nothing left', (tester) async {
    recordError('Lecture', StateError('x'));
    await pump(tester);
    await openJournal(tester);

    await tester.tap(find.text('Effacer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Lecture'), findsOneWidget);

    await tester.tap(find.text('Effacer'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Effacer')));
    await tester.pumpAndSettle();
    expect(find.text('Aucune erreur enregistrée.'), findsOneWidget);
    expect(find.text('Copier'), findsNothing);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Aucune'), findsOneWidget);
  });

  testWidgets('readable at 200 % on 360 dp, light and dark, with 48 dp buttons', (tester) async {
    recordError('Base de données', StateError('une longue explication ' * 10));
    for (final ThemeData theme in [buildLightTheme(), buildDarkTheme()]) {
      await pump(tester, theme: theme, textScale: 2, size: const Size(360, 700));
      await openJournal(tester);

      expect(tester.takeException(), isNull);
      for (final String label in ['Copier', 'Effacer']) {
        final Finder button =
            find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
        expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
      }
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await tester.pumpWidget(const SizedBox());
    }
  });
}
