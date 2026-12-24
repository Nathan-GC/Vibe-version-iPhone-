import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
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

  group('with a library', () {
    late AppDatabase db;

    setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
    tearDown(() => db.close());

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
    }

    Future<void> pumpLibrary(WidgetTester tester, {TrackRepository? repository}) async {
      await tester.runAsync(() async {
        int i = 0;
        for (final String artist in ['Daft Punk', 'DAFT PUNK', 'Queen']) {
          await TrackRepository(db).upsertTrack(ScannedTrack(
            id: 't${i++}',
            title: 'Titre $i',
            album: '',
            primaryArtist: artist,
            artists: [artist],
            filePath: '/music/$i.mp3',
            durationMs: 180000,
            requiresUserReview: false,
            trimStartMs: 0,
            trimEndMs: 0,
          ));
        }
      });
      await tester.pumpWidget(ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          if (repository != null) trackRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(home: ArtistFusionScreen()),
      ));
      await settle(tester);
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Duration.zero);
    }

    testWidgets('after an automatic merge, the selection forgets the names that are gone', (tester) async {
      await pumpLibrary(tester);
      for (final String name in ['Daft Punk', 'DAFT PUNK', 'Queen']) {
        await tester.tap(find.widgetWithText(ListTile, name));
        await tester.pump();
      }
      expect(find.text('3 sélectionné(s)'), findsOneWidget);

      await tester.tap(find.text('Fusion automatique'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lancer la fusion automatique'));
      await settle(tester);
      await tester.tap(find.text('Fusion manuelle'));
      await settle(tester);

      expect(find.text('2 sélectionné(s)'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a refused merge or rename: message, buttons usable again', (tester) async {
      await pumpLibrary(tester, repository: _RefusingRepository(db));

      await tester.tap(find.text('Fusion automatique'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lancer la fusion automatique'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Fusion impossible'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);

      await tester.tap(find.text('Fusion manuelle'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ListTile, 'Queen'));
      await tester.pump();
      await tester.tap(find.text('Renommer'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Valider'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Renommer')).onPressed, isNotNull);
      await unmount(tester);
    });
  });
}

class _RefusingRepository extends TrackRepository {
  _RefusingRepository(super.db);

  @override
  Future<int> mergeDuplicateCaseArtists() async => throw StateError('base occupée');

  @override
  Future<void> renameOrMergeArtists(List<String> sourceNames, String targetName) async =>
      throw StateError('base occupée');
}
