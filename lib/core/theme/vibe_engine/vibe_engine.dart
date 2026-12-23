import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Layer B : presets visuels appliqués par playlist, indépendants du thème global.
/// Les noms correspondent exactement aux valeurs stockées en base (`playlists.vibe_style`).
/// `custom` délègue son rendu aux champs `bgColors` / `customBackgroundImagePath`
/// de la playlist plutôt qu'à une palette fixe — voir [PlaylistVibeResolver].
/// `oled` reste ce nom en base pour ne rien casser des playlists existantes
/// (voir [VibePresetStyle.label]) malgré son renommage utilisateur en "Space"
/// (Section 3) ; `newOled` est un preset distinct ajouté par cette même
/// section, volontairement séparé plutôt que de réutiliser `oled` : les deux
/// ont désormais des rendus différents (nébuleuse animée vs noir pur figé).
/// De même `neon` reste ce nom en base malgré son libellé "Behind the window" :
/// un manifeste exporté doit rester lisible par une version plus ancienne de l'app.
enum VibePreset { neon, retro, organic, oled, custom, newOled }

/// Preset d'un nom lu en base ou dans un manifeste. Les Vibes retirées
/// (Minimal, Glassmorphism) vivent encore dans d'anciennes bases, d'anciens
/// JSON et d'anciens instantanés : comme un nom inconnu ou absent, elles
/// donnent OLED, la Vibe de toute nouvelle playlist.
VibePreset vibePresetFromName(String? name) => VibePreset.values.asNameMap()[name] ?? VibePreset.newOled;

/// Animation de "Behind the window", choisie par playlist
/// (`playlists.window_animation`) — les noms sont les valeurs stockées en base.
enum WindowAnimation {
  discret('Discret'),
  neon('Néon'),
  intense('Intense'),
  nightCity('Night City');

  const WindowAnimation(this.label);

  final String label;
}

class VibeTheme extends ThemeExtension<VibeTheme> {
  const VibeTheme({required this.preset, required this.gradientColors, required this.accentColor});

  final VibePreset preset;
  final List<Color> gradientColors;
  final Color accentColor;

  @override
  VibeTheme copyWith({VibePreset? preset, List<Color>? gradientColors, Color? accentColor}) {
    return VibeTheme(
      preset: preset ?? this.preset,
      gradientColors: gradientColors ?? this.gradientColors,
      accentColor: accentColor ?? this.accentColor,
    );
  }

  @override
  VibeTheme lerp(ThemeExtension<VibeTheme>? other, double t) {
    if (other is! VibeTheme) return this;
    return t < 0.5 ? this : other;
  }
}

/// Palette de chaque Vibe : dégradé de fond (Tab 2 pulsé au BPM) et couleur
/// d'accent des contrôles de lecture (Étape 5).
extension VibePresetStyle on VibePreset {
  List<Color> get gradientColors => switch (this) {
        // "Behind the window" : le fond est peint par BehindWindowBackground
        // (image de l'utilisateur) ; ces couleurs ne servent qu'aux aperçus et
        // au thème des contrôles.
        VibePreset.neon => const [Color(0xFF050D1A), Color(0xFFFF007F), Color(0xFF00F3FF)],
        // Synthwave 80s (Feuille de route Vibe v2) : violet nuit profond en
        // haut vers magenta intense — le shader (styleIndex 1) peint
        // lui-même un dégradé vertical marqué + soleil strié + grille par-
        // dessus, ces deux couleurs ne servent donc plus qu'aux halos du
        // fond général (FluidBackground) hors zone du shader.
        VibePreset.retro => const [Color(0xFF12002B), Color(0xFFFF007F)],
        // Nature (Feuille de route Vibe v2) : vert forêt quasi noir plutôt
        // que le vert menthe clair précédent — les lianes/lucioles du shader
        // (styleIndex 2) doivent se détacher d'un fond sombre et mystérieux,
        // pas rivaliser avec lui.
        VibePreset.organic => const [Color(0xFF040B06), Color(0xFF15311F)],
        // Space (ex-OLED, Section 3) : base toujours noire — la nébuleuse
        // animée autour de la pochette (voir FluidBackground._paintNebula)
        // vient se superposer par-dessus, jamais remplacer ce noir de base.
        VibePreset.oled => const [Colors.black, Colors.black],
        // Repli tant que la playlist n'a pas encore de couleurs personnalisées
        // enregistrées (juste après le passage sur "Personnalisé").
        VibePreset.custom => const [Color(0xFF3A3A3A), Color(0xFF1A1A1A)],
        // New OLED (Section 3) : noir pur figé, sans nébuleuse ni palette de
        // pochette (voir VibeCoverPaletteUsage.ignoresCoverPalette) —
        // contrairement à Space, qui lui reflète la pochette en cours.
        VibePreset.newOled => const [Colors.black, Colors.black],
      };

