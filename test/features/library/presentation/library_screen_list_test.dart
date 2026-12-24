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
import 'package:playlist_app/core/storage/database/library_category.dart';
import 'package:playlist_app/core/storage/database/track_auto_enricher.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/core/storage/database/duplicate_track_group.dart';
import 'package:playlist_app/core/storage/scanner/scanned_track.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/library/data/library_rescan_providers.dart';
import 'package:playlist_app/features/library/presentation/library_screen.dart';
import 'package:playlist_app/features/library/presentation/metadata_editor_modal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/shared/widgets/track_fixture.dart';
import '../../../support/app_fonts.dart';

/// Enrichissement qui ne finit jamais : la barre de progression reste affichée.
class _StuckEnricher implements TrackAutoEnricher {
  @override
  Future<bool> enrichTrack({required String trackId, required String title, required List<String> artists}) =>
      Completer<bool>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Enrichissement qui avance d'un titre à la demande du test.
class _StepEnricher implements TrackAutoEnricher {
  final List<Completer<bool>> calls = [];

  @override
  Future<bool> enrichTrack({required String trackId, required String title, required List<String> artists}) {
    calls.add(Completer<bool>());
    return calls.last.future;
  }

  /// Ce que répond le bouton ✨ d'un titre.
  bool? answer;
  int nowCalls = 0;

  @override
  Future<bool?> enrichTrackNow({required String trackId, required String title, required List<String> artists}) async {
    nowCalls++;
    return answer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<Track> _many(int count) => [
      for (int i = 0; i < count; i++)
        fakeTrack(id: 't$i', title: 'Morceau $i', artists: ['Artiste $i'], album: 'Disque $i'),
    ];

void main() {
  late AppDatabase db;

  setUpAll(loadAppFonts);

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
        duplicateTrackGroupsProvider.overrideWithValue(const AsyncData([])),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, ProviderContainer container) async {
    await tester
        .pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: LibraryScreen())));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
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
    expect(find.byTooltip('Enrichir (pochette et infos)'), findsOneWidget);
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

  testWidgets('the progress of an enrichment redraws its line, not the list', (tester) async {
    final _StepEnricher enricher = _StepEnricher();
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tester.runAsync(() async {
      for (int i = 0; i < 3; i++) {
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
        trackAutoEnricherProvider.overrideWithValue(enricher),
      ],
      child: const MaterialApp(home: LibraryScreen()),
    ));
    await settle();
    await tester.tap(find.byTooltip('Enrichir les titres « À enrichir »'));
    await settle();
    await tester.tap(find.text('API iTunes / Apple Music'));
    await settle();
    expect(find.text('Enrichissement 1 / 3...'), findsOneWidget);
    final Widget list = tester.widget(find.byType(CustomScrollView));

    enricher.calls.single.complete(false);
    await settle();

    expect(find.text('Enrichissement 2 / 3...'), findsOneWidget);
    expect(identical(tester.widget(find.byType(CustomScrollView)), list), isTrue);
    await unmount(tester);
  });

