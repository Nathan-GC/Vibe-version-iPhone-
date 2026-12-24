import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/audio_engine/player_controller.dart';
import '../core/audio_engine/player_immersive_mode_provider.dart';
import '../core/navigation/active_tab_provider.dart';
import '../core/navigation/open_player.dart';
import '../core/navigation/shell_route_visibility.dart';
import '../core/shared/widgets/mini_player.dart';
import '../core/system/focus_keep_screen_on.dart';
import '../core/theme/vibe_engine/active_vibe_provider.dart';
import '../core/theme/vibe_engine/vibe_readability.dart';
import '../features/discovery/presentation/artist_profile_screen.dart';
import '../features/discovery/presentation/discovery_screen.dart';
import '../features/discovery/presentation/import_screen.dart';
import '../features/library/presentation/artist_fusion_screen.dart';
import '../features/library/presentation/duplicate_tracks_screen.dart';
import '../features/library/presentation/library_screen.dart';
import '../features/library/presentation/orphan_cleanup_screen.dart';
import '../features/onboarding/presentation/onboarding_screen.dart';
import '../features/player/presentation/master_player_screen.dart';
import '../features/playlists/presentation/editor/playlist_editor_screen.dart';
import '../features/playlists/presentation/personal_space_screen.dart';
import '../features/playlists/presentation/vibe_customizer/vibe_customizer_screen.dart';
import '../features/settings/presentation/error_journal_screen.dart';
import '../features/settings/presentation/legal_screen.dart';
import '../features/settings/presentation/settings_screen.dart';

final GoRouter appRouter = GoRouter(
  initialLocation: '/player',
  routes: [
    GoRoute(path: '/onboarding', builder: (context, state) => const OnboardingScreen()),
    GoRoute(path: '/settings', builder: (context, state) => const SettingsScreen()),
    GoRoute(path: '/settings/legal', builder: (context, state) => const LegalScreen()),
    GoRoute(path: '/settings/journal', builder: (context, state) => const ErrorJournalScreen()),
    StatefulShellRoute(
      builder: (context, state, navigationShell) => _TabShell(navigationShell: navigationShell),
      navigatorContainerBuilder: (context, navigationShell, children) =>
          _TabStack(current: navigationShell.currentIndex, children: children),
      branches: [
        StatefulShellBranch(
          routes: [GoRoute(path: '/discovery', builder: (context, state) => const DiscoveryScreen())],
        ),
        StatefulShellBranch(
          routes: [GoRoute(path: '/player', builder: (context, state) => const MasterPlayerScreen())],
        ),
        StatefulShellBranch(
          routes: [GoRoute(path: '/space', builder: (context, state) => const PersonalSpaceScreen())],
        ),
      ],
    ),
    GoRoute(
      path: '/discovery/artist/:artistName',
      builder: (context, state) => ArtistProfileScreen(artistName: state.pathParameters['artistName']!),
    ),
    GoRoute(path: '/discovery/import', builder: (context, state) => const ImportScreen()),
    GoRoute(
      path: '/space/playlist/:playlistId/edit',
      builder: (context, state) => PlaylistEditorScreen(playlistId: state.pathParameters['playlistId']!),
    ),
    GoRoute(
      path: '/space/playlist/:playlistId/vibe',
      builder: (context, state) => VibeCustomizerScreen(playlistId: state.pathParameters['playlistId']!),
    ),
    GoRoute(path: '/space/cleanup', builder: (context, state) => const OrphanCleanupScreen()),
    GoRoute(path: '/space/library', builder: (context, state) => const LibraryScreen()),
    GoRoute(path: '/space/library/duplicates', builder: (context, state) => const DuplicateTracksScreen()),
    // Fusion d'artistes : déplacée des Réglages vers la zone d'importation
    // de la Bibliothèque (voir LibraryScreen).
    GoRoute(path: '/space/library/artist-fusion', builder: (context, state) => const ArtistFusionScreen()),
  ],
);

