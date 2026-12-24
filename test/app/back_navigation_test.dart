import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/app/app.dart';
import 'package:playlist_app/app/router.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/player_immersive_mode_provider.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';
import 'package:playlist_app/core/purge/purge_providers.dart';
import 'package:playlist_app/core/shared/widgets/mini_player.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/cover_art/remote_cover_auto_trigger.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/core/storage/metadata_extractor/embedded_cover_backfill.dart';
import 'package:playlist_app/core/system/focus_keep_screen_on.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_providers.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_repository.dart';
import 'package:playlist_app/features/discovery/data/search_providers.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/presentation/artist_profile_screen.dart';
import 'package:playlist_app/features/discovery/presentation/discovery_screen.dart';
import 'package:playlist_app/features/discovery/presentation/import_screen.dart';
import 'package:playlist_app/features/library/data/library_rescan_providers.dart';
import 'package:playlist_app/features/library/data/library_rescan_service.dart';
import 'package:playlist_app/features/library/presentation/library_screen.dart';
import 'package:playlist_app/features/library/presentation/orphan_cleanup_screen.dart';
import 'package:playlist_app/features/player/presentation/master_player_screen.dart';
import 'package:playlist_app/features/player/presentation/queue_screen.dart';
import 'package:playlist_app/features/playlists/presentation/editor/playlist_editor_screen.dart';
import 'package:playlist_app/features/playlists/presentation/personal_space_screen.dart';
import 'package:playlist_app/features/settings/presentation/legal_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/shared/widgets/track_fixture.dart';
import '../features/carousels/presentation/carousel_harness.dart';
import '../features/discovery/data/fake_itunes.dart';
import '../support/app_fonts.dart';

const int _discovery = 0;
const int _player = 1;
const int _space = 2;

/// Lecteur sans moteur audio, avec un titre chargé (le Focus en exige un).
class _Player extends RecordingPlayer {
  @override
  PlayerSnapshot build() => PlayerSnapshot(status: PlaybackStatus.paused, currentTrack: fakeTrack());

  void setStatus(PlaybackStatus status) => state = state.copyWith(status: status);

  void playlist(String id) => state = state.copyWith(currentPlaylistId: id);

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();
}

class _Notifications implements LocalNotificationService {
  void Function()? onTap;

  // `requestIOSPermission` n'existe que dans la version iPhone ; ce test est commun.
  @override
  Future<void> initialize({void Function()? onNotificationTap, bool requestIOSPermission = true}) async =>
      onTap = onNotificationTap;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CoverTrigger implements RemoteCoverAutoTrigger {
  @override
  Future<int> runPass() async => 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CoverBackfill implements EmbeddedCoverBackfill {
  @override
  Future<void> runOnce() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Rescan implements LibraryRescanService {
  @override
  Future<void> runIfPending() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _KeepScreenOn implements KeepScreenOnPlatform {
  @override
  Future<void> setKeepScreenOn(bool enabled) async {}

  @override
  Future<bool> isPowerSaveMode() async => false;

  @override
  Stream<bool> get powerSaveModeChanges => const Stream.empty();
}

void main() {
  setUpAll(loadAppFonts);

  final SpaceHarness h = SpaceHarness();
  late _Notifications notifications;
  // Sorties de l'app demandées et modes système appliqués.
  late int quits;
  late List<String> uiModes;
  // Dernière réponse donnée à Android : « c'est Flutter qui gère Retour ». Avec le
  // retour prédictif, à `false` l'app serait quittée sans passer par nos règles.
  bool? handlesBack;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
    });
    h.open();
  });
  tearDown(h.close);