  group('enrichment session', () {
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    Future<ProviderContainer> open(WidgetTester tester, _StepEnricher enricher, {int tracks = 3}) async {
      await tester.runAsync(() async {
        for (int i = 0; i < tracks; i++) {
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
      final ProviderContainer container = ProviderContainer(overrides: [
        appDatabaseProvider.overrideWithValue(db),
        trackAutoEnricherProvider.overrideWithValue(enricher),
      ]);
      addTearDown(container.dispose);
      await show(tester, container);
      return container;
    }

    Future<void> startAll(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Enrichir les titres « À enrichir »'));
      await settle(tester);
      await tester.tap(find.text('API iTunes / Apple Music'));
      await settle(tester);
    }

    testWidgets('the progress is still there on coming back, and only one pass can be started', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      final ProviderContainer container = await open(tester, enricher);
      await startAll(tester);

      await unmount(tester);
      await show(tester, container);

      expect(find.text('Enrichissement 1 / 3...'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      final Finder sparkle =
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Enrichir les titres « À enrichir »');
      expect(tester.widget<IconButton>(sparkle).onPressed, isNull);
      expect(enricher.calls, hasLength(1));
      await unmount(tester);
    });

    testWidgets('« Arrêter » ends the pass after the current title', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      await open(tester, enricher);
      await startAll(tester);
      // Écran étroit et grand texte une fois la question de la source passée.
      phone(tester, textScale: 2);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);

      await tester.tap(find.widgetWithText(TextButton, 'Arrêter'));
      await tester.pump();
      expect(find.text('Arrêt après ce titre...'), findsOneWidget);
      enricher.calls.single.complete(false);
      await settle(tester);

      expect(enricher.calls, hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('no network: the pass stops and says so', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      await open(tester, enricher);
      await startAll(tester);

      // Rien consigné en base : la recherche n'a pas abouti.
      for (int i = 0; i < 3; i++) {
        enricher.calls[i].complete(false);
        await settle(tester);
      }

      expect(find.text('Enrichissement arrêté : pas de connexion.'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(AlertDialog), findsNothing, reason: 'pas de fusion proposée après une panne');
      await unmount(tester);
    });

    testWidgets('« Réenrichir » asked during a pass runs right after it', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      final ProviderContainer container = await open(tester, enricher, tracks: 1);
      await startAll(tester);

      container.read(enrichAllRequestProvider.notifier).request();
      await settle(tester);
      expect(container.read(enrichAllRequestProvider), isFalse);
      await tester.tap(find.text('API iTunes / Apple Music'));
      await settle(tester);
      expect(enricher.calls, hasLength(1), reason: 'à la suite, pas en même temps');

      // Passe en cours sans réponse (rien consigné) : ses reprises, puis la suivante.
      for (int i = 0; i < 4; i++) {
        enricher.calls[i].complete(false);
        await settle(tester);
      }
      expect(enricher.calls.length, greaterThan(3));
      await unmount(tester);
    });

    testWidgets('one progress bar at a time, the enrichment one before the rescan banner', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      final ProviderContainer container = await open(tester, enricher);
      container.read(libraryRescanProgressProvider.notifier).set((done: 1, total: 5));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      await startAll(tester);

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Arrêter'), findsOneWidget);
      expect(find.textContaining('Mise à jour des métadonnées'), findsNothing);
      await unmount(tester);
    });

    testWidgets('✨ on one title tries once, and offers « Réessayer » without an answer', (tester) async {
      final _StepEnricher enricher = _StepEnricher();
      await open(tester, enricher, tracks: 1);

      await tester.tap(find.byTooltip('Enrichir (pochette et infos)'));
      await settle(tester);

      expect(find.text('Pas de réponse du catalogue en ligne.'), findsOneWidget);
      expect(enricher.nowCalls, 1);
      expect(enricher.calls, isEmpty);

      enricher.answer = false;
      await tester.tap(find.text('Réessayer'));
      await settle(tester);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);

      expect(enricher.nowCalls, 2);
      expect(find.text('Aucune correspondance trouvée'), findsOneWidget);
      await unmount(tester);
    });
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

  group('passe visuelle', () {
    final Track toRename = fakeTrack(id: 'r', title: 'À nommer').copyWith(requiresUserReview: true);
    final Track toEnrich = fakeTrack(id: 'e', title: 'À compléter');
    final Track done =
        fakeTrack(id: 'd', title: 'Fini').copyWith(enrichmentStatus: EnrichmentStatus.enrichedAutoItunes);

    Future<ProviderContainer> open(
      WidgetTester tester,
      List<Track> tracks, {
      Size size = const Size(412, 915),
      double textScale = 1,
      Brightness brightness = Brightness.light,
      List<DuplicateTrackGroup> duplicates = const [],
      TrackAutoEnricher? enricher,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final ProviderContainer container = ProviderContainer(overrides: [
        appDatabaseProvider.overrideWithValue(db),
        libraryTracksProvider.overrideWith((ref) => Stream.value(tracks)),
        duplicateTrackGroupsProvider.overrideWithValue(AsyncData(duplicates)),
        if (enricher != null) trackAutoEnricherProvider.overrideWithValue(enricher),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: brightness == Brightness.light ? buildLightTheme() : buildDarkTheme(),
          home: const LibraryScreen(),
        ),
      ));
      await tester.pumpAndSettle();
      return container;
    }

    Finder button(String label) => find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>());

    testWidgets('import and merge share a line at 100 % on 412 dp', (tester) async {
      await open(tester, [toEnrich]);
      final Rect import = tester.getRect(button('Importer des MP3'));
      final Rect merge = tester.getRect(button('Fusionner des artistes'));
      expect(merge.center.dy, import.center.dy);
      expect(merge.left, greaterThan(import.right));
      await unmount(tester);
    });

    testWidgets('import and merge stack at 200 % on 360 dp', (tester) async {
      await open(tester, [toEnrich], size: const Size(360, 640), textScale: 2);
      expect(
        tester.getRect(button('Fusionner des artistes')).top,
        greaterThanOrEqualTo(tester.getRect(button('Importer des MP3')).bottom),
      );
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('categories and duplicates share one scrolling line, categories listed even at zero', (tester) async {
      await open(tester, [toEnrich],
          size: const Size(360, 640),
          duplicates: [
            DuplicateTrackGroup(title: 'Fini', artist: 'Artiste', tracks: [done, done]),
          ]);
      final List<Finder> chips = [
        for (final String label in [
          'À renommer (0)',
          'À enrichir (1)',
          'Renommé et enrichi (0)',
          'Doublons détectés (1)',
        ])
          find.text(label),
      ];
      expect({for (final Finder chip in chips) tester.getCenter(chip).dy}, hasLength(1));
      expect(tester.getRect(chips.last).left, greaterThan(360));

      await tester.drag(chips.first, const Offset(-900, 0));
      await tester.pumpAndSettle();
      expect(tester.getRect(chips.last).right, lessThanOrEqualTo(360));
      await unmount(tester);
    });

    testWidgets('the chosen category is scrolled into view', (tester) async {
      final ProviderContainer container = await open(tester, [done], size: const Size(360, 640), textScale: 2);
      final Finder chosen = find.widgetWithText(FilterChip, 'Renommé et enrichi (1)');
      expect(tester.getRect(chosen).left, greaterThan(360));

      container.read(libraryFilterProvider.notifier).toggleCategory(LibraryCategory.done);
      await tester.pumpAndSettle();

      expect(tester.getRect(chosen).left, inInclusiveRange(0, 359));
      // La coche recouvrirait l'icône de la catégorie.
      expect(tester.widget<FilterChip>(chosen).showCheckmark, isFalse);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('✨ stays on titles to rename or enrich only, durations stay aligned', (tester) async {
      await open(tester, [toRename, toEnrich, done]);
      Finder sparkle(String title) => find.descendant(
            of: find.widgetWithText(TrackRow, title),
            matching: find.byTooltip('Enrichir (pochette et infos)'),
          );
      expect(sparkle('À nommer'), findsOneWidget);
      expect(sparkle('À compléter'), findsOneWidget);
      expect(sparkle('Fini'), findsNothing);
      expect({for (int i = 0; i < 3; i++) tester.getRect(find.text('3:00').at(i)).right}, hasLength(1));
      await unmount(tester);
    });

    testWidgets('an enriched title offers « Enrichir à nouveau » on long press, others do not', (tester) async {
      final _StepEnricher enricher = _StepEnricher()..answer = true;
      await open(tester, [toEnrich, done], enricher: enricher);

      await tester.longPress(find.text('À compléter'));
      await tester.pumpAndSettle();
      expect(find.text('Enrichir à nouveau'), findsNothing);
      Navigator.of(tester.element(find.byType(TrackActionsSheet))).pop();
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Fini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enrichir à nouveau'));
      await tester.pumpAndSettle();
      expect(enricher.nowCalls, 1);
      expect(find.byType(TrackActionsSheet), findsNothing);
      await unmount(tester);
    });

    testWidgets('outside the library, the actions sheet has no « Enrichir à nouveau »', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) =>
                  TextButton(onPressed: () => TrackActionsSheet.show(context, done), child: const Text('open')),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(TrackActionsSheet), findsOneWidget);
      expect(find.text('Enrichir à nouveau'), findsNothing);
      await unmount(tester);
    });

    for (final Size size in const [Size(360, 640), Size(412, 915)]) {
      for (final double scale in const [1, 2]) {
        for (final Brightness brightness in Brightness.values) {
          testWidgets('no overflow: ${size.width.toInt()} dp, text x$scale, ${brightness.name}', (tester) async {
            final String long = 'Un titre vraiment interminable ' * 4;
            await open(
              tester,
              [
                toRename.copyWith(title: long, artists: [long], durationSeconds: 5999),
                for (int i = 0; i < 14; i++) done.copyWith(id: 'x$i'),
              ],
              size: size,
              textScale: scale,
              brightness: brightness,
              duplicates: [
                DuplicateTrackGroup(title: long, artist: long, tracks: [done, done])
              ],
            );
            expect(tester.takeException(), isNull);
            await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            await unmount(tester);
          });
        }
      }
    }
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
