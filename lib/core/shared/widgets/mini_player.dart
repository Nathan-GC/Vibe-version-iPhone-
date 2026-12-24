import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/playlists/data/playlist_providers.dart';
import '../../audio_engine/player_controller.dart';
import '../../navigation/open_player.dart';
import '../../theme/vibe_engine/playlist_vibe_resolver.dart';
import '../../theme/vibe_engine/vibe_engine.dart';
import '../stored_setting.dart';
import 'track_row.dart';

final miniPlayerEnabledProvider =
    NotifierProvider<StoredSetting<bool>, bool>(() => StoredSetting('player.mini_player', true));

/// Titre en cours sous les pages où l'on cherche de la musique, aux couleurs de
/// la Vibe de sa playlist. À poser en `bottomNavigationBar` : il occupe la zone
/// système même absent, car `Scaffold` retire la marge basse du corps dès qu'une
/// barre existe.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key, this.safeBottom = true, this.onOpen});

  /// Faux au-dessus de la barre d'onglets, qui gère déjà la zone système.
  final bool safeBottom;

  /// Remplace [openPlayer] pour une page qui doit d'abord poser une question.
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Rien d'autre : le lecteur change souvent d'état.
    final (:track, :playing, :playlistId) = ref.watch(playerControllerProvider.select((s) => (
          track: s.currentTrack,
          playing: s.status == PlaybackStatus.playing,
          playlistId: s.currentPlaylistId,
        )));
    if (track == null || !ref.watch(miniPlayerEnabledProvider)) {
      return SafeArea(top: false, bottom: safeBottom, child: const SizedBox(width: double.infinity));
    }

    // Toutes les playlists, déjà chargées : celle du titre suivant ne laisse pas
    // passer une image aux couleurs du thème.
    final VibeVisual? vibe = playlistId == null
        ? null
        : ref.watch(allPlaylistsProvider
            .select((all) => all.value?.where((p) => p.id == playlistId).firstOrNull?.resolvedVibe));
    final Color surface = Theme.of(context).colorScheme.surfaceContainerHigh;
    final ({List<Color> background, Color? foreground}) colors =
        vibe == null ? (background: [surface, surface], foreground: null) : miniPlayerColors(vibe, surface);

    final VoidCallback open = onOpen ?? () => openPlayer(context, ref);
    final String name = [track.title, track.artists.join(', ')].where((part) => part.isNotEmpty).join(', ');
    return Material(
      type: MaterialType.transparency,
      // La zone système garde la couleur de la page : ses boutons sont ceux du thème.
      child: SafeArea(
        top: false,
        bottom: safeBottom,
        child: Ink(
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors.background)),
          child: Row(
            children: [
              Expanded(
                // La ligne seule ne dirait pas qu'elle ouvre le lecteur.
                child: Semantics(
                  container: true,
                  button: true,
                  excludeSemantics: true,
                  label: 'Titre en cours : $name. Ouvrir le lecteur',
                  onTap: open,
                  child: TrackRow.track(track, onTap: open, color: colors.foreground),
                ),
              ),
              IconButton(
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                color: colors.foreground,
                tooltip: playing ? 'Pause' : 'Lecture',
                onPressed: () => ref.read(playerControllerProvider.notifier).togglePlayPause(),
              ),
              IconButton(
                icon: const Icon(Icons.skip_next),
                color: colors.foreground,
                tooltip: 'Titre suivant',
                onPressed: () => ref.read(playerControllerProvider.notifier).next(),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// Le dégradé de [vibe] en fond, son accent pour le texte et les boutons, comme
/// dans le Lecteur. Mais le texte est petit, et l'utilisateur choisit ses
/// couleurs : celles du fond, puis au besoin l'accent, sont assombries ou
/// éclaircies juste assez pour qu'il se lise.
@visibleForTesting
({List<Color> background, Color foreground}) miniPlayerColors(VibeVisual vibe, Color surface) {
  final Color accent = vibe.accentColor.withValues(alpha: 1);
  // Une couleur transparente laisse voir la page, comme dans le Lecteur.
  final List<Color> gradient = [for (final Color color in vibe.gradientColors) Color.alphaBlend(color, surface)];
  // 0,18 : la luminance aussi lisible sur du noir que sur du blanc.
  bool isLight(Color color) => color.computeLuminance() > 0.18;
  final bool lightText = isLight(accent) || !gradient.any(isLight);
  final Color behind = lightText ? Colors.black : Colors.white;

  // Part de noir ou de blanc à ajouter à [color] pour que [text] s'y lise.
  double shift(Color color, Color text) {
    for (int i = 0; i < 20; i++) {
      if (_readable(text, Color.lerp(color, behind, i / 20)!)) return i / 20;
    }
    return 1;
  }

  late Color text;
  late List<double> shifts;
  for (int i = 0; i <= 10; i++) {
    text = Color.lerp(accent, lightText ? Colors.white : Colors.black, i / 10)!;
    shifts = [for (final Color color in gradient) shift(color, text)];
    // Au-delà, le fond n'aurait plus sa teinte (elle part plus vite en
    // éclaircissant) : c'est à l'accent de bouger.
    if (shifts.reduce(math.max) <= (lightText ? 0.75 : 0.3)) break;
  }
  return (
    background: [for (int i = 0; i < gradient.length; i++) Color.lerp(gradient[i], behind, shifts[i])!],
    foreground: text,
  );
}

/// Contraste d'au moins 4,5:1 (WCAG AA) pour le sous-titre, à 75 % d'opacité.
bool _readable(Color text, Color background) {
  final double a = Color.alphaBlend(text.withValues(alpha: 0.75), background).computeLuminance();
  final double b = background.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05) >= 4.5;
}
