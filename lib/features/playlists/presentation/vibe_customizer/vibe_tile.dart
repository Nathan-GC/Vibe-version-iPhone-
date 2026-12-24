import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../core/animation/tempo_sync/tempo_sync_controller.dart';
import '../../../../core/theme/vibe_engine/vibe_engine.dart';
import '../../../../core/theme/vibe_engine/vibe_readability.dart';
import '../../../../core/theme/design_system/app_spacing.dart';
import '../../../../core/theme/design_system/vibe_design_system.dart';
import '../../../player/widgets/fluid_background.dart';
import '../../../player/widgets/vibe_background_image.dart';

/// Une vibe à choisir, montrée telle qu'elle est. Immobile, sauf si [live] lui
/// est donnée : une seule tuile bouge à la fois.
class VibeTile extends StatefulWidget {
  const VibeTile({
    super.key,
    required this.label,
    required this.vibe,
    required this.selected,
    required this.live,
    required this.onTap,
  });

  final String label;
  final VibeVisual vibe;
  final bool selected;
  final TempoSyncController? live;
  final VoidCallback onTap;

  @override
  State<VibeTile> createState() => _VibeTileState();
}

class _VibeTileState extends State<VibeTile> with SingleTickerProviderStateMixin {
  // Jamais démarrée : une image au milieu du mouvement, pas la première.
  late final TempoSyncController _still = TempoSyncController(vsync: this)..elapsedSeconds = 12;

  @override
  void dispose() {
    _still.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final VibeVisual vibe = widget.vibe;
    final bool hasVideo = vibe.customBackgroundVideoPath != null;
    final (:text, :veil, listVeil: _) = playerColors(vibe, scheme.surface);
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      inMutuallyExclusiveGroup: true,
      label: widget.label,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Taille du MediaQuery inchangée : l'image de vitre est partagée
            // avec le Lecteur et décodée à la taille de l'écran.
            MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: widget.live == null),
              child: FluidBackground(
                tempoController: widget.live ?? _still,
                vibe: vibe,
                coverArtPath: null,
                child: VibeBackgroundImage(
                  backgroundImagePath: hasVideo ? null : vibe.backgroundImagePath,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
            // Voile du Lecteur ou plus fort, complet dès le haut du nom.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: const [0.35, 0.7],
                  colors: [veil.withValues(alpha: 0), veil.withValues(alpha: math.max(0.6, veil.a))],
                ),
              ),
            ),
            if (hasVideo) Center(child: Icon(Icons.videocam_outlined, color: text)),
            Positioned(
              left: AppSpacing.s + AppSpacing.xs,
              right: AppSpacing.s,
              bottom: AppSpacing.s,
              // En grande taille de texte, le nom se resserre au lieu d'être coupé.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Text(widget.label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: text)),
              ),
            ),
            if (widget.selected) ...[
              // Le liseré de la couleur de la page détache le contour de l'image.
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: scheme.primary, width: 3),
                  borderRadius: BorderRadius.circular(AppRadii.card),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: scheme.surface, width: 2),
                      borderRadius: BorderRadius.circular(AppRadii.card - 3),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: AppSpacing.s,
                right: AppSpacing.s,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    child: Icon(Icons.check, size: 16, color: scheme.onPrimary),
                  ),
                ),
              ),
            ],
            // Au-dessus de l'image, pour que l'encre se voie.
            Material(type: MaterialType.transparency, child: InkWell(onTap: widget.onTap)),
          ],
        ),
      ),
    );
  }
}
