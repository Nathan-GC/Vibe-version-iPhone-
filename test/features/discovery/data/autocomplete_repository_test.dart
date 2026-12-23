import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/features/discovery/data/autocomplete_repository.dart';
import 'package:playlist_app/features/discovery/data/search_repository.dart';
import 'package:playlist_app/features/discovery/domain/search_result.dart';

import 'fake_itunes.dart';

void main() {
  late AppDatabase db;
  late FakeItunes itunes;
  late AutocompleteRepository repo;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    itunes = FakeItunes();
    final MetadataApiClient client = MetadataApiClient(dio: itunes.dio);
    repo = AutocompleteRepository(SearchRepository(db, client), client);
  });

  tearDown(() => db.close());

  Future<void> add(String title, List<String> artists) async {
    await db.into(db.tracks).insert(TracksCompanion.insert(
        id: title, title: title, album: '', artists: artists, durationSeconds: 180, filePath: '/m/$title.mp3'));
    for (int i = 0; i < artists.length; i++) {
      await db
          .into(db.trackArtists)
          .insert(TrackArtistsCompanion.insert(trackId: title, artistName: artists[i], position: i));
    }
  }

  List<String> names(List<SearchResult> results) => [
        for (final SearchResult result in results)
          switch (result) {
            ArtistSearchResult(:final artistName) => '@$artistName',
            PlaylistSearchResult(:final playlist) => '[${playlist.title}]',
            TrackSearchResult(:final track) => track.title,
            OnlineTrackSearchResult(:final track) => track.title,
          },
      ];

  /// Chaque état émis : ce que la bibliothèque connaît, puis ce qui vient d'internet.
  Future<List<(List<String>, List<String>)>> suggest(String query) async => [
        await for (final Suggestions s in repo.suggest(query)) (names(s.library), names(s.online)),
      ];

  test('the library first, without waiting for the network, artists and accents included', () async {
    await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p', title: 'Rufus en boucle'));
    await add('Innerbloom', ['RÜFÜS DU SOL']);
    itunes.search = itunesBody([('Rufus Wainwright', 'Hallelujah', null)]);

    final List<(List<String>, List<String>)> states = await suggest('rufus');
    expect(states.first.$1, ['@RÜFÜS DU SOL', '[Rufus en boucle]', 'Innerbloom']);
    expect(states.first.$2, isEmpty);
    // Une ligne déjà affichée ne bouge plus.
    expect(states.last.$1, states.first.$1);
    expect(states.last.$2, ['@Rufus Wainwright', 'Hallelujah']);
  });

  test('an online artist is offered only if its name was typed, never as a credit of several names', () async {
    itunes.search = jsonEncode({
      'results': [
        for (final (int id, String artist, String title) in [
          (1, 'Daft Punk, Pharrell Williams & Nile Rodgers', 'Get Lucky'),
          (1, 'Daft Punk', 'Around the World'),
          (2, 'The Weeknd', 'I Feel It Coming (feat. Daft Punk)'),
        ])
          {'artistId': id, 'artistName': artist, 'trackName': title},
      ],
    });

    expect((await suggest('daft')).last.$2, [
      '@Daft Punk',
      'Get Lucky',
      'Around the World',
      'I Feel It Coming (feat. Daft Punk)',
    ]);
  });

  test('two artists, two playlists and three titles at most; nothing is asked online when they are full', () async {
    for (int i = 0; i < 4; i++) {
      await add('Nova $i', ['Nova Artiste $i']);
      await db.into(db.playlists).insert(PlaylistsCompanion.insert(id: 'p$i', title: 'Nova soir $i'));
    }

    final List<(List<String>, List<String>)> states = await suggest('nova');
    expect(states.single.$1,
        ['@Nova Artiste 0', '@Nova Artiste 1', '[Nova soir 0]', '[Nova soir 1]', 'Nova 0', 'Nova 1', 'Nova 2']);
    expect(itunes.requests, isEmpty);
  });

  test('a title already owned is never offered again as an online one', () async {
    await add('Under Pressure', ['Queen', 'David Bowie']);
    itunes.search = itunesBody([
      ('Queen & David Bowie', 'Under Pressure (Remastered 2011)', null),
      ('Queen', 'Under Pressure', null),
      ('Karaoke', 'Under Pressure', null),
      ('Karaoke', 'Under Pressure', null),
    ]);

    final (List<String> library, List<String> online) = (await suggest('under pressure')).last;
    expect(library, ['Under Pressure']);
    expect(online, ['Under Pressure']);
  });

  test('offline, what the library knows stays', () async {
    await add('Flash', ['Queen']);
    itunes.failSearch = true;

    final List<(List<String>, List<String>)> states = await suggest('flash');
    expect(states.single.$1, ['Flash']);
  });
}
