import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/storage/database/library_category.dart';
import 'package:playlist_app/core/storage/database/quick_rename_change.dart';
import 'package:playlist_app/core/storage/database/track_repository.dart';
import 'package:playlist_app/features/library/data/library_providers.dart';
import 'package:playlist_app/features/library/data/quick_rename_service.dart';
import 'package:playlist_app/features/library/presentation/quick_rename/quick_rename_flow.dart';

import '../../playlists/presentation/transfer_harness.dart';

final class _Picked extends PlatformFile {
  _Picked(this.file);
  final File file;

  @override
  Uri get uri => file.uri;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Service implements QuickRenameService {
  @override
  Future<QuickRenameAnalysis> analyze(String text) async => const QuickRenameSuccess(QuickRenamePlan(
        items: [
          QuickRenameItem(trackId: 't', oldTitle: 'a', oldArtist: 'b', newTitle: 'c', newArtist: 'd'),
        ],
        changes: [
          QuickRenameChange(trackId: 't', title: 'c', artists: ['d']),
        ],
        unchangedCount: 0,
      ));

  @override
  Future<int> apply(QuickRenamePlan plan) async => 1;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tracks implements TrackRepository {
  final Completer<void> gate = Completer<void>();
  List<String>? marked;

  @override
  Future<void> markForReenrichment(List<String> trackIds) async {
    marked = trackIds;
    await gate.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('the card that started the flow disappears: the re-enrichment still starts', (tester) async {
    final Directory dir = Directory.systemTemp.createTempSync('vibe_rename');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File file = File('${dir.path}/rename.json')..writeAsStringSync('{}');
    FilePickerPlatform.instance = FakeFilePicker()..next = _Picked(file);
    final _Tracks tracks = _Tracks();
    final ValueNotifier<bool> card = ValueNotifier<bool>(true);

    final GoRouter router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, __) => Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: card,
            builder: (_, visible, __) => visible
                ? Consumer(
                    builder: (context, ref, _) => TextButton(
                      onPressed: () => QuickRenameFlow.run(context, ref),
                      child: const Text('renommer'),
                    ),
                  )
                : const SizedBox(),
          ),
        ),
      ),
      GoRoute(path: '/space/library', builder: (_, __) => const Scaffold(body: Text('BIBLIOTHEQUE'))),
    ]);
    addTearDown(router.dispose);
    final ProviderContainer container = ProviderContainer(overrides: [
      quickRenameServiceProvider.overrideWithValue(_Service()),
      trackRepositoryProvider.overrideWithValue(tracks),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: MaterialApp.router(routerConfig: router)),
    );

    await tester.tap(find.text('renommer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir le fichier'));
    await tester.pumpAndSettle();
    // La lecture du fichier alterne entre horloge réelle et simulée.
    for (int i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appliquer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Réenrichir'));
    await tester.pump();
    card.value = false;
    await tester.pumpAndSettle();
    tracks.gate.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(tracks.marked, ['t']);
    expect(container.read(libraryFilterProvider).category, LibraryCategory.toEnrich);
    expect(container.read(enrichAllRequestProvider), isTrue);
    expect(find.text('BIBLIOTHEQUE'), findsOneWidget);
  });
}
