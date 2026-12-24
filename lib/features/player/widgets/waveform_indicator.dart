import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Égaliseur affiché sur le titre en cours de lecture : quatre barres qui
/// ondulent l'une après l'autre.
class WaveformIndicator extends StatefulWidget {
  const WaveformIndicator({super.key, required this.color});

  final Color color;

  @override
  State<WaveformIndicator> createState() => _WaveformIndicatorState();
}

class _WaveformIndicatorState extends State<WaveformIndicator> with SingleTickerProviderStateMixin {
  late final AnimationController _wave = AnimationController(vsync: this, duration: const Duration(seconds: 1));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Réglage « Supprimer les animations » du téléphone : barres immobiles.
    if (MediaQuery.disableAnimationsOf(context)) {
      _wave.stop();
    } else if (!_wave.isAnimating) {
      _wave.repeat();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 16,
      child: AnimatedBuilder(
        animation: _wave,
        builder: (context, _) => Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (int i = 0; i < 4; i++)
              SizedBox(
                width: 2,
                height: 10 + 6 * math.sin(2 * math.pi * (_wave.value - i / 4)),
                child: ColoredBox(color: widget.color),
              ),
          ],
        ),
      ),
    );
  }
}
