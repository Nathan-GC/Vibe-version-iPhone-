import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';

import '../../carousels/presentation/carousel_harness.dart';

void main() {
  late SpaceHarness h;

  setUp(() => h = SpaceHarness()..open());
  tearDown(() => h.close());

  testWidgets('"+" menu: new playlist, import, new carousel; other bar actions stay', (tester) async {
    await h.pump(tester);
    expect(find.byTooltip('Paramètres'), findsOneWidget);
    expect(find.byTooltip('Bibliothèque'), findsOneWidget);
    expect(find.byTooltip('Nettoyage du stockage'), findsOneWidget);

    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    expect(find.text('Nouvelle playlist'), findsOneWidget);
    expect(find.text('Importer une playlist (.json)'), findsOneWidget);
    expect(find.text('Nouveau carrousel'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('"Nouvelle playlist" creates it and opens the editor', (tester) async {
    await h.pump(tester);
    await h.tapAndSettle(tester, find.byTooltip('Ajouter'));
    await h.tapAndSettle(tester, find.text('Nouvelle playlist'));
    await tester.enterText(find.byType(TextField), 'Neuve');
    await tester.pump();
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Créer'));

    final Playlist created = (await tester.runAsync(() => h.db.select(h.db.playlists).getSingle()))!;
    expect(created.title, 'Neuve');
    expect(find.text('EDITEUR ${created.id}'), findsOneWidget);
    await h.teardown(tester);
  });
}
