import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/queue_controller.dart';
import 'package:playlist_app/core/shared/widgets/fast_scrollbar.dart';
import 'package:playlist_app/core/shared/widgets/track_cover.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/player/presentation/queue_screen.dart';
import 'package:playlist_app/features/player/widgets/waveform_indicator.dart';

import '../../core/shared/widgets/track_fixture.dart';

/// Contrôleur dont le titre en cours se change depuis le test.
class _CurrentPlayerController extends PlayerController {
  static Track? initial;
  static final List<int> played = [];

  @override
  Future<void> playTrackAt(int startIndex, {String? playlistId, bool autoplay = true}) async => played.add(startIndex);

  void setStatus(PlaybackStatus status) => state = state.copyWith(status: status);

  @override
  PlayerSnapshot build() => PlayerSnapshot(status: PlaybackStatus.paused, currentTrack: initial);

  void setCurrent(Track track) => state = PlayerSnapshot(status: PlaybackStatus.paused, currentTrack: track);
}

class _IdlePlayerController extends PlayerController {
  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);
}

Track _track(int i) => Track(
      id: 't$i',
      title: 'Track $i',
      album: '',
      releaseYear: 0,
      artists: const ['A'],
      durationSeconds: 180,
      bpm: 120,
      trimStartMs: 0,
      trimEndMs: 0,
      filePath: '/music/t$i.mp3',
      coverArtPath: '',
      tags: const [],
      createdAt: DateTime(2026),
      requiresUserReview: false,
      playCount: 0,
      lastModifiedEpochMs: 0,
      trackNumber: 0,
      discNumber: 0,
      trackCount: 0,
      enrichmentAttempts: 0,
      enrichmentStatus: EnrichmentStatus.pending,
      identityLocked: false,
      overwriteOnEnrich: false,
      releaseDate: '',
    );

/// Hauteur d'une `TrackRow` à l'échelle de texte 1.
const double _row = 64;

