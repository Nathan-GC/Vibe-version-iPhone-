import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../core/audio_analysis/bass_analysis.dart';
import '../../../core/audio_analysis/track_audio_analysis_provider.dart';
import '../../../core/audio_engine/player_controller.dart';
import '../../../core/audio_engine/player_immersive_mode_provider.dart';
import '../../../core/navigation/open_player.dart';
import '../../../core/navigation/shell_route_visibility.dart';
import '../../../core/shared/widgets/add_to_playlist_sheet.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/theme/global_theme/global_theme.dart';
import '../../../core/theme/global_theme/system_bars.dart';
import '../../../core/theme/vibe_engine/active_vibe_provider.dart';
import '../../../core/theme/vibe_engine/animated_vibe_theme.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../../core/theme/vibe_engine/vibe_haptic_service.dart';
import '../../../core/theme/vibe_engine/vibe_readability.dart';
import '../widgets/album_art_reactive.dart';
import '../widgets/fluid_background.dart';
import '../widgets/like_button.dart';
import '../widgets/progress_slider.dart';
import '../widgets/vibe_background_image.dart';
import '../widgets/vibe_video_background.dart';
import 'queue_screen.dart';

/// Tab 2 : swipe horizontal Page 1 (Player) / Page 2 (Queue, voir queue_screen.dart).
class MasterPlayerScreen extends ConsumerStatefulWidget {
  const MasterPlayerScreen({super.key});

  @override
  ConsumerState<MasterPlayerScreen> createState() => _MasterPlayerScreenState();
}

class _MasterPlayerScreenState extends ConsumerState<MasterPlayerScreen> with SingleTickerProviderStateMixin {
  late final TempoSyncController _tempoController = TempoSyncController(vsync: this);

  // Clé stable pour le PageView (Player + Queue) : sans elle, chaque bascule
  // du fond entre `VibeVideoBackground` et `FluidBackground` (types de widget
  // différents) fait recréer tout le sous-arbre `child`, y compris ce
  // PageView et son état de scroll interne — Flutter détruit puis reconstruit
  // au lieu de réutiliser l'élément. Avec un `GlobalKey`, l'élément est
  // déplacé (réutilisé) sous le nouveau parent plutôt que détruit. Cause
  // racine probable du crash `_dependents.isEmpty` observé en QA (Tests
  // Robustesse Système, Section 3) lors de bascules rapides d'onglets : la
  // Vibe peut encore être en transition (800ms, voir AnimatedVibeTheme)
  // pendant qu'on quitte puis revient sur l'onglet Lecteur, et la
  // destruction/reconstruction du PageView en plein vol laissait des
  // `InheritedElement` internes (Scrollable/PrimaryScrollController) avec des
  // dépendants non nettoyés.
  final GlobalKey _pageViewKey = GlobalKey();

  // Liste de lecture affichée (page 2). Notifié à part : changer de page ne
  // reconstruit pas tout l'écran.
  final ValueNotifier<bool> _onQueue = ValueNotifier<bool>(false);

  // Position réelle de la pochette pour la nébuleuse Space (voir
  // FluidBackground.coverKey).
  final GlobalKey _coverKey = GlobalKey();

  // Dernière position annoncée par le lecteur : permet de resynchroniser le
  // contrôleur de tempo quand seul l'état lecture/pause change.
  Duration _lastPosition = Duration.zero;

  // Vidéo de fond que le téléphone n'arrive pas à lire (effacée, abîmée, format
  // inconnu) : les couleurs de la Vibe la remplacent, au lieu d'un écran noir.
  String? _unreadableVideo;

  // Dernier thème de Vibe calculé, avec la base et l'accent dont il vient.
  (ThemeData, Color, ThemeData)? _vibeTheme;

  /// `ColorScheme.fromSeed` coûte cher, et cet écran se reconstruit à chaque
  /// lecture ou pause : recalculé seulement si la base ou l'accent changent.
  ThemeData _themeFor(ThemeData base, VibeVisual vibe) {
    final (ThemeData, Color, ThemeData)? cached = _vibeTheme;
    // Égalité et non identité : `Theme.of` peut rendre une nouvelle copie du même thème.
    if (cached != null && cached.$1 == base && cached.$2 == vibe.accentColor) return cached.$3;
    final ThemeData theme = applyAccent(base, vibe.accentColor);
    _vibeTheme = (base, vibe.accentColor, theme);
    return theme;
  }

  /// Le tempo ne tourne que sous un fond qui le suit : une horloge de trop fait
  /// redessiner tout l'écran à chaque image. Il reprend sans saut.
  void _runTempo(BuildContext context, VibeVisual vibe) {
    final bool followed =
        vibe.customBackgroundVideoPath == null && !isStillBackground(vibe) && !MediaQuery.disableAnimationsOf(context);
    followed ? _tempoController.start() : _tempoController.stop();
  }

  @override
  void dispose() {
    _onQueue.dispose();
    _tempoController.dispose();
    super.dispose();
  }

  void _syncTempoPosition(Duration position) {
    _lastPosition = position;
    _tempoController.syncPosition(
      position,
      playing: ref.read(playerControllerProvider).status == PlaybackStatus.playing,
    );
  }

