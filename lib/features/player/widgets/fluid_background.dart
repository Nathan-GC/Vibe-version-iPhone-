import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../core/diagnostics/error_journal.dart';
import '../../../core/shared/widgets/local_cover_image.dart';
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import 'behind_window_background.dart';

/// Rien ne bouge sous ces Vibes (OLED, « Aucune couleur ») : le fond est peint
/// une fois, sans horloge. Une seule qui tourne ferait redessiner tout l'écran
/// à chaque image.
bool isStillBackground(VibeVisual vibe) => vibe.hasNoBackgroundColor || vibe.preset == VibePreset.newOled;

/// Space (et le repli sans playlist) se colorent d'après la pochette, voir
/// [VibeCoverPaletteUsage].
bool _usesCoverPalette(VibeVisual vibe) => !(vibe.preset?.ignoresCoverPalette ?? false);

/// Fond animé du Player (Étape 3) : sous Space, la palette dominante de la
/// pochette en cours (`palette_generator`) remplace les couleurs de la Vibe dès
/// qu'elle est disponible — repli sur `vibe.gradientColors` sans pochette ou
/// si l'extraction échoue (réseau HS, image illisible...). Les halos dérivent
/// en continu et pulsent au rythme du BPM (TempoSyncController, déjà utilisé
/// par l'ancien fond pulsé), sauf fond immobile (voir [isStillBackground]).
///
/// Superpose en plus, quand le preset de la Vibe a un style dédié (voir
/// `VibeParticleStyle`), une couche de particules audio-réactives rendue via
/// un shader GLSL (Vibe Engine — particules). Le chargement du shader est
/// asynchrone et peut échouer (device/plateforme sans support) : dans ce cas
/// le dégradé/halos existants restent affichés seuls, sans erreur visible.
///
/// Cas particulier `VibePreset.neon` ("Behind the window") : aucun dégradé ni
/// halo, tout le fond est peint par [BehindWindowBackground].
///
/// Effet "Fluide" du Vibe Creator (`VibePreset.custom` +
/// `VibeCustomEffect.fluid`) : turbulence bicolore plein écran rendue par
/// assets/shaders/fluid_turbulence.frag (voir [fluidTurbulenceColors]). Les
/// presets figés gardent les halos historiques (`_paintFluidBlobs`), qui
/// servent aussi de repli tant que ce shader n'est pas prêt ou s'il échoue.
class FluidBackground extends StatefulWidget {
  const FluidBackground({
    super.key,
    required this.tempoController,
    required this.vibe,
    required this.coverArtPath,
    required this.child,
    this.coverKey,
  });

  final TempoSyncController tempoController;
  final VibeVisual vibe;
  final String? coverArtPath;
  final Widget child;
  // Clé posée sur la pochette affichée par le Player (MasterPlayerScreen) :
  // la nébuleuse Space se centre sur SA position réelle à l'écran (suit le
  // swipe vers la Queue, le flottement du mode Focus...), pas sur le centre
  // du canvas. Absente ou pochette masquée : repli sur une position fixe.
  final GlobalKey? coverKey;

  @override
  State<FluidBackground> createState() => _FluidBackgroundState();
}

class _FluidBackgroundState extends State<FluidBackground> with SingleTickerProviderStateMixin {
  // Partagés par toutes les instances : les shaders ne dépendent pas d'un état
  // propre à une playlist, inutile de les recompiler à chaque ouverture du Player.
  static Future<ui.FragmentProgram>? _shaderProgramFuture;
  static Future<ui.FragmentProgram>? _nebulaProgramFuture;
  static Future<ui.FragmentProgram>? _turbulenceProgramFuture;