  /// Le fond animé du Lecteur ne s'arrête jamais : pas de `pumpAndSettle`.
  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  /// [loaded] : un titre est chargé dans le lecteur.
  Future<ProviderContainer> pumpApp(WidgetTester tester, {bool loaded = true}) async {
    quits = 0;
    uiModes = [];
    handlesBack = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') quits++;
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') handlesBack = call.arguments as bool;
      if (call.method == 'SystemChrome.setEnabledSystemUIMode') uiModes.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.physicalSize = const Size(412, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    notifications = _Notifications();
    h.player = loaded ? _Player() : RecordingPlayer();
    final FakeItunes itunes = FakeItunes();
    // `appRouter` est global : chaque test repart du Lecteur.
    appRouter.go('/player');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(h.db),
        playerControllerProvider.overrideWith(() => h.player),
        keepScreenOnPlatformProvider.overrideWithValue(_KeepScreenOn()),
        localNotificationServiceProvider.overrideWithValue(notifications),
        purgeCheckOnLaunchProvider.overrideWith((ref) async {}),
        remoteCoverAutoTriggerProvider.overrideWithValue(_CoverTrigger()),
        embeddedCoverBackfillProvider.overrideWithValue(_CoverBackfill()),
        libraryRescanServiceProvider.overrideWithValue(_Rescan()),
        artistMetadataApiProvider.overrideWithValue(itunes.api()),
        searchRepositoryProvider.overrideWith((ref) => SearchRepository(h.db, MetadataApiClient(dio: itunes.dio))),
        autocompleteRepositoryProvider.overrideWith(
          (ref) => AutocompleteRepository(ref.watch(searchRepositoryProvider), MetadataApiClient(dio: itunes.dio)),
        ),
      ],
      child: const PlaylistApp(),
    ));
    await settle(tester);
    return ProviderScope.containerOf(tester.element(find.byType(PlaylistApp)));
  }

  int tab(WidgetTester tester) => tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

  Future<void> choose(WidgetTester tester, int index) async {
    const List<String> labels = ['Découverte', 'Lecteur', 'Espace'];
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(labels[index])));
    await settle(tester);
  }

  Future<void> back(WidgetTester tester) async {
    expect(handlesBack, isTrue, reason: 'Android ne transmettrait pas ce Retour à Flutter');
    await tester.binding.handlePopRoute();
    await settle(tester);
  }

  /// Balayage vers la gauche, en haut de la page : hors du curseur de lecture.
  Future<void> openQueue(WidgetTester tester) async {
    await tester.flingFrom(const Offset(340, 120), const Offset(-300, 0), 1500);
    await settle(tester);
    expect(find.byType(QueueScreen), findsOneWidget);
  }

  testWidgets('back walks the tabs the way they were visited, then leaves the app once', (tester) async {
    await pumpApp(tester);
    await choose(tester, _discovery);
    await choose(tester, _space);

    await back(tester);
    expect(tab(tester), _discovery);
    await back(tester);
    expect(tab(tester), _player);
    expect(quits, 0);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('a tab visited twice comes back twice, and tapping the current tab adds nothing', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    await choose(tester, _space);
    await choose(tester, _space);
    await choose(tester, _discovery);
    await choose(tester, _space);
    await choose(tester, _space);

    for (final int expected in [_discovery, _space, _player]) {
      await back(tester);
      expect(tab(tester), expected);
      expect(container.read(playerImmersiveModeProvider), isFalse);
    }
    expect(quits, 0);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('reaching the player with the bar forgets the tabs left behind', (tester) async {
    await pumpApp(tester);
    await choose(tester, _discovery);
    await choose(tester, _space);
    await choose(tester, _player);

    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('starting a playlist shows the player, not the queue left open, and forgets the tabs', (tester) async {
    await tester.runAsync(() => h.playlist('p1', 'Rock', tracks: 2));
    await pumpApp(tester);
    await openQueue(tester);
    await choose(tester, _discovery);
    await choose(tester, _space);

    await tester.tap(find.text('Rock'));
    await settle(tester);
    expect(h.player.played, ['p1']);
    expect(tab(tester), _player);
    expect(find.byType(QueueScreen), findsNothing);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('a page opened over a tab closes first, the tab and the history stay', (tester) async {
    await pumpApp(tester);
    await choose(tester, _space);
    await choose(tester, _discovery);
    appRouter.push('/settings/legal');
    await settle(tester);

    await back(tester);
    expect(find.byType(LegalScreen), findsNothing);
    expect(tab(tester), _discovery);
    await back(tester);
    expect(tab(tester), _space);
    expect(quits, 0);

    await h.teardown(tester);
  });

  testWidgets('back from the queue shows the player, and the next one leaves the app', (tester) async {
    await pumpApp(tester);
    await openQueue(tester);

    await back(tester);
    expect(find.byType(QueueScreen), findsNothing);
    expect(find.byType(MasterPlayerScreen), findsOneWidget);
    expect(quits, 0);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('the queue left open is still there when back returns to the player tab', (tester) async {
    await pumpApp(tester);
    await openQueue(tester);
    await choose(tester, _space);

    await back(tester);
    expect(tab(tester), _player);
    expect(find.byType(QueueScreen), findsOneWidget);
    expect(quits, 0);

    await h.teardown(tester);
  });

  testWidgets('in Focus mode back leaves Focus first, then the app', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    expect(uiModes.last, 'SystemUiMode.edgeToEdge');
    container.read(playerImmersiveModeProvider.notifier).set(true);
    await settle(tester);
    expect(uiModes.last, 'SystemUiMode.immersiveSticky');

    await back(tester);
    expect(container.read(playerImmersiveModeProvider), isFalse);
    expect(uiModes.last, 'SystemUiMode.edgeToEdge');
    expect(quits, 0);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('leaving the player tab ends Focus, and back returns without it', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    container.read(playerImmersiveModeProvider.notifier).set(true);
    await settle(tester);
    // La barre est repliée en Focus : l'onglet se change comme le ferait le code.
    appRouter.go('/space');
    await settle(tester);
    expect(uiModes.last, 'SystemUiMode.edgeToEdge');

    await back(tester);
    expect(tab(tester), _player);
    expect(container.read(playerImmersiveModeProvider), isFalse);
    expect(uiModes.last, 'SystemUiMode.edgeToEdge');
    expect(quits, 0);

    await h.teardown(tester);
  });

  testWidgets('back during a search brings the carousels back before walking the tabs', (tester) async {
    await pumpApp(tester);
    await choose(tester, _discovery);
    String field() => tester.widget<TextField>(find.byType(TextField)).controller!.text;
    final Finder carousels = find.text('Range tes artistes');

    // Texte tapé, sans valider.
    await tester.enterText(find.byType(TextField), 'queen');
    await settle(tester);
    expect(carousels, findsNothing);
    await back(tester);
    expect(field(), '');
    expect(carousels, findsOneWidget);
    expect(tab(tester), _discovery);

    // Résultats affichés.
    await tester.enterText(find.byType(TextField), 'queen');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(find.text('Aucun résultat'), findsOneWidget);
    await back(tester);
    expect(field(), '');
    expect(carousels, findsOneWidget);
    expect(tab(tester), _discovery);

    // Une seule lettre : pas encore de suggestions, mais le champ n'est pas vide.
    await tester.enterText(find.byType(TextField), 'q');
    await settle(tester);
    await back(tester);
    expect(field(), '');
    expect(tab(tester), _discovery);

    await back(tester);
    expect(tab(tester), _player);
    expect(find.byType(DiscoveryScreen), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('the cleanup notification opens over the page, back returns to it', (tester) async {
    await pumpApp(tester);
    await choose(tester, _space);

    notifications.onTap!();
    await settle(tester);
    expect(find.byType(OrphanCleanupScreen), findsOneWidget);

    await back(tester);
    expect(find.byType(OrphanCleanupScreen), findsNothing);
    expect(find.byType(PersonalSpaceScreen), findsOneWidget);
    expect(quits, 0);
    await back(tester);
    expect(tab(tester), _player);

    await h.teardown(tester);
  });

  testWidgets('the keyboard leaves the player tab its size, and reaches the queue', (tester) async {
    await pumpApp(tester);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    await settle(tester);
    // La barre du bas grandit avec la même animation que pour le Focus (1,5 s).
    await settle(tester);
    final Size closed = tester.getSize(find.byType(MasterPlayerScreen));
    // Comme Android : clavier ouvert, la marge de la barre système tombe à 0.
    void keyboard() {
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = FakeViewPadding.zero;
    }

    keyboard();
    await settle(tester);
    expect(tester.getSize(find.byType(MasterPlayerScreen)), closed);
    await openQueue(tester);
    expect(MediaQuery.viewInsetsOf(tester.element(find.byType(QueueScreen))).bottom, 300);

    // Les deux autres onglets se réduisent toujours.
    await choose(tester, _space);
    expect(tester.getSize(find.byType(PersonalSpaceScreen)).height, 900 - 300);

    await h.teardown(tester);
  });

  // --- Mini-lecteur -------------------------------------------------------

  final Finder mini = find.byType(MiniPlayer);
  final Finder miniTitle = find.descendant(of: find.byType(MiniPlayer), matching: find.text('Titre'));

  Future<void> open(WidgetTester tester, String location) async {
    appRouter.push(location);
    await settle(tester);
  }

  testWidgets('the mini player sits above the tabs of Discovery and Space, never on the player', (tester) async {
    await pumpApp(tester);
    expect(mini, findsNothing);
    Finder label(String text) => find.descendant(of: find.byType(NavigationBar), matching: find.text(text));

    for (final String name in ['Découverte', 'Espace']) {
      await tester.tap(label(name));
      await tester.pump();
      await tester.pump();
      expect(miniTitle, findsOneWidget, reason: name);
      expect(tester.getRect(mini).bottom, tester.getRect(find.byType(NavigationBar)).top, reason: name);
      await settle(tester);
    }
    await tester.tap(label('Lecteur'));
    await tester.pump();
    await tester.pump();
    expect(mini, findsNothing);

    await h.teardown(tester);
  });

  testWidgets('turned off in the settings, the mini player never shows, not even for one frame', (tester) async {
    await (await SharedPreferences.getInstance()).setBool('player.mini_player', false);
    await pumpApp(tester);

    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Découverte')));
    for (int frame = 0; frame < 5; frame++) {
      await tester.pump();
      expect(miniTitle, findsNothing, reason: 'image $frame');
    }
    expect(tester.getSize(mini).height, 0);

    await h.teardown(tester);
  });

  testWidgets('the editor, artist, library and import pages carry the mini player', (tester) async {
    await tester.runAsync(() => h.playlist('p1', 'Rock', tracks: 2));
    await pumpApp(tester);
    await choose(tester, _space);

    final Map<String, Type> pages = {
      '/space/playlist/p1/edit': PlaylistEditorScreen,
      ArtistProfileScreen.locationFor('Queen'): ArtistProfileScreen,
      '/space/library': LibraryScreen,
      '/discovery/import': ImportScreen,
    };
    for (final MapEntry<String, Type> page in pages.entries) {
      await open(tester, page.key);
      expect(find.byType(page.value), findsOneWidget);
      expect(miniTitle, findsOneWidget, reason: page.key);
      expect(tester.getRect(mini).bottom, 900, reason: page.key);
      await back(tester);
    }

    await h.teardown(tester);
  });

  testWidgets('the mini player opens the player, not the queue left open, and forgets the tabs', (tester) async {
    await pumpApp(tester);
    await openQueue(tester);
    await choose(tester, _discovery);
    await choose(tester, _space);

    await tester.tap(miniTitle);
    await settle(tester);
    expect(tab(tester), _player);
    expect(find.byType(QueueScreen), findsNothing);
    await back(tester);
    expect(quits, 1);

    await h.teardown(tester);
  });

  testWidgets('with nothing loaded no room is taken, and a page keeps the system area', (tester) async {
    await pumpApp(tester, loaded: false);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    await choose(tester, _space);
    expect(tester.getSize(mini).height, 0);

    await open(tester, '/space/library');
    expect(tester.getSize(mini).height, 48);
    expect(find.descendant(of: mini, matching: find.byType(TrackRow)), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('the last library title rests on the mini player, without a second system margin', (tester) async {
    await tester.runAsync(() => h.playlist('p1', 'Rock', tracks: 20));
    await pumpApp(tester);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    await open(tester, '/space/library');
    final ScrollController list = tester.widget<CustomScrollView>(find.byType(CustomScrollView)).controller!;
    list.jumpTo(list.position.maxScrollExtent);
    await settle(tester);

    final Finder rows = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(TrackRow));
    final double lowest = [for (final Element e in rows.evaluate()) tester.getRect(find.byWidget(e.widget)).bottom]
        .reduce((a, b) => a > b ? a : b);
    expect(lowest, tester.getRect(mini).top);

    await h.teardown(tester);
  });

  /// Playlist de deux titres déjà enregistrés, ouverte dans la page d'édition.
  Future<void> openEditor(WidgetTester tester) async {
    await tester.runAsync(() async {
      await h.playlist('p1', 'Rock', tracks: 2);
      await h.db
          .update(h.db.playlistTracks)
          .write(const PlaylistTracksCompanion(isPendingPlacement: Value(false), addedSinceSave: Value(false)));
    });
    await pumpApp(tester);
    await choose(tester, _space);
    await open(tester, '/space/playlist/p1/edit');
  }

  List<String> editorTitles(WidgetTester tester) => [
        for (final TrackRow row in tester
            .widgetList<TrackRow>(find.descendant(of: find.byType(CustomScrollView), matching: find.byType(TrackRow))))
          row.title,
      ];

  /// Monte « T1 » au-dessus de « T0 », sans enregistrer.
  Future<void> reorder(WidgetTester tester) async {
    final Finder second = find.widgetWithText(TrackRow, 'T1');
    final double extent = tester.getSize(second).height;
    final TestGesture gesture = await tester
        .startGesture(tester.getCenter(find.descendant(of: second, matching: find.byIcon(Icons.drag_handle))));
    await tester.pump(const Duration(milliseconds: 100));
    for (int i = 0; i < 12; i++) {
      await gesture.moveBy(Offset(0, -(extent + 8) / 12));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await settle(tester);
    expect(editorTitles(tester), ['T1', 'T0']);
  }

  Future<List<String>> savedOrder(WidgetTester tester) async => [
        for (final PlaylistTrack row in (await tester
            .runAsync(() => (h.db.select(h.db.playlistTracks)..orderBy([(t) => OrderingTerm.asc(t.position)])).get()))!)
          row.trackId,
      ];

  testWidgets('with unsaved changes the mini player asks first, and closing the question changes nothing',
      (tester) async {
    await openEditor(tester);
    await reorder(tester);

    await tester.tap(miniTitle);
    await settle(tester);
    expect(find.text('Attention, vous n\'avez pas enregistré'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await settle(tester);

    expect(find.byType(PlaylistEditorScreen), findsOneWidget);
    expect(editorTitles(tester), ['T1', 'T0']);
    expect(await savedOrder(tester), ['p1-0', 'p1-1']);

    await h.teardown(tester);
  });

  for (final (String answer, List<String> saved) in [
    ('Enregistrer', ['p1-1', 'p1-0']),
    ('Ne pas enregistrer', ['p1-0', 'p1-1']),
  ]) {
    testWidgets('« $answer », asked by the mini player, ends on the player', (tester) async {
      await openEditor(tester);
      await reorder(tester);

      await tester.tap(miniTitle);
      await settle(tester);
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(answer)));
      await settle(tester);

      expect(find.byType(PlaylistEditorScreen), findsNothing);
      expect(find.byType(MasterPlayerScreen), findsOneWidget);
      expect(tab(tester), _player);
      expect(await savedOrder(tester), saved);

      await h.teardown(tester);
    });
  }

  testWidgets('on an unchanged editor the mini player opens the player at once', (tester) async {
    await openEditor(tester);

    await tester.tap(miniTitle);
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PlaylistEditorScreen), findsNothing);
    expect(tab(tester), _player);

    await h.teardown(tester);
  });

  // --- Lecteur plein écran --------------------------------------------------

  void systemBar(WidgetTester tester) {
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
  }

  Material tabBarGround(WidgetTester tester) =>
      tester.widget(find.descendant(of: find.byType(NavigationBar), matching: find.byType(Material)).first);
  Color? tabLabel(WidgetTester tester, String text) => tester
      .renderObject<RenderParagraph>(find.descendant(of: find.byType(NavigationBar), matching: find.text(text)))
      .text
      .style!
      .color;

  testWidgets('the player goes behind the tab bar, its controls and the other tabs stay above it', (tester) async {
    await pumpApp(tester);
    systemBar(tester);
    await settle(tester);
    expect(tester.getRect(find.byType(NavigationBar)).top, 900 - 48 - 80);
    expect(tester.getRect(find.byType(MasterPlayerScreen)).bottom, 900);
    expect(tester.getRect(find.byTooltip('Ajouter à une playlist')).bottom, lessThanOrEqualTo(900 - 48 - 80));

    await openQueue(tester);
    expect(tester.getRect(find.byType(QueueScreen)).bottom, 900);

    for (final (int index, Type page) in [(_discovery, DiscoveryScreen), (_space, PersonalSpaceScreen)]) {
      await choose(tester, index);
      expect(tester.getRect(find.byType(page)).bottom, tester.getRect(mini).top, reason: '$page');
      expect(MediaQuery.paddingOf(tester.element(find.byType(page))).bottom, 0, reason: '$page');
    }

    await h.teardown(tester);
  });

  testWidgets('a hidden tab is not laid out again while the bar folds for Focus', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    systemBar(tester);
    await choose(tester, _space);
    final Finder space = find.byType(PersonalSpaceScreen, skipOffstage: false);
    final Size shown = tester.getSize(space);
    await choose(tester, _player);
    expect(tester.getSize(space), shown);
    container.read(playerImmersiveModeProvider.notifier).set(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.getSize(space), shown);

    await h.teardown(tester);
  });

  testWidgets('over the player the bar shows the vibe and wears its colour, elsewhere those of the theme',
      (tester) async {
    await tester.runAsync(() async {
      await h.playlist('p1', 'Rock', tracks: 2);
      await h.db.update(h.db.playlists).write(const PlaylistsCompanion(vibeStyle: Value(VibePreset.organic)));
    });
    await pumpApp(tester);
    (h.player as _Player).playlist('p1');
    await settle(tester);
    expect(tabBarGround(tester).color!.a, 0);
    expect(tabLabel(tester, 'Lecteur'), VibePreset.organic.accentColor);
    expect(tabLabel(tester, 'Espace'), VibePreset.organic.accentColor);

    await choose(tester, _space);
    final ColorScheme scheme = Theme.of(tester.element(find.byType(PersonalSpaceScreen))).colorScheme;
    expect(tabBarGround(tester).color, scheme.surfaceContainer);
    expect(tabLabel(tester, 'Espace'), scheme.onSurface);

    await h.teardown(tester);
  });

  testWidgets('the sheet opened from the player covers the tab bar', (tester) async {
    await tester.runAsync(() => h.playlist('p1', 'Rock', tracks: 2));
    await pumpApp(tester);
    systemBar(tester);
    await settle(tester);
    final Offset space = tester.getCenter(find.text('Espace'));

    await tester.tap(find.byTooltip('Ajouter à une playlist'));
    await settle(tester);
    expect(tester.getRect(find.byType(BottomSheet)).bottom, 900);
    // Toucher où est la barre : la feuille, pas l'onglet du dessous.
    await tester.tapAt(space);
    await settle(tester);
    expect(tab(tester), _player);

    await h.teardown(tester);
  });

  testWidgets('from the queue, tapping the tab of the player brings the player back', (tester) async {
    await pumpApp(tester);
    await openQueue(tester);

    await choose(tester, _player);
    expect(find.byType(QueueScreen), findsNothing);
    expect(tab(tester), _player);
    expect(quits, 0);

    await h.teardown(tester);
  });

  testWidgets('in Focus the bar leaves by the bottom, and a tap where it was only ends Focus', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    systemBar(tester);
    await settle(tester);
    final Offset space = tester.getCenter(find.text('Espace'));

    container.read(playerImmersiveModeProvider.notifier).set(true);
    await settle(tester);
    await settle(tester);
    expect(tester.getRect(find.byType(NavigationBar)).top, greaterThanOrEqualTo(900));
    await tester.tapAt(space);
    await settle(tester);
    expect(container.read(playerImmersiveModeProvider), isFalse);
    expect(tab(tester), _player);

    await h.teardown(tester);
  });

  testWidgets('the icons of the system bars read on what is behind them', (tester) async {
    await tester.runAsync(() => h.playlist('p1', 'Rock', tracks: 2));
    await pumpApp(tester);
    systemBar(tester);
    (h.player as _Player).playlist('p1');
    await settle(tester);
    // OLED : noir en haut comme en bas, sur le thème clair.
    expect(SystemChrome.latestStyle!.statusBarIconBrightness, Brightness.light);
    expect(SystemChrome.latestStyle!.systemNavigationBarIconBrightness, Brightness.light);
    expect(SystemChrome.latestStyle!.systemNavigationBarColor, Colors.transparent);

    await choose(tester, _space);
    expect(SystemChrome.latestStyle!.statusBarIconBrightness, Brightness.dark);
    expect(SystemChrome.latestStyle!.systemNavigationBarIconBrightness, Brightness.dark);

    await h.teardown(tester);
  });

  testWidgets('a player that finds no readable file says so, once per try, from any tab', (tester) async {
    await pumpApp(tester);
    await choose(tester, _space);
    final _Player player = h.player as _Player;
    expect(find.byType(SnackBar), findsNothing);

    player.setStatus(PlaybackStatus.idle);
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('introuvables ou illisibles'), findsOneWidget);

    await h.teardown(tester);
  });
}
