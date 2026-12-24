import 'dart:ui' show Tristate;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/list_search_field.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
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

  testWidgets('each artist shows a cover, and a checked one is announced as selected', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pumpScreen(tester, ['Queen']);
    expect(find.byType(TrackCover), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNothing);
    bool selected() => tester.getSemantics(find.byType(ListTile)).flagsCollection.isSelected == Tristate.isTrue;
    // Celle de la ligne : le sélecteur de mode a sa propre coche.
    final Finder mark = find.descendant(of: find.byType(ListTile), matching: find.byIcon(Icons.check));
    expect(selected(), isFalse);
    expect(mark, findsNothing);

    await tester.tap(find.byType(ListTile));
    await tester.pumpAndSettle();

    expect(selected(), isTrue);
    expect(mark, findsOneWidget);
    semantics.dispose();
  });

  for (final double scale in const [1, 2]) {
    testWidgets('long names, one selected, text x$scale on 360 x 640: no overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final List<String> names = ['Un artiste interminable ' * 4, 'Un autre artiste interminable ' * 4];
      await pumpScreen(tester, names);
      expect(tester.takeException(), isNull);
      // Une ligne géante dépasse de l'écran : on touche son haut.
      await tester.tapAt(tester.getTopLeft(find.byType(ListTile).first) + const Offset(40, 24));
      await tester.pumpAndSettle();
      expect(find.text('1 sélectionné'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('checking more artists does not take room from the list', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpScreen(tester, [for (int i = 0; i < 6; i++) 'Un artiste numéro $i']);
    double listHeight() => tester.getSize(find.byType(ListView)).height;

    await tester.tap(find.byType(ListTile).at(0));
    await tester.pumpAndSettle();
    final double withOne = listHeight();
    for (int i = 1; i < 4; i++) {
      await tester.tap(find.byType(ListTile).at(i));
    }
    await tester.pumpAndSettle();

    expect(find.byType(InputChip), findsNWidgets(4));
    expect(listHeight(), withOne);
  });

  testWidgets('nothing to list: the message, no scrollbar', (tester) async {
    await pumpScreen(tester, const []);
    expect(find.textContaining('Aucun artiste'), findsOneWidget);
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
      expect(find.text('3 sélectionnés'), findsOneWidget);

      await tester.tap(find.text('Fusion automatique'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lancer la fusion automatique'));
      await settle(tester);
      await tester.tap(find.text('Fusion manuelle'));
      await settle(tester);

      expect(find.text('2 sélectionnés'), findsOneWidget);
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
