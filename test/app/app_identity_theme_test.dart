import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/app/app.dart';
import 'package:playlist_app/app/router.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';
import 'package:playlist_app/core/purge/purge_providers.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';
import 'package:playlist_app/features/settings/presentation/legal_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_fonts.dart';

class _FakeNotifications implements LocalNotificationService {
  @override
  Future<void> initialize({void Function()? onNotificationTap, bool requestIOSPermission = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Lecteur factice dont la playlist en cours se change depuis le test.
class _SwitchablePlayerController extends PlayerController {
  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  void playlist(String? id) => state = PlayerSnapshot(status: PlaybackStatus.idle, currentPlaylistId: id);
}

Playlist _playlist(String id, {required VibePreset preset, String accentHex = '', List<String> bgColors = const []}) =>
    Playlist(
      id: id,
      title: id,
      description: '',
      version: 1,
      tags: const [],
      vibeStyle: preset,
      bgColors: bgColors,
      customBackgroundImagePath: '',
      windowBackgroundImagePath: '',
      customAccentColor: accentHex,
      coverImagePath: '',
      createdAt: DateTime(2026),
      customEffect: VibeCustomEffect.fluid,
      customBackgroundVideoPath: '',
      showCoverImage: true,
      manualOrder: false,
      windowAnimation: WindowAnimation.neon,
      windowRain: true,
    );

void main() {
  setUpAll(loadAppFonts);

  late _SwitchablePlayerController player;

  Future<ProviderContainer> pumpApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
    });
    player = _SwitchablePlayerController();
    final Map<String, Playlist> playlists = {
      'red': _playlist('red', preset: VibePreset.custom, accentHex: 'FFFF0000', bgColors: ['FF300000', 'FF600000']),
      'preset': _playlist('preset', preset: VibePreset.values.firstWhere((p) => p != VibePreset.custom)),
    };
    await tester.pumpWidget(ProviderScope(
      overrides: [
        localNotificationServiceProvider.overrideWithValue(_FakeNotifications()),
        purgeCheckOnLaunchProvider.overrideWith((ref) async {}),
        playerControllerProvider.overrideWith(() => player),
        playlistByIdProvider.overrideWith((ref, id) => Stream.value(playlists[id])),
        allPlaylistsProvider.overrideWith((ref) => Stream.value(playlists.values.toList())),
      ],
      child: const PlaylistApp(),
    ));
    await tester.pump(const Duration(seconds: 1));
    return ProviderScope.containerOf(tester.element(find.byType(PlaylistApp)));
  }

  MaterialApp materialApp(WidgetTester tester) => tester.widget<MaterialApp>(find.byType(MaterialApp));

  testWidgets('a single theme animation, 800 ms, follows a change made in Settings', (tester) async {
    await pumpApp(tester);

    // Au-dessus des pages : les widgets Material ont les leurs, plus bas.
    expect(
      find.ancestor(of: find.byType(Navigator).first, matching: find.byType(AnimatedTheme)),
      findsOneWidget,
    );
    expect(materialApp(tester).themeAnimationDuration, const Duration(milliseconds: 800));
    expect(materialApp(tester).themeAnimationCurve, Curves.easeInOutCubic);
  });

  testWidgets('the saved theme is on screen from the very first frame', (tester) async {
    SharedPreferences.setMockInitialValues({
      'onboarding.full_scan_completed': true,
      'legal.accepted_version': LegalScreen.lastUpdated,
      'theme.mode': 'dark',
      'theme.accent_color_argb': 0xFF9B51E0,
    });
    final ProviderContainer container = ProviderContainer(overrides: [
      localNotificationServiceProvider.overrideWithValue(_FakeNotifications()),
      purgeCheckOnLaunchProvider.overrideWith((ref) async {}),
      playerControllerProvider.overrideWith(_SwitchablePlayerController.new),
      allPlaylistsProvider.overrideWith((ref) => Stream.value(const [])),
    ]);
    addTearDown(container.dispose);

    await restoreThemePreferences(container);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const PlaylistApp()));

    expect(materialApp(tester).themeMode, ThemeMode.dark);
    expect(
      materialApp(tester).darkTheme!.colorScheme.primary,
      ColorScheme.fromSeed(seedColor: const Color(0xFF9B51E0), brightness: Brightness.dark).primary,
    );
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('the app theme follows the accent color and theme mode chosen in Settings', (tester) async {
    final ProviderContainer container = await pumpApp(tester);
    const Color violet = Color(0xFF9B51E0);

    expect(materialApp(tester).theme!.colorScheme.primary,
        ColorScheme.fromSeed(seedColor: kAccentColorChoices.first).primary);

    container.read(userAccentColorProvider.notifier).setAccentColor(violet);
    container.read(globalThemeModeProvider.notifier).setThemeMode(ThemeMode.dark);
    await tester.pump(const Duration(seconds: 1));

    final ColorScheme light = ColorScheme.fromSeed(seedColor: violet);
    final ColorScheme dark = ColorScheme.fromSeed(seedColor: violet, brightness: Brightness.dark);
    expect(materialApp(tester).theme!.colorScheme.primary, light.primary);
    expect(materialApp(tester).darkTheme!.colorScheme.primary, dark.primary);
    expect(materialApp(tester).themeMode, ThemeMode.dark);
  });

  testWidgets('the app theme ignores the Vibe of the playlist being played', (tester) async {
    await pumpApp(tester);
    final ColorScheme before = materialApp(tester).theme!.colorScheme;
    final ColorScheme beforeDark = materialApp(tester).darkTheme!.colorScheme;

    for (final String? id in ['red', 'preset', null]) {
      player.playlist(id);
      await tester.pump(const Duration(seconds: 1));
      expect(materialApp(tester).theme!.colorScheme, before, reason: 'playlist $id (clair)');
      expect(materialApp(tester).darkTheme!.colorScheme, beforeDark, reason: 'playlist $id (sombre)');
    }
  });

  testWidgets('what Flutter writes itself is in French, whatever the language of the phone', (tester) async {
    await pumpApp(tester);

    final MaterialLocalizations texts = MaterialLocalizations.of(tester.element(find.byType(Navigator).first));
    expect((texts.backButtonTooltip, texts.pasteButtonLabel), ('Retour', 'Coller'));
  });

  // go_router choisit ses pages d'après le `MaterialApp` qu'il reconnaît. Avec
  // celui de `flutter/material.dart` (abandonné au profit de `material_ui`), il
  // n'en trouvait plus : pages sans aucune transition, sans la moindre erreur.
  testWidgets('a page opened from the app slides in instead of appearing at once', (tester) async {
    await pumpApp(tester);

    appRouter.push('/settings/legal');
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final ModalRoute<Object?> route = ModalRoute.of(tester.element(find.byType(LegalScreen)))!;
    expect(route.transitionDuration, greaterThan(Duration.zero));
  });
}
