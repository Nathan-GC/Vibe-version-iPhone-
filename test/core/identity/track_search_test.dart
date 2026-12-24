import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/identity/track_search.dart';

void main() {
  bool matches(String query, {String title = 'Crazy in Love', List<String> artists = const ['Beyoncé', 'JAY-Z']}) =>
      trackMatchesSearch(title: title, artists: artists, query: query);

  test('matches on the title, ignoring case', () {
    expect(matches('crazy'), isTrue);
    expect(matches('IN LOVE'), isTrue);
  });

  test('matches on any credited artist, featurings included', () {
    expect(matches('jay-z'), isTrue);
    expect(matches('Beyoncé'), isTrue);
  });

  test('ignores accents in both directions', () {
    expect(matches('beyonce'), isTrue);
    expect(matches('Crâzy'), isTrue);
    expect(matches('ete', title: 'Été indien', artists: const ['Joe Dassin']), isTrue);
  });

  test('finds a track tagged in decomposed Unicode (NFD, e.g. macOS file names)', () {
    // "Céline Dion" écrit "e" + accent aigu combinant (U+0301).
    expect(matches('celine', title: 'Pour que tu m\'aimes encore', artists: const ['Céline Dion']), isTrue);
    expect(matches('Céline', title: 'Pour que tu m\'aimes encore', artists: const ['Céline Dion']), isTrue);
  });

  test('every word must match, in any order, across title and artists', () {
    expect(matches('love beyonce'), isTrue);
    expect(matches('love adele'), isFalse);
  });

  test('ignores punctuation, except when there is nothing else', () {
    expect(matches('acdc', title: 'Thunderstruck', artists: const ['AC/DC']), isTrue);
    expect(matches('ac/dc', title: 'Thunderstruck', artists: const ['ACDC']), isTrue);
    expect(matches('dont stop', title: 'Don\'t Stop Me Now'), isTrue);
    expect(matches('don’t', title: 'Don\'t Stop Me Now'), isTrue);
    expect(matches('!!!', artists: const ['!!!']), isTrue);
    expect(matches('!!!'), isFalse);
  });

  test('an empty or blank query matches everything', () {
    expect(matches(''), isTrue);
    expect(matches('   '), isTrue);
  });

  test('does not match on unrelated text', () {
    expect(matches('daft punk'), isFalse);
  });

  test('a prepared query answers like the one-shot function, for every track', () {
    const List<(String, List<String>, String)> tracks = [
      ('Halo', ['Beyoncé'], 'Été à Paris'),
      ('Don\'t Stop Me Now', ['Queen'], ''),
      ('Thunderstruck', ['AC/DC'], 'The Razors Edge'),
      ('!!!', ['!!!'], ''),
      ('Crazy in Love', ['Beyoncé', 'JAY-Z'], 'Dangerously in Love'),
    ];
    for (final String query in ['', '  ', 'beyonce', 'ete paris', 'acdc', 'dont stop', '!!!', 'love jay', 'zzz']) {
      final matches = trackSearchMatcher(query);
      for (final (String title, List<String> artists, String album) in tracks) {
        expect(
          matches(title, artists, album),
          trackMatchesSearch(title: title, artists: artists, album: album, query: query),
          reason: '$query / $title',
        );
      }
    }
    expect(trackSearchMatcher('halo')('Halo', const []), isTrue);
  });

  test('sorts ignoring case and accents', () {
    expect(
      sortedFolded(['Zaz', 'émilie', 'Elvis', 'daft punk', 'Daft Punk', 'Œil', 'Oasis'], (name) => name)
          .map((name) => name.toLowerCase())
          .toList(),
      ['daft punk', 'daft punk', 'elvis', 'émilie', 'oasis', 'œil', 'zaz'],
    );
  });

  test('matches on the album only when it is given', () {
    bool withAlbum(String query) =>
        trackMatchesSearch(title: 'Halo', artists: const ['Beyoncé'], album: 'Été à Paris', query: query);
    expect(withAlbum('ete paris'), isTrue);
    expect(withAlbum('halo ete'), isTrue);
    expect(withAlbum('londres'), isFalse);
    expect(matches('paris'), isFalse);
  });
}