/// Bouton Retour Android : le chemin parcouru à l'envers, jusqu'au Lecteur, qui
/// est la racine. Passent avant ce `PopScope` : les pages ouvertes par-dessus la
/// coque (routes sœurs du Navigator racine), puis ce qu'un onglet a lui-même
/// d'ouvert (feuille, modification d'un carrousel, recherche, liste de lecture).
/// Ensuite viennent les onglets quittés depuis le Lecteur, puis le Lecteur.
/// Depuis le Lecteur : sortie du Focus, sinon sortie de l'app.
///
/// `canPop` reste TOUJOURS `false` ici, y compris à la racine de l'onglet
/// Lecteur où la sortie de l'app est censée être autorisée : `canPop: true`
/// délègue au pop par défaut de Flutter, qui — vérifié empiriquement sur
/// émulateur (Android "predictive back") — ne fait alors STRICTEMENT RIEN
/// puisqu'il n'y a plus rien à dépiler sur ce Navigator racine (l'app reste
/// bloquée au premier plan, un bouton Retour qui ne répond plus). Appeler
/// explicitement [SystemNavigator.pop] dans ce cas précis est la seule
/// façon fiable de vraiment quitter l'app.
///
/// iOS : pas de bouton Retour système ; le geste de retour (balayage depuis
/// le bord gauche) ne concerne que les pages poussées par-dessus cette coque,
/// jamais sa racine — ce `PopScope` n'y est donc jamais déclenché, et
/// [SystemNavigator.pop] y serait de toute façon ignoré (une app iOS ne se
/// ferme pas elle-même). Le mode système, lui, s'applique à l'identique :
/// `immersiveSticky` masque la barre d'état et l'indicateur d'accueil en
/// Focus, `edgeToEdge` les réaffiche.
class _TabShell extends ConsumerStatefulWidget {
  const _TabShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  ConsumerState<_TabShell> createState() => _TabShellState();
}

const int _playerTabIndex = 1;

class _TabShellState extends ConsumerState<_TabShell> {
  // Onglets quittés depuis le Lecteur, dans l'ordre : Retour les reprend.
  final List<int> _history = [];

