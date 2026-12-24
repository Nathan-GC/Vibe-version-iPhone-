import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/playlist_card.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/playlists/domain/playlist_summary.dart';

void main() {
  late AppDatabase db;
  late Playlist playlist;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'P'));
    playlist = await db.select(db.playlists).getSingle();
  });

  tearDown(() => db.close());

  // Ce que le résumé compte est vérifié dans playlist_summaries_test.dart.
  Future<void> pump(WidgetTester tester, PlaylistSummary? summary,
      {String? subtitle, Playlist? shown, double textScale = 1}) async {
    // Arbre neuf : un ProviderScope gardé conserverait le flux précédent.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playlistSummariesProvider.overrideWith((ref) => Stream.value({if (summary != null) 'p': summary})),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Builder(
              builder: (context) => Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: PlaylistCard.heightOf(context),
                  child: PlaylistCard(playlist: shown ?? playlist, subtitle: subtitle, onTap: () {}),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('subtitle counts readable tracks, singular and plural', (tester) async {
    await pump(tester, const PlaylistSummary(visible: 1));
    expect(find.text('1 titre'), findsOneWidget);
    // Absente du résumé : aucun titre.
    await pump(tester, null);
    expect(find.text('0 titre'), findsOneWidget);
  });

  testWidgets('missing tracks are reported, and nothing else', (tester) async {
    await pump(tester, const PlaylistSummary(visible: 2, missing: 3));
    expect(find.text('2 titres · 3 introuvables'), findsOneWidget);
    expect(find.textContaining('Par'), findsNothing);
  });

  testWidgets('a subtitle given by the caller wins', (tester) async {
    await pump(tester, const PlaylistSummary(visible: 1), subtitle: '34 titres de Queen');
    expect(find.text('34 titres de Queen'), findsOneWidget);
    expect(find.text('1 titre'), findsNothing);
  });

  testWidgets('artist playlist without any cover shows a person', (tester) async {
    await pump(tester, null, shown: playlist.copyWith(artistKey: const Value('queen')));
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    expect(find.byIcon(Icons.queue_music), findsNothing);
  });

  testWidgets('a long name takes two lines, its subtitle right below', (tester) async {
    final Playlist long = playlist.copyWith(title: 'Tous les titres importés depuis longtemps');
    await pump(tester, const PlaylistSummary(visible: 1), shown: long);
    final Finder title = find.text(long.title);
    expect(tester.getSize(title).height, 2 * 20);
    expect(tester.getTopLeft(find.text('1 titre')).dy, tester.getBottomLeft(title).dy + 2);

    await pump(tester, const PlaylistSummary(visible: 1));
    expect(tester.getSize(find.text('P')).height, 20);
    expect(tester.getTopLeft(find.text('1 titre')).dy, tester.getBottomLeft(find.text('P')).dy + 2);
  });

  // Titres : 16 × 1,25 par ligne ; sous-titre : 12 × 1,35.
  testWidgets('announced height: two title lines, one subtitle line, two in large text', (tester) async {
    Future<double> height(double textScale) async {
      await pump(tester, null, textScale: textScale);
      return tester.getSize(find.byType(PlaylistCard)).height;
    }

    expect(await height(1), 152 + 8 + 2 + 2 * 20 + 17);
    expect(await height(2), 152 + 8 + 2 + 2 * 40 + 2 * 33);
  });

  testWidgets('height follows the text scale: no overflow at 200 %', (tester) async {
    await pump(tester, const PlaylistSummary(visible: 1, missing: 1), textScale: 2);
    expect(tester.takeException(), isNull);
  });
}
