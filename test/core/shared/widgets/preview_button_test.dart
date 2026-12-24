import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/shared/widgets/preview_button.dart';
import 'package:playlist_app/core/shared/widgets/track_actions_sheet.dart';

import 'track_fixture.dart';

/// Lecteur d'extraits sans moteur audio.
class _Previews extends PreviewPlayerController {
  _Previews({required this.readable});

  final bool readable;
  final List<(String, Duration)> asked = [];

  @override
  String? build() => null;

  @override
  Future<bool> togglePreview(String urlOrPath, {Duration startAt = Duration.zero}) async {
    asked.add((urlOrPath, startAt));
    if (readable) state = urlOrPath;
    return readable;
  }
}

void main() {
  const String url = 'https://example.com/x.m4a';

  Future<_Previews> pump(WidgetTester tester, {required bool readable}) async {
    final _Previews previews = _Previews(readable: readable);
    await tester.pumpWidget(ProviderScope(
      overrides: [previewPlayerControllerProvider.overrideWith(() => previews)],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const PreviewButton(url: url),
                TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => TrackActionsSheet(track: fakeTrack().copyWith(trimStartMs: 700)),
                  ),
                  child: const Text('Feuille'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    return previews;
  }

  testWidgets('an extract that plays turns the button into a stop, without a message', (tester) async {
    await pump(tester, readable: true);
    await tester.tap(find.byType(PreviewButton));
    await tester.pump();

    expect(find.byTooltip('Arrêter l\'extrait'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('an extract that cannot be read says so', (tester) async {
    await pump(tester, readable: false);
    await tester.tap(find.byType(PreviewButton));
    await tester.pump();

    expect(find.text('Extrait indisponible.'), findsOneWidget);
  });

  testWidgets('from the sheet of a title, the message is not hidden under the sheet', (tester) async {
    final _Previews previews = await pump(tester, readable: false);
    await tester.tap(find.text('Feuille'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Écouter un extrait'));
    await tester.pumpAndSettle();

    expect(previews.asked.single, ('/music/t1.mp3', const Duration(milliseconds: 700)));
    expect(find.byType(TrackActionsSheet), findsNothing);
    expect(find.text('Ce fichier est introuvable ou illisible.'), findsOneWidget);
  });
}