  @override
  Widget build(BuildContext context) {
    final PlayerSnapshot player = ref.watch(playerControllerProvider);
    final PageController pages = ref.watch(playerPageControllerProvider);

    // Onglet du Lecteur affiché, sans page par-dessus.
    final bool onScreen = TickerMode.valuesOf(context).enabled;

    // Retour haptique synesthésique (Vibe Engine) sur changement de piste —
    // ici plutôt que dans PlayerController : le style dépend de la Vibe
    // active, une préoccupation d'UI, pas du moteur de lecture lui-même.
    ref.listen<PlayerSnapshot>(playerControllerProvider, (previous, next) {
      final String? previousId = previous?.currentTrack?.id;
      final String? nextId = next.currentTrack?.id;
      // Un `listen` entend aussi sous un autre onglet et écran éteint, où la
      // vibration n'aurait aucun sens.
      if (nextId != null && nextId != previousId && onScreen && _appInForeground()) {
        VibeHapticService.trigger(context, VibeInteraction.trackChange);
      }
      // Pause/reprise sans nouvel événement de position : le niveau des basses
      // doit retomber (ou repartir) tout de suite.
      if (previous?.status != next.status) _syncTempoPosition(_lastPosition);
    });

    // Position du lecteur vers le contrôleur de tempo (niveau des basses). `listen`
    // et non `watch` : la position change plusieurs fois par seconde, elle ne
    // doit jamais reconstruire l'écran.
    ref.listen<AsyncValue<Duration>>(positionStreamProvider, (previous, next) {
      final Duration? position = next.value;
      if (position != null) _syncTempoPosition(position);
    });

    final ThemeData app = Theme.of(context);
    final VibeVisual chosen = ref.watch(activeVibeProvider) ?? neutralVibe(app.colorScheme);
    final bool videoLost = _unreadableVideo != null && chosen.customBackgroundVideoPath == _unreadableVideo;
    final VibeVisual vibe = videoLost ? chosen.withoutVideo() : chosen;

    final Track? track = player.currentTrack;

    // Continuité des Vibes : sous un fond animé, le ticker tourne aussi lecture
    // en pause (voir _runTempo) — seul le BPM suit la piste.
    //
    // "Behind the window" : l'analyse hors ligne du morceau (enveloppe des basses
    // + BPM estimé) n'est observée que sous cette Vibe, pour qu'aucune autre ne
    // déclenche de calcul FFmpeg. Tant qu'elle n'est pas prête (ou en échec),
    // l'enveloppe est nulle et l'effet retombe sur la pulsation du tempo.
    final Track? neonTrack = vibe.preset == VibePreset.neon ? track : null;
    final TrackAudioAnalysis? analysis =
        neonTrack == null ? null : ref.watch(trackAudioAnalysisProvider(neonTrack.id)).value;
    _tempoController.setBassEnvelope(analysis?.envelope);
    _tempoController.updateBpm(
      neonTrack == null
          ? calmBpm(track?.bpm ?? 120)
          : effectiveBpm(neonTrack.bpm, analysis?.estimatedBpm ?? neonTrack.estimatedBpm),
    );

    final String? playlistCoverImagePath = ref.watch(playingPlaylistProvider.select((p) => p?.coverImagePath));
    // Section 3.2 : même repli pochette->playlist que MasterPlayerScreen
    // utilise déjà pour AlbumArtReactive, réutilisé ici pour l'extraction de
    // palette (FluidBackground) — un morceau sans pochette dédiée profite
    // quand même des couleurs de la playlist plutôt que du dégradé statique.
    final String? effectiveCoverArtPath = (track?.coverArtPath.isNotEmpty ?? false)
        ? track!.coverArtPath
        : ((playlistCoverImagePath?.isNotEmpty ?? false) ? playlistCoverImagePath : null);

    // Icônes du système (heure et batterie en haut, gestes en bas) : blanches sur
    // une Vibe sombre, sombres sur une Vibe claire, quel que soit le thème de l'app.
    final (text: _, veil: pageVeil, listVeil: queueVeil) = playerColors(vibe, app.scaffoldBackgroundColor);
    final Color topGround = _topGround(vibe, app.scaffoldBackgroundColor);
    SystemUiOverlayStyle bars(Color top) =>
        systemBars(context, top: top, bottom: pageVeil.withValues(alpha: 1), scrim: false);
    final Widget screen = AnnotatedRegion<SystemUiOverlayStyle>(
      value: bars(topGround),
      child: Scaffold(
        // Comme la coque : le clavier ne redimensionne pas le fond animé.
        resizeToAvoidBottomInset: false,
        // Transitions fluides de Vibe (800ms, easeInOutCubic) : tout ce qui
        // dépend de la Vibe reçoit la valeur interpolée, jamais `vibe` brute —
        // voir AnimatedVibeTheme.
        body: AnimatedVibeTheme(
          vibe: vibe,
          builder: (context, animatedVibe, child) {
            _runTempo(context, animatedVibe);
            final (:text, :veil, :listVeil) = playerColors(animatedVibe, app.scaffoldBackgroundColor);
            // Section 4.1 : le fond (FluidBackground ou vidéo) englobe désormais
            // tout le PageView (Player + Queue) plutôt que la seule page 1 — la
            // Vibe reste donc visible et animée pendant le swipe vers la Queue
            // au lieu de disparaître derrière un fond vide.
            //
            // Identité visuelle : le thème de l'app est celui des Réglages
            // (voir PlaylistApp) ; seuls le Lecteur et sa file d'attente sont
            // reteintés ici avec la Vibe définie dans l'Espace perso, pour que
            // leurs widgets Material (curseur, boutons, pistes sélectionnées...)
            // y soient assortis sans déborder sur le reste de l'app.
            final Widget pageView = Stack(
              fit: StackFit.expand,
              children: [
                _Veil(pages: pages, page: veil, list: listVeil, coverShown: animatedVibe.showCoverImage),
                Theme(
                  data: _themeFor(app, animatedVibe),
                  child: PageView(
                    key: _pageViewKey,
                    controller: pages,
                    onPageChanged: (page) => _onQueue.value = page == 1,
                    children: [
                      _PlayerPage(
                        tempoController: _tempoController,
                        vibe: animatedVibe,
                        color: text,
                        veil: veil,
                        player: player,
                        coverKey: _coverKey,
                        playlistCoverImagePath: playlistCoverImagePath,
                      ),
                      // Le voile y monte jusqu'à l'heure, qu'il peut faire changer de couleur.
                      AnnotatedRegion<SystemUiOverlayStyle>(
                        value: bars(Color.alphaBlend(queueVeil, topGround)),
                        child: QueueScreen(color: text),
                      ),
                    ],
                  ),
                ),
              ],
            );

            // Section 4.3 : une vidéo de fond personnalisée remplace
            // entièrement le shader/dégradé/effet — jamais superposée.
            final String? videoPath = animatedVibe.customBackgroundVideoPath;
            if (videoPath != null) {
              return VibeVideoBackground(
                videoPath: videoPath,
                onUnreadable: () => setState(() => _unreadableVideo = videoPath),
                // "Aucune couleur" : pas d'aplat noir sous la vidéo.
                backgroundColor: animatedVibe.hasNoBackgroundColor ? Colors.transparent : Colors.black,
                child: pageView,
              );
            }

            return FluidBackground(
              tempoController: _tempoController,
              vibe: animatedVibe,
              coverArtPath: effectiveCoverArtPath,
              coverKey: _coverKey,
              child: VibeBackgroundImage(backgroundImagePath: animatedVibe.backgroundImagePath, child: pageView),
            );
          },
        ),
      ),
    );

    // Retour depuis la liste de lecture : le lecteur, pas la sortie de l'app.
    return ValueListenableBuilder<bool>(
      valueListenable: _onQueue,
      child: screen,
      builder: (context, onQueue, child) => PopScope(
        canPop: !onQueue,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && onQueue) closeQueue(pages);
        },
        child: child!,
      ),
    );
  }
}