  late final AnimationController _driftController = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 18),
  );

  List<Color>? _paletteColors;
  String? _paletteSourcePath;
  ui.FragmentShader? _shader;
  // Nébuleuse FBM du preset Space (assets/shaders/space_nebula.frag) —
  // chargée uniquement quand Space est affiché au moins une fois ; tant
  // qu'elle n'est pas prête (ou si elle échoue), `_paintNebula` retombe sur
  // un halo radial dessiné au Canvas, centré au même endroit.
  ui.FragmentShader? _nebulaShader;
  // Turbulence de custom + fluid (assets/shaders/fluid_turbulence.frag) —
  // même schéma que la nébuleuse : chargée seulement si cette Vibe est
  // affichée, halos historiques en attendant ou en cas d'échec.
  ui.FragmentShader? _turbulenceShader;
  // Clé du CustomPaint lui-même : référence de coordonnées pour convertir la
  // position de la pochette (voir _coverCenterInCanvas).
  final GlobalKey _paintKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (_usesCoverPalette(widget.vibe)) _maybeExtractPalette();
    if (_hasParticles) _loadShader();
    if (widget.vibe.preset == VibePreset.oled) _loadNebulaShader();
    if (_isCustomFluid) _loadTurbulenceShader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Premier affichage, puis réglage « Supprimer les animations » du téléphone.
    _syncDrift();
  }

  @override
  void didUpdateWidget(covariant FluidBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDrift();
    final bool used = _usesCoverPalette(widget.vibe);
    final bool coverChanged = oldWidget.coverArtPath != widget.coverArtPath;
    if (used && (coverChanged || !_usesCoverPalette(oldWidget.vibe))) {
      _maybeExtractPalette();
    } else if (coverChanged) {
      // Celle de l'ancienne pochette ne doit pas resurgir en revenant sur Space.
      _paletteColors = null;
      _paletteSourcePath = null;
    }
    if (_hasParticles && _shader == null) _loadShader();
    if (widget.vibe.preset == VibePreset.oled && _nebulaShader == null) _loadNebulaShader();
    if (_isCustomFluid && _turbulenceShader == null) _loadTurbulenceShader();
  }

  // La dérive ne sert qu'aux fonds peints ici et qui bougent. `repeat` reprend
  // là où `stop` s'est arrêtée : pas de saut.
  void _syncDrift() {
    if (widget.vibe.preset == VibePreset.neon ||
        isStillBackground(widget.vibe) ||
        MediaQuery.disableAnimationsOf(context)) {
      _driftController.stop();
    } else if (!_driftController.isAnimating) {
      _driftController.repeat();
    }
  }

  bool get _hasParticles => widget.vibe.preset?.particleStyleIndex != null;

  bool get _isCustomFluid => widget.vibe.preset == VibePreset.custom && widget.vibe.effect == VibeCustomEffect.fluid;

  Future<void> _loadTurbulenceShader() async {
    try {
      _turbulenceProgramFuture ??= ui.FragmentProgram.fromAsset('assets/shaders/fluid_turbulence.frag');
      final ui.FragmentProgram program = await _turbulenceProgramFuture!;
      if (!mounted || _turbulenceShader != null) return;
      setState(() => _turbulenceShader = program.fragmentShader());
    } catch (error, stack) {
      // Dégradation silencieuse : halos historiques (voir _paintFluidBlobs).
      recordError('Vibe', error, stack);
    }
  }

  Future<void> _loadNebulaShader() async {
    try {
      _nebulaProgramFuture ??= ui.FragmentProgram.fromAsset('assets/shaders/space_nebula.frag');
      final ui.FragmentProgram program = await _nebulaProgramFuture!;
      if (!mounted || _nebulaShader != null) return;
      setState(() => _nebulaShader = program.fragmentShader());
    } catch (error, stack) {
      // Dégradation silencieuse : halo radial Canvas (voir _paintNebula).
      recordError('Vibe', error, stack);
    }
  }

  /// Centre de la pochette dans le repère du CustomPaint, lu au moment du
  /// paint (layout déjà terminé pour la frame) : `null` si la pochette n'est
  /// pas affichée (masquée, page Queue hors écran...) — `_paintNebula`
  /// retombe alors sur une position fixe.
  Offset? _coverCenterInCanvas() {
    final RenderObject? cover = widget.coverKey?.currentContext?.findRenderObject();
    final RenderObject? canvasBox = _paintKey.currentContext?.findRenderObject();
    if (cover is! RenderBox || canvasBox is! RenderBox) return null;
    if (!cover.attached || !canvasBox.attached || !cover.hasSize || !canvasBox.hasSize) return null;
    final Offset global = cover.localToGlobal(cover.size.center(Offset.zero));
    return canvasBox.globalToLocal(global);
  }

  Future<void> _loadShader() async {
    try {
      _shaderProgramFuture ??= ui.FragmentProgram.fromAsset('assets/shaders/vibe_particles.frag');
      final ui.FragmentProgram program = await _shaderProgramFuture!;
      if (!mounted || _shader != null) return;
      setState(() => _shader = program.fragmentShader());
    } catch (error, stack) {
      // Dégradation silencieuse — voir doc de classe.
      recordError('Vibe', error, stack);
    }
  }

  Future<void> _maybeExtractPalette() async {
    final String? path = widget.coverArtPath;
    if (path == null || path.isEmpty) {
      setState(() {
        _paletteColors = null;
        _paletteSourcePath = null;
      });
      return;
    }
    if (path == _paletteSourcePath) return;

    List<Color>? colors;
    // URL http non rapatriée : pas de réseau, donc pas de palette (repli).
    final ImageProvider? image = localCoverImage(path);
    if (image != null) {
      try {
        // Décodée en 112x112 (Lot 1.1, même taille que l'API Palette
        // d'Android) : en pleine résolution, chaque changement de piste
        // décodait la pochette (1000 à 3000 px, 4 à 36 Mo) puis analysait
        // chaque pixel sur le thread UI — mémoire et saccades qui
        // s'accumulaient au fil des playlists. Les proportions de couleurs,
        // seules utiles ici, sont identiques.
        final PaletteGenerator palette = await PaletteGenerator.fromImageProvider(
          ResizeImage(image, width: 112, height: 112),
          maximumColorCount: 12,
        );
        final List<Color> extracted = [
          if (palette.dominantColor != null) palette.dominantColor!.color,
          if (palette.vibrantColor != null) palette.vibrantColor!.color,
          if (palette.mutedColor != null) palette.mutedColor!.color,
        ];
        colors = extracted.length >= 2 ? extracted : null;
      } catch (error, stack) {
        recordError('Vibe', error, stack);
        colors = null;
      }
    }

    // Zap rapide : une extraction plus lente partie avant ne doit pas écraser
    // la palette de la pochette désormais affichée.
    if (!mounted || widget.coverArtPath != path) return;
    setState(() {
      _paletteColors = colors;
      _paletteSourcePath = path;
    });
  }

  @override
  void dispose() {
    _driftController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VibeVisual vibe = widget.vibe;
    // Le fond et le contenu sont deux couches : le fond change à chaque image,
    // le contenu n'est pas redessiné avec lui. Même structure pour toutes les
    // Vibes, pour qu'en changer ne recrée pas le Lecteur.
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: vibe.preset == VibePreset.neon
              ? BehindWindowBackground(
                  tempo: widget.tempoController,
                  imagePath: vibe.windowImagePath,
                  animation: vibe.windowAnimation,
                  rain: vibe.windowRain,
                )
              : AnimatedBuilder(
                  animation: isStillBackground(vibe)
                      ? const AlwaysStoppedAnimation<double>(0)
                      : Listenable.merge([widget.tempoController, _driftController]),
                  builder: _buildPaint,
                ),
        ),
        widget.child,
      ],
    );
  }

  Widget _buildPaint(BuildContext context, Widget? _) {
    final VibeVisual vibe = widget.vibe;
    final TempoSyncController tempo = widget.tempoController;
    final int? particleStyle = vibe.preset?.particleStyleIndex;
    final bool isSpaceNebula = vibe.preset == VibePreset.oled;
    // Section 3 : la pochette en cours ne doit plus teinter le fond de la
    // plupart des presets (voir VibeCoverPaletteUsage.ignoresCoverPalette) —
    // Space (`oled`) reste la seule exception, sa nébuleuse étant justement
    // construite à partir de cette palette (voir _paintNebula ci-dessous).
    final bool ignoresCoverPalette = vibe.preset?.ignoresCoverPalette ?? false;

    return CustomPaint(
      key: _paintKey,
      size: Size.infinite,
      painter: _FluidPainter(
        nebulaShader: isSpaceNebula ? _nebulaShader : null,
        turbulenceShader: _isCustomFluid ? _turbulenceShader : null,
        coverCenterResolver: _coverCenterInCanvas,
        colors: ignoresCoverPalette ? vibe.gradientColors : (_paletteColors ?? vibe.gradientColors),
        drift: _driftController.value,
        // Pic d'intensité à mi-battement, retombe aux bords — même logique
        // que l'ancien fond pulsé, réutilisée ici pour la taille des halos.
        beatPhase: 1 - (tempo.pulse - 0.5).abs() * 2,
        shader: particleStyle == null ? null : _shader,
        shaderTime: tempo.elapsedSeconds,
        shaderTempo: tempo.bpm,
        shaderAccentColor: vibe.accentColor,
        shaderStyle: particleStyle ?? 0,
        // Effet propre à VibePreset.custom (Section 4.2) — VibeCustomEffect.fluid
        // (comportement historique) pour tous les autres presets.
        effect: vibe.effect,
        isSpaceNebula: isSpaceNebula,
        hasCoverPalette: _paletteColors != null,
        coverHidden: !vibe.showCoverImage,
      ),
    );
  }
}

