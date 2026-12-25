import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/choice_segments.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';

import '../../../support/app_fonts.dart';

/// Les choix à segments de l'app, tels qu'ils s'affichent sur un petit téléphone.
const Map<String, List<ButtonSegment<int>>> _choices = {
  'page Vibe': [
    ButtonSegment(value: 0, label: Text('Fluide')),
    ButtonSegment(value: 1, label: Text('Dégradé animé')),
    ButtonSegment(value: 2, label: Text('Radiation')),
  ],
  'titres importés': [
    ButtonSegment(value: 0, label: Text('Tous')),
    ButtonSegment(value: 1, label: Text('Nouveaux')),
    ButtonSegment(value: 2, label: Text('Liste noire (12)')),
  ],
  'fusion': [
    ButtonSegment(value: 0, icon: Icon(Icons.auto_fix_high_outlined), label: Text('Fusion automatique')),
    ButtonSegment(value: 1, icon: Icon(Icons.checklist_outlined), label: Text('Fusion manuelle')),
  ],
  'fiche du titre': [
    ButtonSegment(value: 0, icon: Icon(Icons.apple, size: 16), label: Text('iTunes')),
    ButtonSegment(value: 1, icon: Icon(Icons.library_music_outlined, size: 16), label: Text('MusicBrainz')),
  ],
};

void main() {
  setUpAll(loadAppFonts);

  for (final double textScale in const [1, 1.3, 1.5, 2]) {
    testWidgets('no word is cut in two on a 360 dp screen, text x$textScale', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final MapEntry(key: screen, value: segments) in _choices.entries) {
        await tester.pumpWidget(MaterialApp(
          theme: buildLightTheme(seedColor: const Color(0xFF1DB954)),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ChoiceSegments<int>(segments: segments, selected: 0, onChanged: (_) {}),
            ),
          ),
        ));
        expect(tester.takeException(), isNull, reason: screen);
        for (final ButtonSegment<int> segment in segments) {
          final String label = (segment.label! as Text).data!;
          final RenderParagraph text = tester.renderObject(find.text(label));
          for (final Match word in RegExp(r'\S+').allMatches(label)) {
            final Set<double> lines = {
              for (final TextBox box
                  in text.getBoxesForSelection(TextSelection(baseOffset: word.start, extentOffset: word.end)))
                box.top.roundToDouble(),
            };
            expect(lines, hasLength(1), reason: '$screen : « ${word.group(0)} »');
          }
        }
      }
    });
  }
}