/// `inactive` compte comme au premier plan : l'app reste affichée (voir
/// `_PlayerPageState.didChangeAppLifecycleState`).
bool _appInForeground() {
  final AppLifecycleState? state = WidgetsBinding.instance.lifecycleState;
  return state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
}

/// Couleur derrière l'heure et la batterie. Behind the window est une nuit ; les
/// autres Vibes sont jugées sur la moyenne de leurs couleurs, posées sur [surface].
Color _topGround(VibeVisual vibe, Color surface) {
  if (vibe.preset == VibePreset.neon) return Colors.black;
  final List<Color> grounds = vibeGrounds(vibe, surface);
  double r = 0, g = 0, b = 0;
  for (final Color color in grounds) {
    r += color.r;
    g += color.g;
    b += color.b;
  }
  final int n = grounds.length;
  return Color.from(alpha: 1, red: r / n, green: g / n, blue: b / n);
}

/// Entre la Vibe et ce qui s'écrit dessus, juste de quoi le lire (voir
/// [playerColors]). Sur la page du Lecteur, le voile commence derrière la pochette et
/// est complet dès le titre, qui remonte quand elle est cachée ; sur la liste de
/// lecture, il monte avec le glissement et couvre tout. En Focus, la Vibe reste seule.
class _Veil extends ConsumerWidget {
  const _Veil({required this.pages, required this.page, required this.list, required this.coverShown});