/// Palette de repli de la nébuleuse Space sans pochette (charte : indigo
/// `#2B0054` -> violet `#1A0033`, vers le noir).
const List<Color> _kNebulaFallbackColors = [Color(0xFF2B0054), Color(0xFF1A0033)];

/// Gain de luminosité appliqué à cette palette de repli (retour QA v1.0.0) :
/// telle quelle, elle restait trop discrète sur OLED. Les teintes de la charte
/// sont conservées, seule leur intensité monte. Aucun effet sur le noir pur
/// des bords : le shader force `#000000` au-delà de l'ellipse quelle que soit
/// la couleur (voir space_nebula.frag).
const double _kNebulaFallbackGain = 1.4;

Color _brighten(Color color, double gain) => Color.from(
      alpha: color.a,
      red: (color.r * gain).clamp(0.0, 1.0),
      green: (color.g * gain).clamp(0.0, 1.0),
      blue: (color.b * gain).clamp(0.0, 1.0),
    );

/// Les 2 extrêmes de la turbulence custom + fluid : les deux premières
/// couleurs de la Vibe. Une seule couleur, ou deux identiques (cas usuel :
/// `normalizeVibeColors` duplique la dernière couleur pour l'interpolation),
/// donnerait un aplat uni — la seconde devient alors une teinte nettement
/// plus sombre de la première, pour que la turbulence reste lisible.
@visibleForTesting
(Color, Color) fluidTurbulenceColors(List<Color> colors) {
  final Color first = colors.isEmpty ? Colors.black : colors.first;
  if (colors.length >= 2 && colors[1] != first) return (first, colors[1]);
  final HSLColor hsl = HSLColor.fromColor(first);
  return (first, hsl.withLightness(hsl.lightness * 0.35).toColor());
}