  Color get accentColor => switch (this) {
        VibePreset.neon => const Color(0xFF00F3FF),
        // Doré/orangé issu du soleil couchant plutôt que le magenta de la
        // grille : les boutons/contrôles de lecture en magenta sur fond nuit
        // violette étaient illisibles (contraste insuffisant) — bug réel
        // signalé après avoir testé le preset sur le lecteur.
        VibePreset.retro => const Color(0xFFFFD700),
        VibePreset.organic => const Color(0xFF5CDB7A),
        VibePreset.oled => Colors.white,
        VibePreset.custom => Colors.white,
        VibePreset.newOled => Colors.white,
      };

  // "Space" (Section 3) : renommage utilisateur de l'ancien "OLED" — le nom
  // Dart/la valeur stockée en base restent `oled` (voir doc de [VibePreset]).
  String get label => switch (this) {
        VibePreset.neon => 'Behind the window',
        VibePreset.retro => 'Retro',
        VibePreset.organic => 'Organic',
        VibePreset.oled => 'Space',
        VibePreset.custom => 'Personnalisé',
        VibePreset.newOled => 'OLED',
      };
}

/// Section 3 : ces presets ont une identité de couleur figée (palette du
/// preset) ou choisie explicitement par l'utilisateur (Custom) — la pochette
/// en cours de lecture ne doit plus jamais la reteindre (bug remonté : un
/// Custom savamment choisi se faisait recouvrir par la pochette dès qu'elle
/// avait une couleur dominante). `oled` (Space) est l'exception volontaire :
/// sa nébuleuse EST construite à partir de la pochette (voir
/// FluidBackground._maybeExtractPalette/._paintNebula). `newOled` suit les
/// presets figés : son identité noir pur ne dépend jamais non plus de la
/// pochette.
extension VibeCoverPaletteUsage on VibePreset {
  bool get ignoresCoverPalette => switch (this) {
        VibePreset.neon || VibePreset.retro || VibePreset.organic || VibePreset.custom || VibePreset.newOled => true,
        VibePreset.oled => false,
      };
}

/// Style de particules du shader GLSL audio-réactif (Vibe Engine — voir
/// assets/shaders/vibe_particles.frag) : 1 = grille de perspective + soleil
/// strié synthwave (`retro`), 2 = lianes et lucioles (`organic`), 3 = champ
/// d'étoiles (`oled`, INCHANGÉ).
extension VibeParticleStyle on VibePreset {
  int? get particleStyleIndex => switch (this) {
        VibePreset.retro => 1,
        VibePreset.organic => 2,
        VibePreset.oled => 3,
        // Pas d'effet dédié : le dégradé de FluidBackground suffit, inutile
        // de payer le coût GPU du shader pour ces presets. `newOled` reste
        // volontairement dans ce groupe : son identité "noir pur" (Section 3)
        // n'a besoin ni de particules ni de nébuleuse, contrairement à `oled`
        // (Space), qui en garde une. `neon` a son propre fond, voir
        // BehindWindowBackground.
        VibePreset.neon || VibePreset.custom || VibePreset.newOled => null,
      };
}

/// Effet visuel du fond animé pour `VibePreset.custom` (Vibe Creator, Section
/// 4.2) — voir `FluidBackground`/`_FluidPainter` pour le rendu de chacun :
///  - [fluid] : pour `custom`, turbulence de fluide bicolore texturée
///    (shader assets/shaders/fluid_turbulence.frag, halos en repli). Valeur
///    aussi portée par tous les presets figés (`neon`, `retro`, ...) qui
///    n'exposent pas ce choix : eux gardent le rendu historique (halos flous
///    qui dérivent).
///  - [animatedGradient] : dégradé plein écran dont l'angle tourne en continu,
///    sans les halos flous du mode Fluide.
///  - [radiation] : rayons pulsés depuis le centre au rythme du BPM.
enum VibeCustomEffect { fluid, animatedGradient, radiation }