  /// Bug critique QA ("hybrid Focus mode") : le Timer d'inactivité du Player
  /// (MasterPlayerScreen._PlayerPageState) continue de tourner même quand cet
  /// onglet n'est pas affiché — l'IndexedStack de StatefulShellRoute le garde
  /// monté. Point d'entrée UNIQUE pour (ré)appliquer le mode système, appelé
  /// EXPLICITEMENT à chaque endroit qui change soit l'onglet actif
  /// (`goBranch`, bouton Retour) soit le mode immersif lui-même — plutôt que
  /// de compter uniquement sur une reconstruction implicite de `build()`
  /// (retest QA : toujours désynchronisé sur émulateur avec cette seule
  /// approche, la cadence exacte de reconstruction de `_TabShell` au
  /// changement d'onglet dépendant de détails internes de go_router hors de
  /// notre contrôle). `build()` en garde tout de même un appel de secours
  /// (idempotent côté Android) pour couvrir tout appelant qui aurait été
  /// oublié.
  static void _syncSystemUiMode({required bool onPlayerTab, required bool isImmersive}) {
    SystemChrome.setEnabledSystemUIMode(
      onPlayerTab && isImmersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void didUpdateWidget(covariant _TabShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Arrivée sur le Lecteur, quel que soit le chemin : c'est la racine.
    if (widget.navigationShell.currentIndex == _playerTabIndex) _history.clear();
  }

  @override
  Widget build(BuildContext context) {
    final StatefulNavigationShell navigationShell = widget.navigationShell;
    final bool isImmersive = ref.watch(playerImmersiveModeProvider);
    // Maintient l'écran allumé pendant le mode Focus (hors économie
    // d'énergie) — lu ici pour que le contrôleur vive aussi longtemps que la
    // coque, voir FocusKeepScreenOnController.
    ref.watch(focusKeepScreenOnProvider);
    // Lu avant le premier changement d'onglet : désactivé, le mini-lecteur y
    // apparaîtrait sinon le temps d'une image.
    ref.watch(miniPlayerEnabledProvider);
    final bool onPlayerTab = navigationShell.currentIndex == _playerTabIndex;
    // Publie l'onglet actif (la Recherche se réinitialise à chaque changement).
    // Écriture différée : un provider ne se modifie pas pendant un build.
    final int currentTab = navigationShell.currentIndex;
    if (ref.read(activeTabIndexProvider) != currentTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(activeTabIndexProvider.notifier).set(currentTab));
    }
    // Retest QA (61b5cf1) : barre d'état masquée DANS les Paramètres. Les
    // sous-pages (/settings, fiche artiste...) sont poussées sur le Navigator
    // racine par-dessus cette coque, sans changer `currentIndex` : "onglet
    // Lecteur" ne veut donc pas dire "Lecteur affiché". `isCurrentOf` crée
    // une dépendance — cette coque est reconstruite (et le mode système
    // réappliqué, Déclencheur 2) à chaque ouverture/fermeture de sous-page.
    final bool shellIsCurrent = ModalRoute.isCurrentOf(context) ?? true;
    final bool playerDisplayed = onPlayerTab && shellIsCurrent;

    // Le lecteur a renoncé : sans message, l'appui sur Lecture semblerait ignoré.
    ref.listen<bool>(
      playerControllerProvider.select((p) => p.status == PlaybackStatus.idle && p.currentTrack != null),
      (_, unreadable) {
        if (!unreadable) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Aucun titre n\'a pu être lu : les fichiers sont introuvables ou illisibles.'),
        ));
      },
    );

    // Déclencheur 1 : le mode immersif change SANS changement d'onglet
    // (entrée automatique après inactivité pendant qu'on est déjà sur
    // Lecteur, ou sortie par tap) — réagit précisément à ce changement de
    // valeur plutôt que d'attendre la prochaine reconstruction.
    ref.listen<bool>(playerImmersiveModeProvider, (previous, next) {
      _syncSystemUiMode(
        onPlayerTab: navigationShell.currentIndex == _playerTabIndex && shellIsCurrent,
        isImmersive: next,
      );
    });

    // Déclencheur 2 (filet de sécurité) : réapplique aussi le mode courant à
    // chaque reconstruction de la coque, au cas où go_router en déclencherait
    // une sans que les déclencheurs explicites ci-dessous n'aient encore agi.
    _syncSystemUiMode(onPlayerTab: playerDisplayed, isImmersive: isImmersive);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop) return;
        if (!onPlayerTab) {
          // Jamais de retour direct en Focus (voir onDestinationSelected).
          if (ref.read(playerImmersiveModeProvider)) {
            ref.read(playerImmersiveModeProvider.notifier).set(false);
          }
          final int target = _history.isEmpty ? _playerTabIndex : _history.removeLast();
          navigationShell.goBranch(target);
          ref.read(activeTabIndexProvider.notifier).set(target);
          // Déclencheur 3 : changement d'onglet par le bouton Retour Android —
          // réapplique immédiatement plutôt que de compter sur une
          // reconstruction ultérieure de `_TabShell`.
          _syncSystemUiMode(onPlayerTab: target == _playerTabIndex, isImmersive: false);
          return;
        }
        if (isImmersive) {
          ref.read(playerImmersiveModeProvider.notifier).set(false);
          _syncSystemUiMode(onPlayerTab: true, isImmersive: false);
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        // La Vibe du Lecteur passe derrière la barre d'onglets (voir _TabStack).
        extendBody: true,
        // Clavier : la page Lecteur garde sa taille, sinon son fond animé
        // sauterait à chaque ouverture. La liste de lecture lui fait sa place.
        resizeToAvoidBottomInset: !onPlayerTab,
        // Publie `shellIsCurrent` aux onglets : le Lecteur s'en sert pour
        // annuler son Timer de Focus dès qu'une sous-page le recouvre.
        body: ShellRouteVisibility(isCurrent: shellIsCurrent, child: navigationShell),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!onPlayerTab) const MiniPlayer(safeBottom: false),
            // Seulement sur l'onglet Lecteur : le minuteur d'inactivité peut
            // activer le Focus pendant qu'un autre est au premier plan (voir
            // _syncSystemUiMode), dont la barre ne doit jamais disparaître.
            _FocusFold(
              folded: onPlayerTab && isImmersive,
              child: _TabBarColors(
                overPlayer: onPlayerTab,
                child: NavigationBar(
                  // Clavier ouvert, la marge système tombe à 0 : la barre
                  // rétrécirait et la page au-dessus grandirait d'autant.
                  maintainBottomViewPadding: true,
                  selectedIndex: navigationShell.currentIndex,
                  onDestinationSelected: (index) {
                    // Quitter l'onglet Lecteur sort toujours du Focus : le
                    // retour sur le Lecteur ne doit jamais réafficher un
                    // mode Focus resté actif en arrière-plan. Le Timer
                    // d'inactivité, lui, est annulé côté `_PlayerPageState`
                    // (écoute du routerDelegate, master_player_screen.dart).
                    if (index != _playerTabIndex && ref.read(playerImmersiveModeProvider)) {
                      ref.read(playerImmersiveModeProvider.notifier).set(false);
                    }
                    final int left = navigationShell.currentIndex;
                    if (left != _playerTabIndex && left != index) _history.add(left);
                    // Déjà sur l'onglet, liste de lecture ouverte : retour au lecteur.
                    if (left == index && index == _playerTabIndex) closeQueue(ref.read(playerPageControllerProvider));
                    navigationShell.goBranch(index);
                    // Onglet publié tout de suite (la Recherche se vide),
                    // sans attendre la reconstruction de la coque — même
                    // raison que le Déclencheur 4 ci-dessous.
                    ref.read(activeTabIndexProvider.notifier).set(index);
                    // Déclencheur 4 : bascule d'onglet via la barre de
                    // navigation — le point d'entrée le plus courant pour
                    // "revenir sur l'onglet Lecteur en mode Focus" (retest
                    // QA), réappliqué explicitement ici plutôt que supposé
                    // couvert par une reconstruction implicite de `_TabShell`.
                    _syncSystemUiMode(
                      onPlayerTab: index == _playerTabIndex,
                      isImmersive: index == _playerTabIndex && ref.read(playerImmersiveModeProvider),
                    );
                  },
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore),
                      label: 'Découverte',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.play_circle_outline),
                      selectedIcon: Icon(Icons.play_circle),
                      label: 'Lecteur',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.library_music_outlined),
                      selectedIcon: Icon(Icons.library_music),
                      label: 'Espace',
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Les trois onglets, tous gardés montés, comme le fait
/// `StatefulShellRoute.indexedStack`. Le Lecteur occupe tout l'écran, derrière la
/// barre d'onglets ; les deux autres, feuilles comprises, s'arrêtent au-dessus.
class _TabStack extends StatelessWidget {
  const _TabStack({required this.current, required this.children});

