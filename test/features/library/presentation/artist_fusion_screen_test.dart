import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/artist_track_count.dart';
import 'package:playlist_app/features/library/presentation/artist_fusion_screen.dart';

import '../../../core/shared/widgets/scrollbar_drag.dart';

void main() {
  Future<void> pumpScreen(WidgetTester tester, List<String> names) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        allArtistsWithTrackCountProvider.overrideWith(
            (ref) async => [for (final String name in names) ArtistTrackCount(artistName: name, trackCount: 2)]),
      ],
      child: const MaterialApp(home: ArtistFusionScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('dragging the scrollbar thumb reaches the last artist', (tester) async {
    await pumpScreen(tester, [for (int i = 0; i < 100; i++) 'Artiste $i']);
    expect(find.text('Artiste 99'), findsNothing);
    await dragThumbToBottom(tester);
    expect(find.text('Artiste 99'), findsOneWidget);
  });

  testWidgets('search ignores accents and punctuation, and stays even for a short list', (tester) async {
    await pumpScreen(tester, ['Beyoncé', 'AC/DC', 'Queen']);
    expect(find.byType(ListSearchField), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'beyonce');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Beyoncé'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'acdc');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'AC/DC'), findsOneWidget);
    expect(find.byType(ListTile), findsOneWidget);

    await tester.tap(find.byTooltip('Effacer'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(3));
  });

  testWidgets('nothing to list: the message, no scrollbar', (tester) async {
    await pumpScreen(tester, const []);
    expect(find.text('Aucun artiste.'), findsOneWidget);
    expect(find.byType(RawScrollbar), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
