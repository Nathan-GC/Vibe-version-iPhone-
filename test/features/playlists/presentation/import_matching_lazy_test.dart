import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/playlist_manifest/manifest_track_ref.dart';
import 'package:playlist_app/features/playlists/data/import_track_matcher.dart';
import 'package:playlist_app/features/playlists/presentation/import/import_matching_screen.dart';

void main() {
  testWidgets('only the cards near the screen are built', (tester) async {
    final plan = ImportTrackMatcher(const [])
        .plan([for (int i = 1; i <= 300; i++) ManifestTrackRef(title: 'Titre $i', artist: 'A')]);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: ImportMatchingScreen(playlistTitle: 'Mix', plan: plan)),
    ));

    expect(find.text('Titre 1'), findsOneWidget);
    expect(find.text('Laisser grisé').evaluate().length, lessThan(20));
    await tester.scrollUntilVisible(find.text('Titre 12'), 400);
    expect(find.text('Titre 12'), findsOneWidget);
  });
}
