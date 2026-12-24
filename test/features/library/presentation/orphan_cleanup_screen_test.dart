import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/purge/orphan_track.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/library/presentation/orphan_cleanup_providers.dart';
import 'package:playlist_app/features/library/presentation/orphan_cleanup_screen.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';
import '../../../core/shared/widgets/track_fixture.dart';
import '../../../support/app_fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  Future<void> pumpScreen(WidgetTester tester, int count, {ThemeData? theme}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        orphanTracksProvider.overrideWith((ref) async => [
              for (int i = 0; i < count; i++)
                OrphanTrack(
                  track: fakeTrack(id: 't$i', title: 'Titre $i', cover: '/covers/$i.jpg'),
                  fileSizeBytes: 3 * 1024 * 1024,
                ),
            ]),
      ],
      child: MaterialApp(theme: theme, home: const OrphanCleanupScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging the scrollbar thumb reaches the last orphan', (tester) async {
    await pumpScreen(tester, 100);
    expect(find.text('Titre 99'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.text('Titre 99'), findsOneWidget);
  });

  testWidgets('a row shows cover and subtitle, and tapping it checks then unchecks', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pumpScreen(tester, 1);
    expect(tester.widget<TrackCover>(find.byType(TrackCover)).path, '/covers/0.jpg');
    expect(find.text('Artiste · 3,0 Mo · Jamais écouté'), findsOneWidget);
    expect(find.bySemanticsLabel('Sélectionner Titre 0'), findsOneWidget);

    await tester.tap(find.text('Titre 0'));
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    expect(find.text('Supprimer 1 titre'), findsOneWidget);

    await tester.tap(find.text('Titre 0'));
    await tester.pump();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    expect(find.text('Supprimer 1 titre'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('rows have the fixed TrackRow height, without overflow at 200 % on 360 dp', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpScreen(tester, 20);
    expect(tester.takeException(), isNull);
    // La place manque dans la barre de titre : le bouton devient une icône.
    expect(find.byTooltip('Tout sélectionner'), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(TrackRow), 100, scrollable: find.byType(Scrollable).first);
    expect(tester.widget<SliverFixedExtentList>(find.byType(SliverFixedExtentList)).itemExtent,
        TrackRow.extentOf(tester.element(find.byType(TrackRow).first)));
  });

  testWidgets('a sentence says what these titles are, and scrolls away with the list', (tester) async {
    await pumpScreen(tester, 100);
    final Finder sentence = find.text(
      'Ces titres ne sont dans aucune playlist, à part « Tous les titres importés » et celles des artistes.',
    );
    expect(sentence, findsOneWidget);
    await dragThumbToBottom(tester);
    expect(sentence, findsNothing);
  });

  for (final double scale in const [1, 2]) {
    testWidgets('long names, a selection, text x$scale on 360 x 640: no overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          orphanTracksProvider.overrideWith((ref) async => [
                OrphanTrack(
                  track: fakeTrack(title: 'Un titre interminable ' * 6, artists: ['Un artiste interminable ' * 6]),
                  fileSizeBytes: 999 * 1024 * 1024,
                ),
              ]),
        ],
        child: MaterialApp(theme: buildDarkTheme(), home: const OrphanCleanupScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byType(Checkbox), 100, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(find.text('Supprimer 1 titre'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('on a 360 dp phone, the title is whole next to the longest button', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, 3, theme: buildLightTheme());
    await tester.tap(find.text('Tout sélectionner'));
    await tester.pump();
    expect(find.text('Tout désélectionner'), findsOneWidget);
    final Finder title = find.descendant(of: find.byType(AppBar), matching: find.textContaining('Nettoyage'));
    expect(tester.renderObject<RenderParagraph>(title).didExceedMaxLines, isFalse);
  });

  testWidgets('no orphan: the message, no scrollbar', (tester) async {
    await pumpScreen(tester, 0);
    expect(find.text('Rien à nettoyer'), findsOneWidget);
    expect(find.byType(RawScrollbar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