class _FluidPainter extends CustomPainter {
  _FluidPainter({
    required this.nebulaShader,
    required this.turbulenceShader,
    required this.coverCenterResolver,
    required this.colors,
    required this.drift,
    required this.beatPhase,
    required this.shader,
    required this.shaderTime,
    required this.shaderTempo,
    required this.shaderAccentColor,
    required this.shaderStyle,
    required this.effect,
    required this.isSpaceNebula,
    required this.hasCoverPalette,
    required this.coverHidden,
  });

  final List<Color> colors;
  final double drift;
  final double beatPhase;
  final ui.FragmentShader? shader;
  final double shaderTime;
  final double shaderTempo;
  final Color shaderAccentColor;
  final int shaderStyle;
  // Choix de rendu du fond — voir [VibeCustomEffect].
  final VibeCustomEffect effect;
  // Space (`VibePreset.oled`, Section 3) : remplace le rendu habituel de
  // [effect] par [_paintNebula] — la nébuleuse EST le fond de ce preset,
  // jamais superposée à un [_paintFluidBlobs] par ailleurs invisible (noir
  // sur noir).
  final bool isSpaceNebula;
  // Space uniquement — `true` quand `colors` vient réellement de la palette
  // extraite de la pochette (voir FluidBackground._paletteColors), plutôt
  // que du repli `vibe.gradientColors` (noir uni, aucune pochette). Permet à
  // [_paintNebula] de distinguer "vraie palette de pochette" de "rien à
  // afficher" pour appliquer son propre repli indigo/violet dans ce dernier
  // cas plutôt qu'un noir plat sans lueur.
  final bool hasCoverPalette;
  // Retro (styleIndex 1) uniquement — voir uCoverHidden dans
  // vibe_particles.frag : pochette masquée (Section 3) = soleil repoussé
  // plus haut/réduit pour ne jamais chevaucher le bloc Titre/Artiste
  // remonté dans la Column du Player (retest QA, "Polish & Final UI Fixes").
  final bool coverHidden;
  // Space uniquement — voir [_paintNebula].
  final ui.FragmentShader? nebulaShader;
  // Non nul uniquement pour custom + fluid une fois le shader prêt — voir
  // [_paintTurbulence] ; sinon (presets figés, chargement en cours ou
  // échoué) [VibeCustomEffect.fluid] reste rendu par [_paintFluidBlobs].
  final ui.FragmentShader? turbulenceShader;
  // Appelé pendant paint() (layout de la frame terminé) : centre réel de la
  // pochette dans ce canvas, ou `null` si elle n'est pas affichée.
  final Offset? Function() coverCenterResolver;

