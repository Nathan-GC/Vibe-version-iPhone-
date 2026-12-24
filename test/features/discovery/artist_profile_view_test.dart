import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/audio_engine/preview_player_controller.dart';
import 'package:playlist_app/core/shared/widgets/online_track_row.dart';
import 'package:playlist_app/core/shared/widgets/track_row.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/storage/database/database_provider.dart';
import 'package:playlist_app/features/discovery/data/artist_providers.dart';
import 'package:playlist_app/features/discovery/domain/album_group.dart';
import 'package:playlist_app/features/discovery/domain/artist_metadata.dart';
import 'package:playlist_app/features/discovery/domain/artist_sort.dart';
import 'package:playlist_app/features/discovery/presentation/album_tracks_sheet.dart';
import 'package:playlist_app/features/discovery/presentation/artist_profile_screen.dart';

import '../playlists/presentation/editor_harness.dart';
import 'data/fake_itunes.dart';

void main() {
  final EditorHarness h = EditorHarness();

  setUp(h.open);
  tearDown(h.close);

  Future<void> seed() async {
    // Ordre chronologique (celui de la playlist d'artiste) : rhapsody, pressure, innuendo.
    await h.track('pressure', 'Under Pressure', artist: 'Queen', releaseDate: '1981-10-26');
    await h.track('rhapsody', 'Bohemian Rhapsody - Remastered 2011', artist: 'Queen', releaseDate: '1975-10-31');
    await h.track('innuendo', 'Innuendo', artist: 'Queen', releaseDate: '1991-02-05');
    h.itunes.search = itunesBody([
      ('Queen', 'Under Pressure (feat. David Bowie)', '1981-10-26'),
      ('Queen', 'Radio Ga Ga', '1984-01-23'),
      ('Queen', 'Bohemian Rhapsody', '1975-10-31'),
      ('Queen', 'Radio Ga Ga', '1984-01-23'),
      ('Queen', 'Innuendo (Live)', '1992-01-01'),
      ('Queen', 'Flash', '1980-11-24'),
      ('Queen', 'Sixième titre', '1980-11-24'),
    ]);
  }

  Future<void> pumpFiche(
    WidgetTester tester, {
    Size size = const Size(412, 2400),
    double textScale = 1,
    ArtistMetadata? metadata,
    List<AlbumGroup> albums = const [],
    bool realCatalog = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    h.player = FakePlayer();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(h.db),
        playerControllerProvider.overrideWith(() => h.player),
        previewPlayerControllerProvider.overrideWithBuild((_, __) => null),
        artistMetadataApiProvider.overrideWithValue(h.itunes.api()),
        if (!realCatalog) ...[
          artistMetadataProvider.overrideWith((ref, name) async => metadata),
          artistDiscographyProvider.overrideWith((ref, name) async => albums),
        ],
      ],
      child: const MaterialApp(home: ArtistProfileScreen(artistName: 'Queen')),
    ));
    await h.settle(tester);
  }

  /// Ligne d'une section, le même titre figurant dans les deux.
  Finder known(String title) => h.row(title).first;
  Finder library(String title) => h.row(title).last;

  Future<String> artistPlaylistId(WidgetTester tester) async =>
      (await tester.runAsync(() => h.db.select(h.db.playlists).get()))!.single.id;

  testWidgets('shows the five best known titles in iTunes order, owned ones included', (tester) async {
    await tester.runAsync(seed);
    await pumpFiche(tester);

    // Possédés : reconnus malgré « feat. » et « Remastered ». Le live n'est pas le titre studio.
    final List<String> online = [
      for (final OnlineTrackRow row in tester.widgetList<OnlineTrackRow>(find.byType(OnlineTrackRow))) row.track.title,
    ];
    expect(online, ['Radio Ga Ga', 'Innuendo (Live)', 'Flash']);
    final double pressure = tester.getTopLeft(known('Under Pressure')).dy;
    final double radio = tester.getTopLeft(find.text('Radio Ga Ga')).dy;
    final double rhapsody = tester.getTopLeft(known('Bohemian Rhapsody - Remastered 2011')).dy;
    final double live = tester.getTopLeft(find.text('Innuendo (Live)')).dy;
    expect([pressure, radio, rhapsody, live], orderedEquals([pressure, radio, rhapsody, live]..sort()));
    expect(find.text('Sixième titre'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('only an owned title can be added to a playlist, and the playing one is highlighted', (tester) async {
    await tester.runAsync(seed);
    await pumpFiche(tester);
    Finder add(Finder row) => find.descendant(of: row, matching: find.byTooltip('Ajouter à une playlist'));

    expect(add(known('Under Pressure')), findsOneWidget);
    expect(add(library('Under Pressure')), findsOneWidget);
    expect(add(h.row('Radio Ga Ga')), findsNothing);

    final Track playing =
        (await tester.runAsync(() => (h.db.select(h.db.tracks)..where((t) => t.id.equals('pressure'))).getSingle()))!;
    // Autre nom : le mini-lecteur affiche aussi le titre en cours.
    h.player.show(PlayerSnapshot(status: PlaybackStatus.playing, currentTrack: playing.copyWith(title: 'En cours')));
    await h.settle(tester);
    expect(tester.widget<TrackRow>(known('Under Pressure')).isCurrent, isTrue);
    expect(tester.widget<TrackRow>(library('Under Pressure')).isCurrent, isTrue);
    expect(tester.widget<TrackRow>(library('Innuendo')).isCurrent, isFalse);
    await h.teardown(tester);
  });

  testWidgets('tapping an owned best known title plays the artist playlist from it', (tester) async {
    await tester.runAsync(seed);
    await pumpFiche(tester);

    await h.tap(tester, known('Under Pressure'));

    final String id = await artistPlaylistId(tester);
    expect(h.player.played.single.playlistId, id);
    expect(h.player.played.single.ids, ['rhapsody', 'pressure', 'innuendo']);
    expect(h.player.played.single.startIndex, 1);
    await h.teardown(tester);
  });

  testWidgets('a title hidden in the artist playlist is still played, first', (tester) async {
    await tester.runAsync(() async {
      await seed();
      await h.playlist('q', 'Queen', artistKey: 'queen');
      await h.fill('q', ['rhapsody', 'pressure', 'innuendo'], hidden: {'pressure'});
    });
    await pumpFiche(tester);

    await h.tap(tester, known('Under Pressure'));

    expect(h.player.played.single.ids, ['pressure', 'rhapsody', 'innuendo']);
    expect(h.player.played.single.startIndex, 0);
    await h.teardown(tester);
  });

  testWidgets('the library list plays in the displayed order and a long press opens the actions', (tester) async {
    await tester.runAsync(seed);
    await pumpFiche(tester);

    await h.tap(tester, find.byType(DropdownButton<ArtistSort>));
    await h.tap(tester, find.text('Alphabétique').last);
    await h.tap(tester, library('Innuendo'));

    expect(h.player.played.single.ids, ['rhapsody', 'innuendo', 'pressure']);
    expect(h.player.played.single.startIndex, 1);

    await h.longPress(tester, library('Innuendo'));
    expect(find.text('Ajouter à une playlist'), findsOneWidget);
    expect(find.text('Retirer de cette playlist'), findsNothing);
    expect(find.text('Masquer dans cette playlist'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('without connection, one message and a way to try again', (tester) async {
    await tester.runAsync(seed);
    h.itunes.failSearch = true;
    await pumpFiche(tester, realCatalog: true);

    expect(find.text('Pas de réponse du catalogue en ligne.'), findsOneWidget);
    expect(find.text('Titres les plus connus'), findsNothing);
    // Le reste de la page ne dépend pas de la connexion.
    expect(library('Innuendo'), findsOneWidget);

    h.itunes.failSearch = false;
    await h.tap(tester, find.text('Réessayer'));

    expect(find.text('Pas de réponse du catalogue en ligne.'), findsNothing);
    expect(find.text('Titres les plus connus'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('the header keeps the genre and picture, not the copyright line', (tester) async {
    h.itunes.search = jsonEncode({
      'results': [
        {
          'artistName': 'Queen',
          'primaryGenreName': 'Rock',
          'collectionName': 'A Night at the Opera',
          'collectionId': 1,
          'artworkUrl100': 'https://e/100x100bb.jpg',
          'copyright': '℗ 1975 Queen Productions',
        },
      ],
    });
    await pumpFiche(tester, realCatalog: true);

    final Finder header = find.widgetWithText(Chip, 'Rock');
    expect(header, findsOneWidget);
    // Seul l'album de la discographie nomme encore son label.
    expect(find.textContaining('Queen Productions'), findsOneWidget);
    await h.teardown(tester);
  });

  testWidgets('a picture that is not there leaves a placeholder, never an empty box', (tester) async {
    await pumpFiche(
      tester,
      metadata: const ArtistMetadata(artworkUrl: 'https://e/queen.jpg'),
      albums: const [
        AlbumGroup(album: 'Innuendo', releaseYear: 1991, tracks: [], artworkUrl: 'https://e/innuendo.jpg'),
      ],
    );
    expect(find.byIcon(Icons.music_note), findsNWidgets(2));

    await h.tap(tester, find.text('Innuendo'));
    expect(
      find.descendant(of: find.byType(AlbumTracksSheet), matching: find.byIcon(Icons.music_note)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await h.teardown(tester);
  });

  testWidgets('an album of unknown year is named without « (0) »', (tester) async {
    await tester.runAsync(() => h.track('flash', 'Flash', artist: 'Queen', album: 'Flash Gordon'));
    await pumpFiche(tester);
    await h.tap(tester, find.widgetWithText(ChoiceChip, 'Albums'));

    expect(find.text('Flash Gordon'), findsOneWidget);
    expect(find.textContaining('(0)'), findsNothing);
    await h.teardown(tester);
  });

  testWidgets('the artist page fits a 360 dp screen at 200%', (tester) async {
    await tester.runAsync(seed);
    await pumpFiche(tester, size: const Size(360, 700), textScale: 2);
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await h.settle(tester);

    expect(tester.takeException(), isNull);
    await h.teardown(tester);
  });
}
