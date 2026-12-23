import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/animation/tempo_sync/tempo_sync_controller.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/features/player/widgets/fluid_background.dart';

void main() {
  testWidgets('the fluid turbulence shader asset is bundled and loads', (tester) async {
    final ui.FragmentProgram? program =
        await tester.runAsync(() => ui.FragmentProgram.fromAsset('assets/shaders/fluid_turbulence.frag'));
    expect(program, isNotNull);
    expect(program!.fragmentShader(), isNotNull);
  });

  testWidgets('custom+fluid then plain preset backgrounds build and paint without error', (tester) async {
    final TempoSyncController tempo = TempoSyncController(vsync: const TestVSync());
    addTearDown(tempo.dispose);

    Widget background(VibeVisual vibe) => MaterialApp(
          home: FluidBackground(
            tempoController: tempo,
            vibe: vibe,
            coverArtPath: null,
            child: const SizedBox.expand(),
          ),
        );

    await tester.pumpWidget(background(const VibeVisual(
      gradientColors: [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF1E88E5)],
      accentColor: Colors.white,
      preset: VibePreset.custom,
    )));
    // Laisse le chargement réel du shader aboutir, pour peindre la turbulence
    // et pas seulement le repli halos.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(background(VibeVisual(
      gradientColors: VibePreset.newOled.gradientColors,
      accentColor: VibePreset.newOled.accentColor,
      preset: VibePreset.newOled,
    )));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);

    // Démonte FluidBackground (et son AnimationController en boucle) : aucun
    // Ticker ne doit rester actif en fin de test.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the particles shader asset is bundled and loads', (tester) async {
    final ui.FragmentProgram? program =
        await tester.runAsync(() => ui.FragmentProgram.fromAsset('assets/shaders/vibe_particles.frag'));
    expect(program, isNotNull);
    expect(program!.fragmentShader(), isNotNull);
  });

  testWidgets('changing vibe keeps the state of the content above the background', (tester) async {
    final TempoSyncController tempo = TempoSyncController(vsync: const TestVSync());
    addTearDown(tempo.dispose);
    Widget background(VibePreset preset) => MaterialApp(
          home: FluidBackground(
            tempoController: tempo,
            vibe: VibeVisual(gradientColors: preset.gradientColors, accentColor: preset.accentColor, preset: preset),
            coverArtPath: null,
            child: PageView(children: const [Text('lecteur'), Text('liste')]),
          ),
        );

    await tester.pumpWidget(background(VibePreset.newOled));
    await tester.drag(find.byType(PageView), const Offset(-600, 0));
    // Le fond s'anime sans fin : pumpAndSettle n'aboutirait jamais.
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('liste'), findsOneWidget);

    for (final VibePreset preset in [VibePreset.neon, VibePreset.oled, VibePreset.retro]) {
      await tester.pumpWidget(background(preset));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('liste'), findsOneWidget, reason: preset.name);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