void main() {
  final List<Track> tracks = [for (int i = 0; i < 200; i++) _track(i)];

  Future<ScrollController> pumpQueue(WidgetTester tester, int? current) async {
    _CurrentPlayerController.initial = current == null ? null : tracks[current];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        queueTracksProvider.overrideWith((ref) async => tracks),
        playerControllerProvider.overrideWith(_CurrentPlayerController.new),
      ],
      child: const MaterialApp(home: Scaffold(body: QueueScreen(color: Colors.white))),
    ));
    await tester.pump(); // résout la file : pas d'animation à attendre
    await tester.pump();
    return tester.widget<ListView>(find.byType(ListView)).controller!;
  }

  void setCurrent(WidgetTester tester, int i) {
    final ProviderContainer c = ProviderScope.containerOf(tester.element(find.byType(QueueScreen)));
    (c.read(playerControllerProvider.notifier) as _CurrentPlayerController).setCurrent(tracks[i]);
  }

  Future<void> teardown(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(Duration.zero);
  }

  testWidgets('arrival: the current track is the 2nd visible row, positioned at once', (tester) async {
    final ScrollController c = await pumpQueue(tester, 100);
    expect(c.offset, 99 * _row);
    // Ligne précédente = 1re ligne visible, le titre en cours juste dessous.
    expect(tester.getTopLeft(find.text('Track 99')).dy, lessThan(tester.getTopLeft(find.text('Track 100')).dy));
    expect(find.text('Track 98'), findsNothing);
    expect(tester.getTopLeft(find.text('Track 99')).dy - tester.getTopLeft(find.byType(ListView)).dy, lessThan(_row));
    await teardown(tester);
  });

  testWidgets('texts and scrollbar wear the colour of the player buttons, the current track in bold', (tester) async {
    await pumpQueue(tester, 1);
    TextStyle styleOf(String text) => tester.renderObject<RenderParagraph>(find.text(text)).text.style!;

    for (final String text in ['Track 0', 'Track 1']) {
      expect(styleOf(text).color, Colors.white, reason: text);
    }
    // Le sous-titre de `TrackRow` atténue la couleur.
    final Iterable<RenderParagraph> artists = tester.renderObjectList(find.text('A'));
    expect(artists.map((p) => p.text.style!.color).toSet(), {Colors.white.withValues(alpha: 0.75)});
    expect(tester.widget<RawScrollbar>(find.byType(RawScrollbar)).thumbColor, Colors.white.withValues(alpha: 0.5));
    // Tout a la même couleur : le titre en cours se repère à sa graisse, même en pause.
    expect(styleOf('Track 1').fontWeight, FontWeight.w600);
    expect(styleOf('Track 0').fontWeight, FontWeight.w400);
    await teardown(tester);
  });

  testWidgets('first track of the queue: list stays at the top', (tester) async {
    final ScrollController c = await pumpQueue(tester, 0);
    expect(c.offset, 0);
    await teardown(tester);
  });

  testWidgets('no current track: list stays at the top', (tester) async {
    final ScrollController c = await pumpQueue(tester, null);
    expect(c.offset, 0);
    await teardown(tester);
  });

  testWidgets('last track of the queue: offset is capped at the end of the list', (tester) async {
    final ScrollController c = await pumpQueue(tester, 199);
    expect(c.offset, c.position.maxScrollExtent);
    expect(c.offset, lessThan(198 * _row));
    expect(find.text('Track 199'), findsOneWidget);
    await teardown(tester);
  });

  testWidgets('current track change re-centres the list on the new track', (tester) async {
    final ScrollController c = await pumpQueue(tester, 100);
    setCurrent(tester, 101);
    await tester.pumpAndSettle();
    expect(c.offset, 100 * _row);
    await teardown(tester);
  });

  testWidgets('current track change right after a manual scroll does not move the list', (tester) async {
    final ScrollController c = await pumpQueue(tester, 100);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final double manual = c.offset;
    expect(manual, isNot(99 * _row));

    setCurrent(tester, 101);
    await tester.pumpAndSettle();
    expect(c.offset, manual);
    await teardown(tester);
  });

  testWidgets('after the grace period the list follows the current track again', (tester) async {
    final ScrollController c = await pumpQueue(tester, 100);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.pump(kQueueManualScrollGrace + const Duration(seconds: 1));

    setCurrent(tester, 101);
    await tester.pumpAndSettle();
    expect(c.offset, 100 * _row);
    await teardown(tester);
  });

  testWidgets('dragging the always-visible scrollbar thumb jumps through a long queue (Lot 3.1)', (tester) async {
    final List<Track> tracks = [for (int i = 0; i < 500; i++) _track(i)];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        queueTracksProvider.overrideWith((ref) async => tracks),
        playerControllerProvider.overrideWith(_IdlePlayerController.new),
      ],
      child: const MaterialApp(home: Scaffold(body: QueueScreen(color: Colors.white))),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(FastScrollbar), findsOneWidget);
    final RawScrollbar scrollbar = tester.widget(find.byType(RawScrollbar));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.interactive, isTrue);
    expect(find.text('Track 0'), findsOneWidget);

    // Poignée en haut à droite de la liste, glissée jusqu'en bas.
    final Rect list = tester.getRect(find.byType(RawScrollbar));
    await tester.dragFrom(Offset(list.right - 4, list.top + 20), Offset(0, list.height));
    await tester.pumpAndSettle();

    expect(find.text('Track 0'), findsNothing);
    expect(find.text('Track 499'), findsOneWidget);
  });

  testWidgets('the queue is read-only: a long-press drag never reorders it', (tester) async {
    final List<Track> tracks = [for (int i = 0; i < 5; i++) _track(i)];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        queueTracksProvider.overrideWith((ref) async => tracks),
        playerControllerProvider.overrideWith(_IdlePlayerController.new),
      ],
      child: const MaterialApp(home: Scaffold(body: QueueScreen(color: Colors.white))),
    ));
    await tester.pumpAndSettle();

    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(QueueScreen)));
    // Écouteur explicite : la queue est auto-dispose et rien ne l'observe ici
    // (queueTracksProvider est surchargé), son état repartirait sinon à vide.
    final ProviderSubscription<List<String>> queue = container.listen(queueControllerProvider, (_, __) {});
    addTearDown(queue.close);
    final List<String> order = [for (final Track t in tracks) t.id];
    container.read(queueControllerProvider.notifier).restore(order);
    await tester.pumpAndSettle();

    expect(find.byType(ReorderableListView), findsNothing);
    expect(find.byType(ReorderableDragStartListener), findsNothing);
    expect(find.byType(ReorderableDelayedDragStartListener), findsNothing);

    // Appui long puis glissement vers le bas sur la première ligne.
    final TestGesture gesture = await tester.startGesture(tester.getCenter(find.text('Track 0')));
    await tester.pump(const Duration(seconds: 1));
    await gesture.moveBy(const Offset(0, 200));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(container.read(queueControllerProvider), order);
  });

  // Deux titres à trouver, loin l'un de l'autre.
  final List<Track> mixed = [
    for (int i = 0; i < 200; i++)
      i == 150 || i == 180
          ? fakeTrack(id: 't$i', title: 'Track $i', artists: const ['Daft Punk'], album: 'Discovery')
          : tracks[i],
  ];

  /// File [queue] ; [gate] retient la relecture déclenchée par un changement de file.
  Future<void> pumpPage(
    WidgetTester tester, {
    List<Track>? queue,
    Track? current,
    Color color = Colors.white,
    Completer<void> Function()? gate,
    Widget? bottomBar,
    double textScale = 1,
  }) async {
    final List<Track> data = queue ?? mixed;
    _CurrentPlayerController.initial = current;
    _CurrentPlayerController.played.clear();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        queueTracksProvider.overrideWith((ref) async {
          if (ref.watch(queueControllerProvider).isNotEmpty) await gate?.call().future;
          return data;
        }),
        playerControllerProvider.overrideWith(_CurrentPlayerController.new),
      ],
      child: MaterialApp(
        theme: ThemeData.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          bottomNavigationBar: bottomBar,
          body: QueueScreen(color: color),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }

  ScrollController listController(WidgetTester tester) => tester.widget<ListView>(find.byType(ListView)).controller!;

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pump();
  }

  testWidgets('page title, and search only from 12 tracks', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pumpPage(tester, queue: tracks.sublist(0, 11));
    expect(tester.getSemantics(find.text('Liste de lecture')), isSemantics(label: 'Liste de lecture', isHeader: true));
    expect(find.byType(TextField), findsNothing);
    await teardown(tester);

    await pumpPage(tester, queue: tracks.sublist(0, 12));
    expect(find.text('Liste de lecture'), findsOneWidget);
    expect(find.text('Rechercher un titre'), findsOneWidget);
    await teardown(tester);
    semantics.dispose();
  });

  testWidgets('each row shows the cover, the title and « Artist · Album »', (tester) async {
    await pumpPage(tester, current: mixed[150]);
    final Finder row = find.ancestor(of: find.text('Track 150'), matching: find.byType(TrackRow));
    expect(find.descendant(of: row, matching: find.byType(TrackCover)), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Daft Punk · Discovery')), findsOneWidget);
    expect(tester.getSize(row).height, _row);
    await teardown(tester);
  });

  testWidgets('title, search field and messages wear the player colour, even on the light theme', (tester) async {
    const Color color = Color(0xFF00FF88);
    await pumpPage(tester, color: color);
    Color? paint(String text) => tester.renderObject<RenderParagraph>(find.text(text)).text.style!.color;
    Color? icon(IconData data) => IconTheme.of(tester.element(find.byIcon(data))).color;

    expect(paint('Liste de lecture'), color);
    expect(paint('Rechercher un titre'), color.withValues(alpha: 0.7));
    expect(icon(Icons.search), color);
    await search(tester, 'zzz');
    final EditableText input = tester.widget(find.byType(EditableText));
    expect(input.style.color, color);
    expect(input.cursorColor, color);
    expect(icon(Icons.clear), color);
    expect(paint('Aucun titre ne correspond à cette recherche.'), color);
    await teardown(tester);
  });

  testWidgets('search filters, and a tap plays at the index of the full queue', (tester) async {
    await pumpPage(tester, current: mixed[100]);
    await tester.showKeyboard(find.byType(TextField));
    await search(tester, 'daft');
    expect(find.byType(TrackRow), findsNWidgets(2));
    expect(listController(tester).offset, 0);

    await tester.tap(find.text('Track 150'));
    await tester.pump();
    expect(_CurrentPlayerController.played, [150]);
    expect(tester.testTextInput.isVisible, isFalse);
    await teardown(tester);
  });

  testWidgets('no match: message at the top of the list area, not in the middle', (tester) async {
    await pumpPage(tester);
    await search(tester, 'zzz');
    final Finder message = find.text('Aucun titre ne correspond à cette recherche.');
    expect(find.byType(TrackRow), findsNothing);
    expect(tester.getTopLeft(message).dy - tester.getBottomLeft(find.byType(TextField)).dy, lessThan(40));
    await teardown(tester);
  });

  testWidgets('a track change during a search leaves the list alone, clearing returns to the current', (tester) async {
    await pumpPage(tester, current: mixed[100]);
    await search(tester, 'track');
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.pump(kQueueManualScrollGrace + const Duration(seconds: 1));
    final double offset = listController(tester).offset;

    setCurrent(tester, 120);
    await tester.pumpAndSettle();
    expect(listController(tester).offset, offset);

    await tester.tap(find.byTooltip('Effacer'));
    await tester.pump();
    // Sans animation : en place dès la première image.
    expect(listController(tester).offset, 119 * _row);
    await teardown(tester);
  });

  testWidgets('a reload of the queue keeps the search field and its text', (tester) async {
    final Completer<void> reload = Completer<void>();
    await pumpPage(tester, gate: () => reload);
    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(QueueScreen)));
    await search(tester, 'daft');

    container.read(queueControllerProvider.notifier).restore([for (final Track t in mixed) t.id]);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.widgetWithText(TextField, 'daft'), findsOneWidget);

    reload.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(TrackRow), findsNWidgets(2));
    await teardown(tester);
  });

  testWidgets('a queue shrunk below 12 tracks is not filtered by a hidden search', (tester) async {
    final List<Track> data = [...mixed];
    await pumpPage(tester, queue: data);
    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(QueueScreen)));
    await search(tester, 'daft');

    data.removeRange(3, data.length);
    container.read(queueControllerProvider.notifier).restore(const ['t0', 't1', 't2']);
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(TrackRow), findsNWidgets(3));
    await teardown(tester);
  });

  testWidgets('white equaliser over the cover only while the current track plays', (tester) async {
    await pumpPage(tester, color: Colors.green, current: mixed[0]);
    expect(find.byType(WaveformIndicator), findsNothing);

    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(QueueScreen)));
    (container.read(playerControllerProvider.notifier) as _CurrentPlayerController).setStatus(PlaybackStatus.playing);
    await tester.pump();
    final WaveformIndicator bars = tester.widget(find.byType(WaveformIndicator));
    expect(bars.isPlaying, isTrue);
    expect(bars.color, Colors.white);
    await teardown(tester);
  });

  testWidgets('keyboard open on a page that is not resized: the last result can be reached', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    await pumpPage(tester, bottomBar: const SizedBox(height: 80));
    await tester.showKeyboard(find.byType(TextField));
    await search(tester, 'track');
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    listController(tester).jumpTo(listController(tester).position.maxScrollExtent);
    await tester.pump();
    // Juste au-dessus du clavier : la barre d'onglets n'est pas comptée deux fois.
    expect(tester.getRect(find.byType(ListView)).bottom, 340);
    expect(tester.getRect(find.ancestor(of: find.text('Track 199'), matching: find.byType(TrackRow))).bottom, 340);

    // Défiler range le clavier.
    await tester.drag(find.byType(ListView), const Offset(0, 100));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    await teardown(tester);
  });

  testWidgets('200 % text on a 360 × 640 screen: nothing overflows, keyboard open or not', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.reset);
    final List<Track> long = [
      for (int i = 0; i < 20; i++)
        fakeTrack(id: 't$i', title: 'Un titre vraiment très long numéro $i', album: 'Un album au nom interminable'),
    ];
    await pumpPage(tester, queue: long, current: long[5], textScale: 2, bottomBar: const SizedBox(height: 80));
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await search(tester, 'zzz');
    expect(tester.takeException(), isNull);
    await teardown(tester);
  });
}
