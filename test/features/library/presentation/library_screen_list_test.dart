import 'dart:async';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/widgets/track_actions_sheet.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/database/track_auto_enricher.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/library/presentation/library_screen.dart';
import 'package:playlist_app/features/library/presentation/metadata_editor_modal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/shared/widgets/track_fixture.dart';

/// Enrichissement qui ne finit jamais : la barre de progression reste affichée.
class _StuckEnricher implements TrackAutoEnricher {
  @override
  Future<bool> enrichTrack(
          {required String trackId,
          required String title,
          required List<String> artists,
          bool singleAttempt = false}) =>
      Completer<bool>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<Track> _many(int count) => [
      for (int i = 0; i < count; i++)
        fakeTrack(id: 't$i', title: 'Morceau $i', artists: ['Artiste $i'], album: 'Disque $i'),
    ];

void main() {
  late AppDatabase db;

  setUp(() {
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() => db.close());

  Future<void> pump(WidgetTester tester, List<Track> tracks) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        libraryTracksProvider.overrideWith((ref) => Stream.value(tracks)),
        duplicateTrackGroupsProvider.overrideWith((ref) => Stream.value(const [])),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  void phone(WidgetTester tester, {double textScale = 1}) {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('a row shows the cover, "Artist · Album", the duration and the sparkle button', (tester) async {
    await pump(tester, [
      fakeTrack(title: 'One More Time', artists: ['Daft Punk'], album: 'Discovery'),
    ]);

    expect(find.byType(TrackRow), findsOneWidget);
    expect(find.byType(TrackCover), findsOneWidget);
    expect(find.text('Daft Punk · Discovery'), findsOneWidget);
    expect(find.text('3:00'), findsOneWidget);
    expect(find.byTooltip('Enrichir (pochette HD + genres)'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('the search field only appears from 12 tracks', (tester) async {
    await pump(tester, _many(11));
    expect(find.byType(TextField), findsNothing);
    await unmount(tester);

    await pump(tester, _many(12));
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Titre, artiste ou album'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('searches by title, artist and album, with a message when nothing matches', (tester) async {
    await pump(tester, [
      ..._many(12),
      fakeTrack(id: 'x', title: 'Aerodynamic', artists: ['Daft Punk'], album: 'Discovery'),
    ]);

    for (final String query in ['aerodyn', 'daft', 'discovery']) {
      await search(tester, query);
      expect(find.byType(TrackRow), findsOneWidget, reason: query);
      expect(find.text('Aerodynamic'), findsOneWidget, reason: query);
    }

    await search(tester, 'zzz');
    expect(find.byType(TrackRow), findsNothing);
    expect(find.text('Aucun titre ne correspond à cette recherche.'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('search and category filter both apply; chip counts keep the whole library', (tester) async {
    await pump(tester, [
      ..._many(11),
      fakeTrack(id: 'a', title: 'Neon ouvert'),
      fakeTrack(id: 'b', title: 'Neon fini').copyWith(enrichmentStatus: EnrichmentStatus.enrichedAutoItunes),
    ]);

    await tester.tap(find.text('Renommé et enrichi (1)'));
    await tester.pumpAndSettle();
    await search(tester, 'neon');

    expect(find.byType(TrackRow), findsOneWidget);
    expect(find.text('Neon fini'), findsOneWidget);
    expect(find.text('À enrichir (12)'), findsOneWidget);
    expect(find.text('Renommé et enrichi (1)'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('during a search the buttons fold away and the field keeps the keyboard', (tester) async {
    await pump(tester, _many(30));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await search(tester, 'm');

    expect(find.text('Importer des MP3'), findsNothing);
    expect(find.text('Fusionner des artistes'), findsNothing);
    expect(find.text('À enrichir (30)'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);

    await search(tester, '');
    expect(find.text('Importer des MP3'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('a track to rename is flagged on its cover and in its subtitle', (tester) async {
    await pump(tester, [fakeTrack().copyWith(requiresUserReview: true)]);

    expect(find.descendant(of: find.byType(TrackRow), matching: find.byIcon(Icons.warning_amber_outlined)),
        findsOneWidget);
    expect(find.text(' · à renommer'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('tap opens the metadata editor', (tester) async {
    await pump(tester, [fakeTrack(title: 'Ouvre-moi')]);
    await tester.tap(find.text('Ouvre-moi'));
    await tester.pumpAndSettle();

    expect(find.byType(MetadataEditorModal), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('long press opens the track actions, with the category change', (tester) async {
    await pump(tester, [fakeTrack(title: 'Ouvre-moi')]);
    await tester.longPress(find.text('Ouvre-moi'));
    await tester.pumpAndSettle();

    expect(tester.widget<TrackActionsSheet>(find.byType(TrackActionsSheet)).showChangeCategory, isTrue);
    await unmount(tester);
  });

  testWidgets('the progress bar stays visible once the list is scrolled', (tester) async {
    phone(tester);
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.runAsync(() async {
      for (int i = 0; i < 30; i++) {
        await TrackRepository(db).upsertTrack(ScannedTrack(
          id: 'd$i',
          title: 'Morceau $i',
          album: '',
          primaryArtist: 'Artiste',
          artists: const ['Artiste'],
          filePath: '/music/d$i.mp3',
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
        trackAutoEnricherProvider.overrideWithValue(_StuckEnricher()),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await settle();
    await tester.tap(find.byTooltip('Enrichir les titres « À enrichir »'));
    await settle();
    await tester.tap(find.text('API iTunes / Apple Music'));
    await settle();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Importer des MP3'), findsNothing, reason: 'les boutons défilent avec la liste');
    expect(find.byType(LinearProgressIndicator).hitTestable(), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('360 x 640, text at 200 % and keyboard open: no overflow', (tester) async {
    phone(tester, textScale: 2);
    await pump(tester, [
      ..._many(14),
      fakeTrack(id: 'r', title: 'Un titre vraiment très long à renommer').copyWith(requiresUserReview: true)
    ]);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(find.byType(TextField), 100, scrollable: find.byType(Scrollable).first);
    await tester.showKeyboard(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await search(tester, 'long');
    await tester.scrollUntilVisible(find.byType(TrackRow), 100, scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
    await unmount(tester);
  });

  testWidgets('2 000 tracks: only the visible rows are built', (tester) async {
    phone(tester);
    await pump(tester, _many(2000));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();

    expect(tester.widgetList(find.byType(TrackRow, skipOffstage: false)).length, inInclusiveRange(1, 30));
    await unmount(tester);
  });
}