  @override
  void paint(Canvas canvas, Size size) {
    // "Aucune couleur" (Vibe Creator) : rien à peindre, le fond par défaut de
    // l'app (Scaffold) ou l'image de fond personnalisée doit rester visible.
    final bool noColor = colors.isNotEmpty && colors.every((color) => color.a == 0);
    // Rétro : son shader est opaque sur tout l'écran, rien dessous ne se voit.
    final bool covered = shader != null && shaderStyle == VibePreset.retro.particleStyleIndex;
    if (!noColor && !covered) {
      if (isSpaceNebula) {
        _paintNebula(canvas, size);
      } else {
        switch (effect) {
          case VibeCustomEffect.fluid:
            final ui.FragmentShader? turbulence = turbulenceShader;
            if (turbulence != null) {
              _paintTurbulence(canvas, size, turbulence);
            } else {
              _paintFluidBlobs(canvas, size);
            }
          case VibeCustomEffect.animatedGradient:
            _paintAnimatedGradient(canvas, size);
          case VibeCustomEffect.radiation:
            _paintRadiation(canvas, size);
        }
      }
    }

    final ui.FragmentShader? activeShader = shader;
    if (activeShader != null && !size.isEmpty) {
      activeShader
        ..setFloat(0, shaderTime)
        ..setFloat(1, size.width)
        ..setFloat(2, size.height)
        ..setFloat(3, shaderTempo)
        ..setFloat(4, shaderAccentColor.r)
        ..setFloat(5, shaderAccentColor.g)
        ..setFloat(6, shaderAccentColor.b)
        ..setFloat(7, shaderStyle.toDouble())
        ..setFloat(8, coverHidden ? 1.0 : 0.0);
      canvas.drawRect(Offset.zero & size, Paint()..shader = activeShader);
    }
  }

