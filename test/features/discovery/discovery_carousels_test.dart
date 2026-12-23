import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/shared/widgets/playlist_card.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/carousels/data/artist_playlist_repository.dart';
import 'package:playlist_app/features/carousels/data/carousel_providers.dart';
import 'package:playlist_app/features/carousels/data/carousel_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'discovery_harness.dart';

void main() {
  final DiscoveryHarness h = DiscoveryHarness();

  setUp(() {
    // Sans enrichissement automatique, cocher un artiste ne touche pas au réseau.
    SharedPreferences.setMockInitialValues({'privacy.auto_enrich_on_import': false});
    h.open();
    h.itunes.requests.clear();
  });
  tearDown(h.close);

  Finder card(String title) => find.ancestor(of: find.text(title), matching: find.byType(PlaylistCard));
  Finder row(String name) => find.widgetWithText(CheckboxListTile, name);
  bool? checked(WidgetTester tester, String name) => tester.widget<CheckboxListTile>(row(name)).value;

  /// Plusieurs allers-retours avec la base : créer, remplir puis ranger.
  Future<void> drain(WidgetTester tester) async {
    for (int i = 0; i < 4; i++) {
      await h.settle(tester);
    }
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tapAt(const Offset(10, 10));
    await h.settle(tester);
  }

  /// Range un artiste comme le ferait la feuille.
  Future<Playlist> put(String carouselId, String artist) async {
    final Playlist playlist = await ArtistPlaylistRepository(h.db, h.itunes.api()).ensure(artist);
    await CarouselRepository(h.db).add(carouselId, playlist.id);
    return playlist;
  }

  testWidgets('empty state invites to create a carousel, with a single button and no playlist', (tester) async {
    await tester.runAsync(() async {
      await h.playlist('a', 'Alpha', tracks: 1);
      await h.artistTracks('Queen', 1);
    });
    await h.pumpDiscovery(tester);

    expect(find.text('Range tes artistes'), findsOneWidget);
    expect(find.text('Crée un carrousel par genre ou par ambiance, puis ajoutes-y tes artistes.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Créer un carrousel'), findsOneWidget);
    expect(find.text('Créer un carrousel'), findsOneWidget);
    expect(find.text('Importer des titres'), findsNothing);
    // Les playlists sont dans Mon espace, plus ici.
    expect(find.byType(PlaylistCard), findsNothing);
    expect(find.text('Alpha'), findsNothing);
    expect(find.text('Mes playlists'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('empty library: the empty state sends to the page that imports music files', (tester) async {
    await h.pumpDiscovery(tester);

    expect(find.textContaining('Importe d\'abord des titres'), findsOneWidget);
    await h.tapAndSettle(tester, find.widgetWithText(FilledButton, 'Importer des titres'));
    expect(find.text('BIBLIOTHEQUE'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('create a carousel, check two artists in the sheet, ordered by track count, uncheck one', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Alpha', 3);
      await h.artistTracks('Zulu', 4);
    });
    await h.pumpDiscovery(tester);

    await h.tapAndSettle(tester, find.text('Créer un carrousel'));
    expect(find.text('Ex. : Indie, Rock, Rap français'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Ex. : Indie, Rock, Rap français'), 'Indie');
    await tester.pump();
    await h.tapAndSettle(tester, find.text('Créer'));
    // Le carrousel s'ouvre en modification, avec son carré « + ».
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Indie'));

    await tester.tap(row('Alpha'));
    await drain(tester);
    await tester.tap(row('Zulu'));
    await drain(tester);
    expect(checked(tester, 'Alpha'), isTrue);
    expect(checked(tester, 'Zulu'), isTrue);
    await closeSheet(tester);

    expect(tester.getTopLeft(card('Zulu')).dx, lessThan(tester.getTopLeft(card('Alpha')).dx));
    expect(find.descendant(of: card('Zulu'), matching: find.text('4 titres')), findsOneWidget);
    expect(find.descendant(of: card('Alpha'), matching: find.text('3 titres')), findsOneWidget);

    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Indie'));
    await tester.tap(row('Zulu'));
    await drain(tester);
    expect(checked(tester, 'Zulu'), isFalse);
    await closeSheet(tester);
    expect(find.text('Zulu'), findsNothing);
    expect(find.text('Alpha'), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('three quick checks all succeed', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Un', 3);
      await h.artistTracks('Deux', 3);
      await h.artistTracks('Trois', 3);
      await h.artistCarousel('c', 'Rock');
    });
    await h.pumpDiscovery(tester);
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Rock'));

    await tester.tap(row('Un'));
    await tester.tap(row('Deux'));
    await tester.tap(row('Trois'));
    await drain(tester);

    expect(await h.itemsOf(tester, 'c'), hasLength(3));
    for (final String name in ['Un', 'Deux', 'Trois']) {
      expect(checked(tester, name), isTrue);
    }

    await h.teardown(tester);
  });

  testWidgets('sheet: 3 tracks and more without typing, anyone once typed, accents ignored', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Gros', 3);
      await h.artistTracks('Éloïse', 1);
      await h.artistCarousel('c', 'Rock');
    });
    await h.pumpDiscovery(tester);
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Rock'));

    expect(row('Gros'), findsOneWidget);
    expect(row('Éloïse'), findsNothing);

    await tester.enterText(find.widgetWithText(TextField, 'Rechercher un artiste'), 'eloise');
    await h.settle(tester);
    expect(row('Éloïse'), findsOneWidget);
    expect(find.descendant(of: row('Éloïse'), matching: find.text('1 titre')), findsOneWidget);
    expect(row('Gros'), findsNothing);

    await h.teardown(tester);
  });

  testWidgets('sheet: an artist of the carousel stays listed whatever its count, even once unchecked', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Éloïse', 1);
      await h.artistCarousel('c', 'Rock');
      await put('c', 'Éloïse');
    });
    await h.pumpDiscovery(tester);
    await h.tapAndSettle(tester, find.byTooltip('Modifier le carrousel Rock'));
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Rock'));
    expect(checked(tester, 'Éloïse'), isTrue);

    await tester.tap(row('Éloïse'));
    await drain(tester);
    expect(await h.itemsOf(tester, 'c'), isEmpty);
    expect(checked(tester, 'Éloïse'), isFalse);

    await h.teardown(tester);
  });

  testWidgets('a checked artist stays checked until the database shows it', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Queen', 3);
      await h.artistCarousel('c', 'Rock');
    });
    // Sur un téléphone, le flux réémet quelques images après l'écriture.
    await h.pumpDiscovery(tester, overrides: [
      carouselPlaylistsProvider.overrideWith((ref, id) => ref
          .watch(carouselRepositoryProvider)
          .watchPlaylists(id)
          .asyncMap((list) => Future.delayed(const Duration(milliseconds: 100), () => list))),
    ]);
    await h.settle(tester);
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Rock'));

    await tester.tap(row('Queen'));
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(checked(tester, 'Queen'), isTrue, reason: 'image $i');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
    }
    expect(await h.itemsOf(tester, 'c'), hasLength(1));

    await h.teardown(tester);
  });

  testWidgets('an artist whose titles are all hidden stays within reach', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Queen', 1);
      await h.artistCarousel('c', 'Rock');
      await put('c', 'Queen');
      await h.db.update(h.db.playlistTracks).write(const PlaylistTracksCompanion(hidden: Value(true)));
    });
    await h.pumpDiscovery(tester);

    expect(find.descendant(of: card('Queen'), matching: find.text('0 titre')), findsOneWidget);

    await h.teardown(tester);
  });

  testWidgets('an artist without any track only shows while editing', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Queen', 1);
      await h.artistCarousel('c', 'Rock');
      await put('c', 'Queen');
      await h.db.delete(h.db.trackArtists).go();
      await h.db.delete(h.db.tracks).go();
    });
    await h.pumpDiscovery(tester);

    expect(find.text('Queen'), findsNothing);
    await h.tapAndSettle(tester, find.byTooltip('Modifier le carrousel Rock'));
    expect(find.descendant(of: card('Queen'), matching: find.text('Aucun titre')), findsOneWidget);
    await h.tapAndSettle(tester, find.byTooltip('Retirer Queen du carrousel'));
    expect(await h.itemsOf(tester, 'c'), isEmpty);

    await h.teardown(tester);
  });

  testWidgets('one artist in two carousels, hidden tracks left out of the count', (tester) async {
    await tester.runAsync(() async {
      await h.artistTracks('Queen', 3);
      await h.artistCarousel('c', 'Rock');
      await h.artistCarousel('d', 'Route', position: 1);
      final Playlist queen = await put('c', 'Queen');
      await CarouselRepository(h.db).add('d', queen.id);
      await (h.db.update(h.db.playlistTracks)..where((t) => t.trackId.equals('Queen-0')))
          .write(const PlaylistTracksCompanion(hidden: Value(true)));
    });
    await h.pumpDiscovery(tester);

    expect(card('Queen'), findsNWidgets(2));
    expect(find.text('2 titres'), findsNWidgets(2));

    await h.teardown(tester);
  });

  testWidgets('playing an artist includes a track imported afterwards', (tester) async {
    late Playlist queen;
    await tester.runAsync(() async {
      await h.track('un', ['Queen'], releaseDate: '1975-01-01');
      await h.artistCarousel('c', 'Rock');
      queen = await put('c', 'Queen');
      await h.track('deux', ['Queen'], releaseDate: '1973-01-01');
    });
    await h.pumpDiscovery(tester);

    await tester.tap(find.text('Queen'));
    for (int i = 0; i < 10 && h.player.played.isEmpty; i++) {
      await h.settle(tester);
    }
    expect(h.player.played, [queen.id]);
    expect(h.player.queues.single.ids, ['deux', 'un']);

    await h.teardown(tester);
  });

  testWidgets('checking an artist asks for release dates in the background, a failure stays silent', (tester) async {
    SharedPreferences.setMockInitialValues({});
    h.itunes.failSearch = true;
    addTearDown(() => h.itunes.failSearch = false);
    await tester.runAsync(() async {
      await h.artistTracks('Queen', 3);
      await h.artistCarousel('c', 'Rock');
    });
    await h.pumpDiscovery(tester);
    await h.tapAndSettle(tester, find.bySemanticsLabel('Ajouter au carrousel Rock'));

    await tester.tap(row('Queen'));
    await drain(tester);

    expect(h.itunes.requests, isNotEmpty);
    expect(checked(tester, 'Queen'), isTrue);
    expect(find.byType(SnackBar), findsNothing);
    expect(tester.takeException(), isNull);

    await h.teardown(tester);
  });

  testWidgets('no overflow at 200 % on a 360 dp screen: empty state', (tester) async {
    await tester.runAsync(() => h.artistTracks('Queen', 1));
    await h.pumpDiscovery(tester, size: const Size(360, 780), textScale: 2);
    expect(tester.takeException(), isNull);

    await h.teardown(tester);
  });

  testWidgets('no overflow at 200 % on a 360 dp screen: carousel, editing, sheet', (tester) async {
    const String name = 'Un artiste au nom vraiment très très long';
    await tester.runAsync(() async {
      await h.artistTracks(name, 3);
      await h.artistCarousel('c', 'Rap français des années quatre-vingt-dix');
      await put('c', name);
    });
    await h.pumpDiscovery(tester, size: const Size(360, 780), textScale: 2);
    expect(tester.takeException(), isNull);

    await h.tapAndSettle(tester, find.byTooltip('Modifier le carrousel Rap français des années quatre-vingt-dix'));
    await h.tapAndSettle(tester, find.bySemanticsLabel(RegExp('^Ajouter au carrousel')));
    expect(find.byType(CheckboxListTile), findsOneWidget);
    expect(tester.takeException(), isNull);

    await h.teardown(tester);
  });
}