/// Rendu effectif d'une Vibe : pour les presets fixes, dérivé de [VibePresetStyle] ;
/// pour `VibePreset.custom`, dérivé des champs propres à la playlist
/// (`bgColors`, `customBackgroundImagePath`, `customEffect`) plutôt que d'une
/// palette statique.
class VibeVisual {
  const VibeVisual({
    required this.gradientColors,
    required this.accentColor,
    this.backgroundImagePath,
    this.preset,
    this.effect = VibeCustomEffect.fluid,
    this.customBackgroundVideoPath,
    this.showCoverImage = true,
    this.windowImagePath,
    this.windowAnimation = WindowAnimation.neon,
    this.windowRain = true,
  });

  final List<Color> gradientColors;
  final Color accentColor;
  final String? backgroundImagePath;
  // Pochette masquable sur toutes les Vibes (UI dans VibeCustomizerScreen)
  // — quand `false`, MasterPlayerScreen omet l'image et
  // recentre le reste du contenu (titre/artiste/contrôles) à sa place plutôt
  // que de laisser un espace vide.
  final bool showCoverImage;
  // Preset d'origine — `null` pour le repli neutre (aucune playlist active).
  // Alimente le choix du style de particules (shader) et du profil haptique
  // (VibeHapticService), qui ont besoin du preset discret, pas seulement des
  // couleurs dérivées.
  final VibePreset? preset;
  // Choix propre à `VibePreset.custom` (Section 4.2) — [VibeCustomEffect.fluid]
  // pour tous les autres presets, qui n'exposent pas ce réglage.
  final VibeCustomEffect effect;
  // Vidéo de fond personnalisée (Section 4.3, `VibePreset.custom` uniquement)
  // — quand non nulle, remplace entièrement le rendu shader/dégradé/[effect]
  // du Master Player (voir MasterPlayerScreen), jamais superposée à celui-ci.
  final String? customBackgroundVideoPath;
  // Image importée pour la Vibe "Behind the window" (`VibePreset.neon`
  // uniquement) — null si aucune. Volontairement PAS dans [backgroundImagePath] :
  // la couche plein écran du Master Player afficherait l'image par-dessus la
  // vitre ; c'est BehindWindowBackground qui la peint derrière la pluie.
  final String? windowImagePath;
  // Réglages de "Behind the window" propres à la playlist, sans effet sur les
  // autres Vibes.
  final WindowAnimation windowAnimation;
  final bool windowRain;

  // "Aucune couleur" (Vibe Creator) : dégradé entièrement transparent — le
  // rendu ne doit alors peindre aucun aplat opaque, pour laisser voir la
  // vidéo/l'image de fond, ou le fond par défaut de l'app (Scaffold).
  bool get hasNoBackgroundColor => gradientColors.isNotEmpty && gradientColors.every((color) => color.a == 0);

  // Égalité par valeur (bug QA "pochette qui clignote") : `resolvedVibe`
  // construit une nouvelle instance à chaque appel, donc sans `==`
  // `AnimatedVibeTheme` (ImplicitlyAnimatedWidget) voyait une "nouvelle"
  // Vibe à CHAQUE rebuild du Master Player (play/pause, position...) et
  // relançait sa transition de 800ms — reconstruisant tout le PageView à
  // chaque frame pour rien, pochette comprise.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VibeVisual &&
          listEquals(other.gradientColors, gradientColors) &&
          other.accentColor == accentColor &&
          other.backgroundImagePath == backgroundImagePath &&
          other.showCoverImage == showCoverImage &&
          other.preset == preset &&
          other.effect == effect &&
          other.customBackgroundVideoPath == customBackgroundVideoPath &&
          other.windowImagePath == windowImagePath &&
          other.windowAnimation == windowAnimation &&
          other.windowRain == windowRain;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(gradientColors),
        accentColor,
        backgroundImagePath,
        showCoverImage,
        preset,
        effect,
        customBackgroundVideoPath,
        windowImagePath,
        windowAnimation,
        windowRain,
      );
}