  // Custom + fluid : turbulence bicolore opaque plein écran, à la place des
  // halos. Temps monotone (`shaderTime`) et non `drift`, qui reboucle à 1
  // toutes les 18 s et ferait sauter l'écoulement.
  void _paintTurbulence(Canvas canvas, Size size, ui.FragmentShader shader) {
    if (size.isEmpty) return;
    final (Color a, Color b) = fluidTurbulenceColors(colors);
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, shaderTime)
      ..setFloat(3, a.r)
      ..setFloat(4, a.g)
      ..setFloat(5, a.b)
      ..setFloat(6, b.r)
      ..setFloat(7, b.g)
      ..setFloat(8, b.b);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  // Rendu historique (Vibe Engine v2+, inchangé) des presets figés, et repli
  // de custom + fluid sans shader : aplat de la première couleur puis halos
  // flous qui dérivent en orbite, pulsant au beat.
  void _paintFluidBlobs(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.first);

    for (int i = 0; i < colors.length; i++) {
      final double angle = drift * 2 * math.pi + i * (2 * math.pi / colors.length);
      final double radiusScale = 0.5 + beatPhase * 0.15 + (i.isEven ? 0.05 : -0.05);
      final Offset center = Offset(
        size.width * (0.5 + 0.35 * math.cos(angle)),
        size.height * (0.4 + 0.3 * math.sin(angle * 1.3)),
      );

      canvas.drawCircle(
        center,
        size.longestSide * radiusScale,
        Paint()
          ..color = colors[i].withValues(alpha: 0.55)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 80),
      );
    }
  }

  // Section 4.2 "Dégradé animé" : dégradé linéaire plein écran dont l'angle
  // tourne en continu (pas de halos flous, contrairement à [_paintFluidBlobs]).
  void _paintAnimatedGradient(Canvas canvas, Size size) {
    final List<Color> gradientColors = colors.length >= 2 ? colors : [...colors, ...colors];
    final double angle = drift * 2 * math.pi;
    final Offset center = size.center(Offset.zero);
    final double radius = size.longestSide * 0.75;
    final Offset from = center + Offset(math.cos(angle), math.sin(angle)) * radius;
    final Offset to = center - Offset(math.cos(angle), math.sin(angle)) * radius;

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(from, to, gradientColors)
        // Légère respiration d'opacité au beat plutôt qu'un dégradé figé.
        ..color = Colors.white.withValues(alpha: (0.85 + beatPhase * 0.15).clamp(0.0, 1.0)),
    );
  }

  // Space (Section 3) : nébuleuse sur fond TOUJOURS noir pur — seule la
  // lueur porte la couleur (palette de la pochette, ou repli indigo/violet
  // #2B0054/#1A0033 sans pochette).
  //
  // Retest QA (61b5cf1) :
  //  1. Centrage sur la POCHETTE réelle ([coverCenterResolver]), plus sur
  //     `size.center` — la pochette est plus haute que le centre du canvas.
  //  2. Forme/mouvement : bruit fractal FBM à domaine déformé (filaments
  //     nuageux) en rotation très lente (0.03 rad/s), rendu par
  //     assets/shaders/space_nebula.frag ; halo radial Canvas en repli.
  //  3. Luminescence : respiration sinusoïdale lente (une par mesure de 4
  //     temps) de ±8% max — remplace l'ancien `beatPhase` en dents de scie
  //     (±15% du rayon, remis à zéro à chaque battement = scintillement).
  //  4. OLED strict : ellipse dont chaque demi-axe est borné à 85% de la
  //     distance pochette -> bord sur son axe ; noir pur garanti au-delà (et
  //     l'estompe est déjà < 8% à 90% de l'ellipse).
  void _paintNebula(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    if (size.isEmpty) return;

    // Repli (pochette masquée ou hors écran) : là où la pochette se trouve
    // habituellement, dans le tiers haut-central du Player.
    final Offset center = coverCenterResolver() ?? Offset(size.width / 2, size.height * 0.42);
    // Ellipse : chaque demi-axe borné à 85% de la distance au bord le plus
    // proche SUR SON AXE. Un rayon circulaire unique (borné par la seule
    // largeur, la plus contraignante) dépassait à peine la demi-largeur de
    // la pochette (140dp) : la nébuleuse restait cachée derrière elle.
    final double radiusX = math.min(center.dx, size.width - center.dx) * 0.85;
    final double radiusY = math.min(center.dy, size.height - center.dy) * 0.85;
    if (radiusX <= 1 || radiusY <= 1) return;

    final double barsPerSecond = math.max(shaderTempo, 1) / 60 / 4;
    final double breath = 1 + 0.08 * math.sin(2 * math.pi * shaderTime * barsPerSecond);

    final List<Color> glowColors = (hasCoverPalette && colors.length >= 2)
        ? colors
        : [for (final Color color in _kNebulaFallbackColors) _brighten(color, _kNebulaFallbackGain)];

    final ui.FragmentShader? shader = nebulaShader;
    if (shader != null) {
      shader
        ..setFloat(0, size.width)
        ..setFloat(1, size.height)
        ..setFloat(2, center.dx)
        ..setFloat(3, center.dy)
        ..setFloat(4, shaderTime)
        ..setFloat(5, radiusX)
        ..setFloat(6, radiusY)
        ..setFloat(7, breath)
        ..setFloat(8, glowColors[0].r)
        ..setFloat(9, glowColors[0].g)
        ..setFloat(10, glowColors[0].b)
        ..setFloat(11, glowColors[1].r)
        ..setFloat(12, glowColors[1].g)
        ..setFloat(13, glowColors[1].b);
      canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
      return;
    }

    // Repli sans shader : halo radial au même centre, même respiration,
    // fondu jusqu'à transparence (donc noir) avant le plus petit demi-axe.
    final double radius = math.min(radiusX, radiusY);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            glowColors.first.withValues(alpha: (0.5 * breath).clamp(0.0, 1.0)),
            glowColors[1].withValues(alpha: (0.22 * breath).clamp(0.0, 1.0)),
            Colors.transparent,
            Colors.transparent,
          ],
          const [0.0, 0.45, 0.85, 1.0],
        ),
    );
  }

  // Section 4.2 "Radiation" : rayons flous qui partent du centre vers les
  // bords, tournant lentement et s'allongeant/rétrécissant au rythme du beat.
  void _paintRadiation(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    canvas.drawRect(Offset.zero & size, Paint()..color = colors.last);

    const int rayCount = 12;
    final double maxRadius = size.longestSide * 0.9;
    final double pulseRadius = maxRadius * (0.55 + beatPhase * 0.45);
    const double rayHalfWidth = math.pi / rayCount * 0.5;

    for (int i = 0; i < rayCount; i++) {
      final double baseAngle = (i / rayCount) * 2 * math.pi + drift * 2 * math.pi;
      final Color rayColor = colors[i % colors.length];
      final Path ray = Path()
        ..moveTo(center.dx, center.dy)
        ..lineTo(
          center.dx + pulseRadius * math.cos(baseAngle - rayHalfWidth),
          center.dy + pulseRadius * math.sin(baseAngle - rayHalfWidth),
        )
        ..lineTo(
          center.dx + pulseRadius * math.cos(baseAngle + rayHalfWidth),
          center.dy + pulseRadius * math.sin(baseAngle + rayHalfWidth),
        )
        ..close();

      canvas.drawPath(
        ray,
        Paint()
          ..color = rayColor.withValues(alpha: 0.5)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FluidPainter oldDelegate) {
    // Space : la pochette peut bouger (swipe, flottement Focus) sans que rien
    // d'autre ne change — toujours repeindre la nébuleuse.
    if (isSpaceNebula) return true;
    return oldDelegate.drift != drift ||
        oldDelegate.beatPhase != beatPhase ||
        oldDelegate.colors != colors ||
        oldDelegate.shader != shader ||
        oldDelegate.turbulenceShader != turbulenceShader ||
        oldDelegate.shaderTime != shaderTime ||
        oldDelegate.shaderStyle != shaderStyle ||
        oldDelegate.shaderAccentColor != shaderAccentColor ||
        oldDelegate.effect != effect ||
        oldDelegate.isSpaceNebula != isSpaceNebula ||
        oldDelegate.hasCoverPalette != hasCoverPalette ||
        oldDelegate.coverHidden != coverHidden;
  }
}