  final int current;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return IndexedStack(
      index: current,
      children: [
        for (int i = 0; i < children.length; i++)
          Offstage(
            offstage: i != current,
            child: TickerMode(
              enabled: i == current,
              child: i == _playerTabIndex ? children[i] : _AboveTabBar(visible: i == current, child: children[i]),
            ),
          ),
      ],
    );
  }
}

class _AboveTabBar extends StatefulWidget {
  const _AboveTabBar({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  State<_AboveTabBar> createState() => _AboveTabBarState();
}

class _AboveTabBarState extends State<_AboveTabBar> {
  double _bar = 0;

  @override
  Widget build(BuildContext context) {
    // Caché, l'onglet garde sa taille : la barre se replie pour le Focus du
    // Lecteur, et le redimensionner à chaque image ferait travailler pour rien.
    if (widget.visible) _bar = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: _bar),
      child: MediaQuery.removePadding(context: context, removeBottom: true, child: widget.child),
    );
  }
}

/// En Focus, la barre glisse hors de l'écran en s'effaçant, au même rythme que les
/// commandes du Lecteur.
class _FocusFold extends StatelessWidget {
  const _FocusFold({required this.folded, required this.child});

  final bool folded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: folded,
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: folded ? 0 : 1,
        duration: kImmersiveTransitionDuration,
        curve: Curves.easeInOut,
        child: AnimatedOpacity(
          opacity: folded ? 0 : 1,
          duration: kImmersiveTransitionDuration,
          curve: Curves.easeInOut,
          child: child,
        ),
      ),
    );
  }
}

/// Sur le Lecteur, la barre d'onglets laisse voir la Vibe et prend sa couleur de
/// texte. Ailleurs, celles de Material, écrites ici pour que l'un fonde dans l'autre.
class _TabBarColors extends ConsumerWidget {
  const _TabBarColors({required this.overPlayer, required this.child});

  final bool overPlayer;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final Color? onVibe =
        overPlayer ? playerColors(ref.watch(activeVibeProvider) ?? neutralVibe(scheme), scheme.surface).text : null;

    WidgetStateProperty<Color> tabs(Color selected) => WidgetStateProperty.resolveWith(
          (states) => onVibe ?? (states.contains(WidgetState.selected) ? selected : scheme.onSurfaceVariant),
        );
    final WidgetStateProperty<Color> icon = tabs(scheme.onSecondaryContainer);
    final WidgetStateProperty<Color> label = tabs(scheme.onSurface);
    return AnimatedTheme(
      duration: const Duration(milliseconds: 250),
      data: theme.copyWith(
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: onVibe == null ? scheme.surfaceContainer : scheme.surfaceContainer.withValues(alpha: 0),
          indicatorColor: onVibe?.withValues(alpha: 0.18) ?? scheme.secondaryContainer,
          iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(size: 24, color: icon.resolve(states))),
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => theme.textTheme.labelMedium?.copyWith(color: label.resolve(states)),
          ),
        ),
      ),
      child: child,
    );
  }
}
