import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/fast_scrollbar.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/core/shared/widgets/local_track_picker_sheet.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';

import 'track_fixture.dart';

void main() {
  Track? picked;
  late bool closed;

  Future<void> open(WidgetTester tester, List<Track> library, {Set<String> unavailable = const {}}) async {
    picked = null;
    closed = false;
    await tester.pumpWidget(ProviderScope(
      overrides: [libraryTracksProvider.overrideWith((ref) => Stream.value(library))],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await LocalTrackPickerSheet.show(context, title: 'Associer', unavailableIds: unavailable);
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('uses the shared bricks and searches title, artists and album without accents', (tester) async {
    await open(tester, [
      fakeTrack(id: 'a', title: 'Halo', artists: ['Beyoncé'], album: 'Été'),
      fakeTrack(id: 'b', title: 'Creep', artists: ['Radiohead']),
    ]);
    expect(find.byType(TrackRow), findsNWidgets(2));
    expect(find.byType(ListSearchField), findsOneWidget);
    expect(find.byType(FastScrollbar), findsOneWidget);
    expect(find.text('Beyoncé · Été'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ete beyonce');
    await tester.pumpAndSettle();
    expect(find.text('Halo'), findsOneWidget);
    expect(find.text('Creep'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();
    expect(find.text('Aucun morceau ne correspond.'), findsOneWidget);
  });

  testWidgets('an unavailable track shows its label and cannot be picked', (tester) async {
    await open(tester, [fakeTrack(id: 'a', title: 'Halo'), fakeTrack(id: 'b', title: 'Creep')], unavailable: {'a'});
    expect(find.text('Déjà associé à un autre titre'), findsOneWidget);
    await tester.tap(find.text('Halo'));
    await tester.pumpAndSettle();
    expect(closed, isFalse);
    await tester.tap(find.text('Creep'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'b');
  });

  testWidgets('stays limited to 200 results, and the thumb scrolls without closing the sheet', (tester) async {
    await open(tester, [for (int i = 0; i < 500; i++) fakeTrack(id: '$i', title: 'T$i')]);
    final ListView list = tester.widget(find.byType(ListView));
    expect((list.childrenDelegate as SliverChildBuilderDelegate).childCount, 200);
    expect(list.itemExtent, 64);

    final Rect area = tester.getRect(find.byType(ListView));
    await tester.timedDragFrom(Offset(area.right - 4, area.top + 24), const Offset(0, 200), const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(list.controller!.offset, greaterThan(2000));
    expect(closed, isFalse);
  });
}