  final PageController pages;
  final Color page;
  final Color list;
  final bool coverShown;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Celui de la liste est au moins aussi fort que l'autre.
    if (list.a == 0) return const SizedBox.shrink();
    return TweenAnimationBuilder<double>(
      tween: Tween(end: ref.watch(playerImmersiveModeProvider) ? 0 : 1),
      duration: kImmersiveTransitionDuration,
      curve: Curves.easeInOut,
      builder: (context, shown, _) => AnimatedBuilder(
        animation: pages,
        builder: (context, _) {
          final double toList = pages.hasClients ? (pages.page ?? 0).clamp(0, 1).toDouble() : 0;
          Color shade(double alpha) => list.withValues(alpha: alpha * shown);
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: coverShown ? const [0.25, 0.48] : const [0.1, 0.32],
                colors: [shade(list.a * toList), shade(page.a + (list.a - page.a) * toList)],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Côté de la pochette d'après la place laissée dans la page : grande sur un
/// grand écran sans cacher la Vibe autour, réduite pour que tout tienne sans
/// défiler sur un petit.
double playerCoverSize({required double width, required double height, required double textScale}) =>
    math.min(0.78 * width, height - 300 * textScale).clamp(160, 360).toDouble();

class _PlayerPage extends ConsumerStatefulWidget {
  const _PlayerPage(
      {required this.tempoController,
      required this.vibe,
      required this.color,
      required this.veil,
      required this.player,
      required this.coverKey,
      this.playlistCoverImagePath});

  final TempoSyncController tempoController;
  // Posée sur la pochette : FluidBackground y centre la nébuleuse Space.
  final GlobalKey coverKey;
  final VibeVisual vibe;

  /// Textes et boutons : l'accent de la Vibe, ou sa nuance lisible.
  final Color color;
  final Color veil;
  final PlayerSnapshot player;
  // Section 3.2 : pochette de repli quand le morceau en cours n'a pas de
  // pochette dédiée (`coverArtPath` vide) — celle de la playlist en cours de
  // lecture plutôt que l'icône générique d'AlbumArtReactive.
  final String? playlistCoverImagePath;

  @override
  ConsumerState<_PlayerPage> createState() => _PlayerPageState();
}

/// Mode Canvas immersif (Vibe Engine) : appui long sur la pochette, ou 15s
/// d'inactivité, masque les contrôles pour une écoute épurée façon
/// cadre/station — un tap n'importe où les ramène instantanément. L'état
/// vit dans [playerImmersiveModeProvider] (pas un simple `bool` local) pour
/// que la coque de navigation (`_TabShell`, router.dart) puisse le lire et
/// le forcer à `false` depuis le bouton Retour Android (Section 2.B).
class _PlayerPageState extends ConsumerState<_PlayerPage> with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Section 3 : 7s (au lieu des 15s précédentes) avant le passage automatique
  // en mode Canvas/Focus.
  static const Duration _inactivityDelay = Duration(seconds: 7);
  // Partagée avec `_TabShell` (repli de la barre de navigation, voir
  // router.dart et player_immersive_mode_provider.dart) pour que les deux
  // transitionnent ensemble.
  static const Duration _fadeDuration = kImmersiveTransitionDuration;

  Timer? _inactivityTimer;

  // Bug QA "retour sur le Lecteur directement en Focus" : l'IndexedStack de
  // StatefulShellRoute garde cette page montée quand on change d'onglet (ou
  // qu'une sous-page comme /settings la recouvre), donc le Timer continuait
  // de tourner hors écran et le Lecteur réapparaissait déjà en Focus.
  //
  // Retest QA (61b5cf1) : le seul chemin du `routerDelegate` ne suffisait
  // pas (Timer déclenché sous /settings, barre d'état masquée dans les
  // Paramètres). La visibilité combine désormais 4 signaux indépendants,
  // tous nécessaires — voir [_computeVisibility] :
  //  - [_tickersEnabled] : `TickerMode` de l'Overlay/IndexedStack, coupé dès
  //    qu'une route opaque recouvre le Lecteur ou que l'onglet est masqué ;
  //  - [_pageRouteCurrent] : la route de la page dans SON Navigator de
  //    branche est au sommet (feuille modale, dialogue de branche...) ;
  //  - [_shellRouteCurrent] : la coque est au sommet du Navigator RACINE
  //    (sous-pages /settings, fiche artiste, dialogues racine), publié par
  //    `_TabShell` via [ShellRouteVisibility] ;
  //  - [_routerPathIsPlayer] : chemin du `routerDelegate` == /player.
  // S'y ajoutent [_appInForeground] (arrière-plan) et [_armedByUser] :
  // l'utilisateur a touché le Lecteur depuis qu'il y est (re)venu — le
  // Focus automatique n'est jamais déclenché par la seule arrivée sur
  // l'onglet, y compris au lancement de l'app. Dès qu'un signal tombe, le
  // Timer est annulé, [_armedByUser] désarmé et le Focus quitté (la
  // NavigationBar de 80dp revient via `_TabShell`).
  bool _tickersEnabled = true;
  bool _pageRouteCurrent = true;
  bool _shellRouteCurrent = true;
  bool _routerPathIsPlayer = true;
  bool _playerVisible = true;
  bool _appInForeground = true;
  bool _armedByUser = false;
  GoRouter? _router;

  // Plus grande marge système (haut et bas) vue sur cet écran : en Focus les
  // barres se replient, et la pochette ne doit pas grandir avec la place rendue.
  double _bars = 0;
  Size? _screen;

  late final AnimationController _floatController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );
  late final Animation<double> _floatAnimation = CurvedAnimation(parent: _floatController, curve: Curves.easeInOut);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final AppLifecycleState? lifecycle = WidgetsBinding.instance.lifecycleState;
    _appInForeground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final GoRouter? router = GoRouter.maybeOf(context);
    if (!identical(router, _router)) {
      _router?.routerDelegate.removeListener(_onRouteChanged);
      _router = router;
      router?.routerDelegate.addListener(_onRouteChanged);
    }
    // Chacun de ces 3 appels crée une dépendance : didChangeDependencies est
    // rappelé dès que l'un d'eux change (route poussée/retirée au-dessus du
    // Lecteur, changement d'onglet).
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
    _pageRouteCurrent = ModalRoute.isCurrentOf(context) ?? true;
    _shellRouteCurrent = ShellRouteVisibility.isCurrentOf(context);
    _routerPathIsPlayer = _isPlayerPath();
    _computeVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` volontairement ignoré : transitoire (volet de
    // notifications, dialogue système), l'app reste affichée. Arrière-plan
    // réel = hidden/paused/detached.
    if (state == AppLifecycleState.inactive) return;
    final bool foreground = state == AppLifecycleState.resumed;
    if (foreground == _appInForeground) return;
    _appInForeground = foreground;
    if (!foreground) _leavePlayer();
  }

  /// Sans GoRouter (widget testé isolément) : considéré comme /player.
  bool _isPlayerPath() {
    final GoRouter? router = _router;
    if (router == null) return true;
    return router.routerDelegate.currentConfiguration.uri.path == '/player';
  }

  void _onRouteChanged() {
    _routerPathIsPlayer = _isPlayerPath();
    _computeVisibility();
  }

  void _computeVisibility() {
    final bool visible = _tickersEnabled && _pageRouteCurrent && _shellRouteCurrent && _routerPathIsPlayer;
    if (visible == _playerVisible) return;
    _playerVisible = visible;
    if (!visible) _leavePlayer();
  }

  /// Sortie du Lecteur (changement d'onglet, route poussée, arrière-plan) :
  /// Timer annulé, Focus quitté (NavigationBar rendue par `_TabShell`), et
  /// plus aucun passage automatique en Focus tant que l'utilisateur n'aura
  /// pas de nouveau touché le Lecteur.
  void _leavePlayer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    _armedByUser = false;
    if (!mounted || !ref.read(playerImmersiveModeProvider)) return;
    // Appelé depuis didChangeDependencies (phase de build) ou depuis le
    // `routerDelegate`, qui peut notifier pendant un build/layout : modifier
    // un provider Riverpod à ce moment-là lève une exception, d'où le report
    // à la fin de la frame dans ce cas précis.
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(playerImmersiveModeProvider.notifier).set(false);
      });
    } else {
      ref.read(playerImmersiveModeProvider.notifier).set(false);
    }
  }

  /// Le flottement ne se voit qu'en Focus : ailleurs, il ferait redessiner tout
  /// l'écran pour rien. Il part de mi-course, où la pochette est à sa place.
  void _syncFloat(bool immersive) {
    if (!immersive) {
      _floatController.stop();
    } else if (!_floatController.isAnimating) {
      _floatController.value = 0.5;
      if (!MediaQuery.disableAnimationsOf(context)) _floatController.repeat(reverse: true);
    }
  }

  bool get _canAutoFocus => _playerVisible && _appInForeground && widget.player.currentTrack != null;

  @override
  void didUpdateWidget(covariant _PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Retour d'usage (v1.0.x) : un changement de morceau ne quitte PLUS le
    // mode Focus — l'ancien `_exitImmersive()` réaffichait toute l'interface
    // (puis 6,5s d'attente) à chaque piste. En Focus, seuls Titre/Artiste se
    // mettent à jour (_ImmersiveCaption / bloc titre New OLED lisent
    // `widget.player`). Seule exception : plus aucun morceau (file terminée,
    // arrêt) — rien à afficher en Focus, retour à l'interface normale.
    if (oldWidget.player.currentTrack != null && widget.player.currentTrack == null) {
      _exitImmersive();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    _floatController.dispose();
    super.dispose();
  }

  void _scheduleInactivity() {
    _inactivityTimer?.cancel();
    _inactivityTimer = null;
    if (!_armedByUser || !_canAutoFocus) return;
    _inactivityTimer = Timer(_inactivityDelay, _enterImmersive);
  }

  void _enterImmersive() {
    if (!mounted || ref.read(playerImmersiveModeProvider) || !_canAutoFocus) {
      return;
    }
    // Ergonomie navigation Android (2.A) : masque aussi la barre système
    // (statut + navigation), pas seulement les contrôles in-app. Le
    // `SystemChrome.setEnabledSystemUIMode` correspondant n'est PAS appelé
    // ici (bug critique QA "hybrid Focus mode" corrigé) : ce Timer continue
    // de tourner même quand cet onglet n'est pas affiché (IndexedStack le
    // garde monté), donc appeler l'API système depuis ici pendant que
    // Découverte/Espace est au premier plan modifierait la barre système du
    // MAUVAIS onglet. `_TabShell` (router.dart) réapplique désormais le mode
    // système à chaque reconstruction de la coque, en fonction de l'onglet
    // réellement affiché — seul point qui sait ça de manière fiable.
    ref.read(playerImmersiveModeProvider.notifier).set(true);
  }

  void _exitImmersive() {
    _inactivityTimer?.cancel();
    if (ref.read(playerImmersiveModeProvider) && mounted) {
      ref.read(playerImmersiveModeProvider.notifier).set(false);
    }
    _scheduleInactivity();
  }

  void _onAnyInteraction() {
    _armedByUser = true;
    if (!ref.read(playerImmersiveModeProvider)) _scheduleInactivity();
  }

  @override
  Widget build(BuildContext context) {
    final bool immersive = ref.watch(playerImmersiveModeProvider);
    _syncFloat(immersive);
    // Relance le minuteur d'inactivité dès que le mode immersif se termine,
    // qu'il ait été quitté depuis l'intérieur (tap, voir _exitImmersive) ou
    // depuis l'extérieur (bouton Retour Android, voir _TabShell dans
    // router.dart). La restauration de la barre système, elle, est centralisée
    // dans `_TabShell` (voir _enterImmersive ci-dessus) plutôt que dupliquée ici.
    ref.listen<bool>(playerImmersiveModeProvider, (previous, next) {
      if (previous == true && next == false) _scheduleInactivity();
    });

    final Track? track = widget.player.currentTrack;
    final bool isPlaying = widget.player.status == PlaybackStatus.playing;
    final VibeVisual vibe = widget.vibe;
    final Color color = widget.color;
    // Le titre peut tomber sur une enseigne ou un visage, et en Focus il n'a plus de voile.
    final List<Shadow> halo =
        widget.veil.a == 0 ? const [] : [Shadow(color: widget.veil.withValues(alpha: 0.8), blurRadius: 12)];
    // Pochette masquable sur toutes les Vibes (voir VibeCustomizerScreen)
    // — quand masquée, le reste du contenu se recentre
    // naturellement dans la Column (mainAxisAlignment.center ci-dessous) sans
    // laisser d'espace vide à sa place.
    final bool showCover = vibe.showCoverImage;
    // Pochette masquée : l'appui long sur la pochette (entrée manuelle en
    // Focus) n'a plus de cible — il se reporte alors sur tout l'arrière-plan
    // du lecteur, hors zones interactives (voir `_LongPressShield` autour
    // des contrôles). Pochette visible : seul l'appui long sur la pochette
    // compte, comme avant.
    final bool backgroundLongPressFocus = !showCover && !immersive;
    // New OLED (Section 3) : seul preset dont le Focus Mode garde Titre/
    // Artiste visibles, directement sous la pochette, au lieu de la légende
    // en bas d'écran (_ImmersiveCaption) des autres Vibes.
    final bool isNewOledFocus = immersive && vibe.preset == VibePreset.newOled;
    // Section 3.2 : repli sur la pochette de la playlist en cours quand le
    // morceau n'en a pas de dédiée — les deux champs partagent la même
    // convention "vide = absente" (voir Tracks.coverArtPath, Playlists.
    // coverImagePath), jamais `null` directement en base.
    final String? albumArtPath = (track?.coverArtPath.isNotEmpty ?? false)
        ? track!.coverArtPath
        : ((widget.playlistCoverImagePath?.isNotEmpty ?? false) ? widget.playlistCoverImagePath : null);

    final Size screen = MediaQuery.sizeOf(context);
    final double bars = MediaQuery.paddingOf(context).vertical;
    if (screen != _screen) {
      _screen = screen;
      _bars = 0;
    }
    _bars = math.max(_bars, bars);
    final double textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    Widget albumArt(double size) => AnimatedBuilder(
          animation: _floatAnimation,
          builder: (context, child) {
            final double floatOffset = immersive ? (_floatAnimation.value - 0.5) * 16 : 0;
            return Transform.translate(offset: Offset(0, floatOffset), child: child);
          },
          child: AnimatedScale(
            scale: immersive ? 1.12 : 1.0,
            duration: _fadeDuration,
            curve: Curves.easeInOut,
            child: Semantics(
              onLongPressHint: 'passer en mode Focus',
              child: GestureDetector(
                onLongPress: _enterImmersive,
                child: KeyedSubtree(
                  key: widget.coverKey,
                  child: AlbumArtReactive(
                    imagePath: albumArtPath,
                    size: size,
                    isPlaying: isPlaying,
                    semanticLabel: track == null ? null : 'Pochette de ${track.title}',
                  ),
                ),
              ),
            ),
          ),
        );

    final Widget content = SafeArea(
      child: Listener(
        onPointerDown: (_) => _onAnyInteraction(),
        behavior: HitTestBehavior.translucent,
        child: Stack(
          children: [
            // Ancêtre du défilement (et non frère sous-jacent dans le
            // Stack) : le Scrollable est opaque au hit-test et masquerait un
            // détecteur placé en dessous. Ici, il reçoit l'appui long partout
            // dans la zone de contenu, marges comprises (`translucent`) ; un
            // appui long immobile gagne l'arène face au glissement vertical.
            // `onLongPress: null` quand la pochette est visible : aucun
            // recognizer n'est alors créé, comportement historique intact.
            GestureDetector(
              behavior: HitTestBehavior.translucent,
              onLongPress: backgroundLongPressFocus ? _enterImmersive : null,
              child: Padding(
                padding: const EdgeInsets.all(24),
                // `ConstrainedBox(minHeight:)` + `SingleChildScrollView` plutôt
                // qu'un simple Column centré : sur un écran bas (petit téléphone,
                // barre de progression + actions ajoutées) le contenu peut
                // dépasser la hauteur disponible — il scrolle alors au lieu de
                // déborder, tout en restant centré quand il tient dans l'écran.
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final double coverSize = playerCoverSize(
                      width: constraints.maxWidth,
                      height: constraints.maxHeight + bars - _bars,
                      textScale: textScale,
                    );
                    return SingleChildScrollView(
                      physics: immersive ? const NeverScrollableScrollPhysics() : null,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: constraints.maxHeight),
                        child: Column(
                          // QA "Polish & Final UI Fixes" (retest) : toujours
                          // `center`, même sans pochette — voir juste en dessous
                          // pourquoi `spaceEvenly` (essayé précédemment) sautait.
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (showCover) ...[
                              albumArt(coverSize),
                              const SizedBox(height: 24),
                            ],
                            // Titre/Artiste + Contrôles regroupés dans une SEULE
                            // Column enfant plutôt que 2 enfants indépendants de
                            // la Column externe : `spaceEvenly` traitait l'espace
                            // ENTRE les deux comme un intervalle supplémentaire à
                            // distribuer (en plus du SizedBox(height:16) déjà
                            // présent avant ProgressSlider), donnant une
                            // impression de contenu dispersé plutôt que centré
                            // comme un groupe cohérent. Un `Spacer`/`Expanded`
                            // classique n'est PAS utilisable ici : cette Column
                            // vit dans un `SingleChildScrollView` (hauteur non
                            // bornée, pour permettre le défilement sur petit
                            // écran) — `Spacer` y lèverait une exception de
                            // layout ("incoming height constraints are
                            // unbounded"). `MainAxisAlignment.center` sur la
                            // Column externe centre ce groupe unique
                            // mathématiquement, sans ce risque.
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Titre/Artiste : masqués comme le reste en Focus
                                // Mode standard, mais laissés visibles pour New
                                // OLED (isNewOledFocus), sous la pochette.
                                AnimatedOpacity(
                                  opacity: (immersive && !isNewOledFocus) ? 0 : 1,
                                  duration: _fadeDuration,
                                  curve: Curves.easeInOut,
                                  child: IgnorePointer(
                                    ignoring: immersive && !isNewOledFocus,
                                    child: Column(
                                      children: [
                                        Text(
                                          track?.title ?? 'Aucune lecture',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleLarge
                                              ?.copyWith(color: color, shadows: halo),
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          track?.artists.join(', ') ??
                                              'Choisis une playlist dans Découverte ou Espace.',
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(color: color, shadows: halo),
                                          textAlign: TextAlign.center,
                                          // Sans titre, la phrase passe à la ligne au lieu d'être coupée.
                                          maxLines: track == null ? null : 1,
                                          overflow: track == null ? null : TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                // Barre de progression/contrôles/actions :
                                // masqués en Focus Mode pour toutes les Vibes
                                // sans exception, y compris New OLED.
                                AnimatedOpacity(
                                  opacity: immersive ? 0 : 1,
                                  duration: _fadeDuration,
                                  curve: Curves.easeInOut,
                                  child: IgnorePointer(
                                    ignoring: immersive,
                                    child: _LongPressShield(
                                      active: backgroundLongPressFocus,
                                      child: Column(
                                        children: [
                                          const SizedBox(height: 16),
                                          ProgressSlider(
                                            fallbackDuration: track?.effectivePlaybackDuration ?? Duration.zero,
                                            color: color,
                                          ),
                                          const SizedBox(height: 8),
                                          _PlaybackControls(color: color, isPlaying: isPlaying),
                                          const SizedBox(height: 8),
                                          if (track != null) _TrackActions(trackId: track.id, color: color),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: AnimatedOpacity(
                opacity: immersive ? 0 : 1,
                duration: _fadeDuration,
                curve: Curves.easeInOut,
                child: IgnorePointer(
                  ignoring: immersive,
                  child: _OverlayIconButton(
                    icon: Icons.settings_outlined,
                    color: color,
                    disc: widget.veil,
                    tooltip: 'Paramètres',
                    // Annulation explicite AVANT la navigation, en plus de
                    // la détection de visibilité (didChangeDependencies) :
                    // aucune fenêtre où le Timer pourrait se déclencher
                    // pendant l'animation d'ouverture des Paramètres.
                    onPressed: () {
                      _leavePlayer();
                      context.push('/settings');
                    },
                  ),
                ),
              ),
            ),
            // Titre/artiste/année minimalistes du mode Canvas — seulement
            // visibles (et interactifs) en immersion. Absent en Focus Mode
            // New OLED (isNewOledFocus) : Titre/Artiste y restent affichés
            // directement sous la pochette à la place (voir plus haut).
            Positioned(
              left: 0,
              right: 0,
              bottom: 32,
              child: IgnorePointer(
                ignoring: !immersive || isNewOledFocus,
                child: AnimatedOpacity(
                  opacity: (immersive && !isNewOledFocus) ? 1 : 0,
                  duration: _fadeDuration,
                  curve: Curves.easeInOut,
                  child: _ImmersiveCaption(track: track, accentColor: color, halo: halo),
                ),
              ),
            ),
            if (immersive)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _exitImmersive,
                ),
              ),
          ],
        ),
      ),
    );

    // FluidBackground/l'image de fond personnalisée sont posés au niveau de
    // MasterPlayerScreen (Section 4.1), pas ici : cette page ne fait plus que
    // son propre contenu, affiché par-dessus le fond partagé avec la Queue.
    return content;
  }
}

/// Zone interactive (barre de progression, contrôles, actions) exclue de
/// l'appui long d'arrière-plan qui déclenche le Focus quand la pochette est
/// masquée. Un appui long sans action sur toute la zone : dans l'arène de
/// gestes, son recognizer (plus profond dans l'arbre, donc enregistré — et
/// son délai lancé — avant celui de l'arrière-plan) gagne le premier et
/// élimine celui de l'arrière-plan. Un appui long propre à un contrôle
/// (info-bulle d'un IconButton), encore plus profond, reste prioritaire.
class _LongPressShield extends StatelessWidget {
  const _LongPressShield({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: active ? () {} : null,
      child: child,
    );
  }
}

/// Titre/artiste/année en bas d'écran, seul repère laissé visible en mode
/// Canvas immersif.
class _ImmersiveCaption extends StatelessWidget {
  const _ImmersiveCaption({required this.track, required this.accentColor, required this.halo});

  final Track? track;
  final Color accentColor;
  final List<Shadow> halo;

  @override
  Widget build(BuildContext context) {
    if (track == null) return const SizedBox.shrink();

    final String subtitle = [
      track!.artists.join(', '),
      if (track!.releaseYear > 0) '${track!.releaseYear}',
    ].join(' · ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          track!.title,
          textAlign: TextAlign.center,
          style:
              Theme.of(context).textTheme.titleMedium?.copyWith(color: accentColor, letterSpacing: 0.5, shadows: halo),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style:
              Theme.of(context).textTheme.bodySmall?.copyWith(color: accentColor.withValues(alpha: 0.8), shadows: halo),
        ),
      ],
    );
  }
}

/// Bouton posé sur la Vibe, sans AppBar : un disque translucide, sombre ou clair
/// comme le voile, le garde lisible là où il n'y en a pas.
class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton(
      {required this.icon, required this.color, required this.disc, required this.tooltip, required this.onPressed});

  final IconData icon;
  final Color color;
  final Color disc;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: disc.withValues(alpha: 0.25),
      shape: const CircleBorder(),
      child: IconButton(icon: Icon(icon, color: color), tooltip: tooltip, onPressed: onPressed),
    );
  }
}

class _PlaybackControls extends ConsumerWidget {
  const _PlaybackControls({required this.color, required this.isPlaying});

  final Color color;
  final bool isPlaying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlayerController controller = ref.read(playerControllerProvider.notifier);
    final PlayerRepeatMode repeatMode = ref.watch(playerControllerProvider.select((s) => s.repeatMode));

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RepeatModeButton(mode: repeatMode, color: color, onPressed: controller.cycleRepeatMode),
        IconButton(
          iconSize: 36,
          color: color,
          icon: const Icon(Icons.skip_previous, semanticLabel: 'Titre précédent'),
          onPressed: controller.previous,
        ),
        IconButton(
          iconSize: 64,
          color: color,
          icon: Icon(
            isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
            semanticLabel: isPlaying ? 'Pause' : 'Lecture',
          ),
          onPressed: controller.togglePlayPause,
        ),
        IconButton(
          iconSize: 36,
          color: color,
          icon: const Icon(Icons.skip_next, semanticLabel: 'Titre suivant'),
          onPressed: controller.next,
        ),
        // Même taille que le bouton de mode, à l'autre bout : précédent, lecture
        // et suivant restent centrés.
        IconButton(
          iconSize: 22,
          color: color,
          icon: const Icon(Icons.queue_music),
          tooltip: 'Liste de lecture',
          onPressed: () => ref
              .read(playerPageControllerProvider)
              .animateToPage(1, duration: const Duration(milliseconds: 250), curve: Curves.easeInOut),
        ),
      ],
    );
  }
}

/// Bouton unique cyclant les 3 modes de lecture (Feuille de route pt.2) :
/// ordre de la playlist -> aléatoire -> répétition du titre.
class _RepeatModeButton extends StatelessWidget {
  const _RepeatModeButton({required this.mode, required this.color, required this.onPressed});

  final PlayerRepeatMode mode;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String tooltip) = switch (mode) {
      PlayerRepeatMode.playlistOrder => (Icons.repeat, 'Ordre de la playlist — appuyer pour activer l\'aléatoire'),
      PlayerRepeatMode.shuffle => (Icons.shuffle, 'Lecture aléatoire — appuyer pour répéter le titre'),
      PlayerRepeatMode.repeatOne => (Icons.repeat_one, 'Répétition du titre — appuyer pour revenir à l\'ordre normal'),
    };
    // Les modes actifs (aléatoire, répétition) sont en pleine couleur, avec un
    // point : la couleur ne porte pas seule l'information.
    final bool isActiveMode = mode != PlayerRepeatMode.playlistOrder;
    final Color shade = isActiveMode ? color : color.withValues(alpha: 0.7);

    return IconButton(
      iconSize: 22,
      color: shade,
      // Le point déborde sous l'icône sans la déplacer.
      icon: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Icon(icon),
          if (isActiveMode)
            Positioned(
              bottom: -6,
              child: SizedBox.square(
                key: const Key('mode-dot'),
                dimension: 4,
                child: DecoratedBox(decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              ),
            ),
        ],
      ),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }
}

/// "J'aime" + "Ajouter à une playlist" (Étape 3) — couleurs alignées sur la
/// Vibe active, comme le reste des contrôles.
class _TrackActions extends StatelessWidget {
  const _TrackActions({required this.trackId, required this.color});

  final String trackId;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        LikeButton(trackId: trackId, color: color),
        const SizedBox(width: 16),
        IconButton(
          iconSize: 28,
          icon: Icon(Icons.playlist_add, color: color),
          tooltip: 'Ajouter à une playlist',
          onPressed: () => AddToPlaylistSheet.show(context, trackId),
        ),
      ],
    );
  }
}
