import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/networking/metadata_api_client/metadata_api_client.dart';

/// Horloge à la main : aucune attente réelle, les délais demandés sont notés.
class _Clock {
  final DateTime _start = DateTime(2026);
  Duration elapsed = Duration.zero;

  /// Changement d'heure du téléphone.
  Duration shift = Duration.zero;
  final List<Duration> waits = [];
  final List<({Duration at, Completer<void> done})> _timers = [];

  DateTime now() => _start.add(elapsed + shift);

  Future<void> wait(Duration duration) {
    waits.add(duration);
    final Completer<void> done = Completer<void>();
    _timers.add((at: elapsed + duration, done: done));
    return done.future;
  }

  /// Avance de [duration] en réveillant les attentes dans l'ordre.
  Future<void> advance(Duration duration) async {
    final Duration target = elapsed + duration;
    while (true) {
      await settle();
      final due = _timers.where((t) => t.at <= target).toList()..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) break;
      elapsed = due.first.at;
      _timers.remove(due.first);
      due.first.done.complete();
    }
    elapsed = target;
  }

  static Future<void> settle() async {
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

/// Adaptateur Dio simulé : note chaque envoi (instant et terme cherché), échoue
/// les [failTimes] premières fois, puis répond [body].
class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(
    this.clock, {
    this.failTimes = 0,
    this.failureType = DioExceptionType.connectionError,
    this.failureStatusCode,
    this.failTerm,
    this.body = '{"results":[]}',
  });

  final _Clock clock;
  final int failTimes;
  final DioExceptionType failureType;
  final int? failureStatusCode;

  /// Seul ce terme échoue (`null` : tous).
  final String? failTerm;
  final String body;

  final List<Duration> sentAt = [];
  final List<String> terms = [];
  int _failures = 0;

  int get callCount => sentAt.length;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    sentAt.add(clock.elapsed);
    final String term = options.uri.queryParameters['term'] ?? '';
    terms.add(term);
    if ((failTerm == null || failTerm == term) && _failures < failTimes) {
      _failures++;
      throw DioException(
        requestOptions: options,
        type: failureType,
        response: failureType == DioExceptionType.badResponse
            ? Response(requestOptions: options, statusCode: failureStatusCode)
            : null,
      );
    }
    return ResponseBody.fromString(body, 200);
  }

  @override
  void close({bool force = false}) {}
}

const Duration _ms500 = Duration(milliseconds: 500);
const Duration _s1 = Duration(seconds: 1);
const Duration _s2 = Duration(seconds: 2);
const Duration _s6 = Duration(seconds: 6);
const Duration _long = Duration(minutes: 30);

Matcher _cancelled = throwsA(isA<DioException>().having((e) => e.type, 'type', DioExceptionType.cancel));

void main() {
  late _Clock clock;

  setUp(() => clock = _Clock());

  MetadataApiClient clientOn(_ScriptedAdapter adapter) =>
      MetadataApiClient(dio: Dio()..httpClientAdapter = adapter, now: clock.now, wait: clock.wait);

  test('retries a transient connection error and eventually succeeds', () async {
    final adapter = _ScriptedAdapter(clock, failTimes: 2);
    final Future<List<Object>> search = clientOn(adapter).search('some query');

    await clock.advance(_long);

    expect(await search, isEmpty);
    expect(adapter.callCount, 3); // 2 échecs + 1 succès
    // 500 ms puis 1 s de reprise ; la 3e attend en plus le créneau (2 par 6 s).
    expect(clock.waits, [_ms500, _s1, const Duration(milliseconds: 4500)]);
  });

  test('retries a 429 rate-limit response after 15 s', () async {
    final adapter =
        _ScriptedAdapter(clock, failTimes: 1, failureType: DioExceptionType.badResponse, failureStatusCode: 429);
    final Future<List<Object>> search = clientOn(adapter).search('some query');

    await clock.advance(_long);

    expect(await search, isEmpty);
    expect(adapter.sentAt, [Duration.zero, const Duration(seconds: 15)]);
  });

  test('retries a 403 (iTunes\' actual rate-limit signal, verified empirically) with the long backoff', () async {
    // iTunes ne renvoie pas un 429 standard pour son blocage de débit mais un
    // 403 — vérifié empiriquement en rafale de test réelle contre l'API.
    final adapter =
        _ScriptedAdapter(clock, failTimes: 100, failureType: DioExceptionType.badResponse, failureStatusCode: 403);
    final Future<void> gaveUp = expectLater(clientOn(adapter).search('some query'), throwsA(isA<DioException>()));

    await clock.advance(_long);
    await gaveUp;

    expect(clock.waits, const [
      Duration(seconds: 15),
      Duration(seconds: 30),
      Duration(seconds: 60),
      Duration(minutes: 2),
      Duration(minutes: 4),
    ]);
    expect(adapter.callCount, 6);
  });

  test('gives up after exhausting all attempts on persistent failures', () async {
    final adapter = _ScriptedAdapter(clock, failTimes: 100);
    final Future<void> gaveUp = expectLater(clientOn(adapter).search('some query'), throwsA(isA<DioException>()));

    await clock.advance(_long);
    await gaveUp;

    expect(adapter.callCount, 4); // 1 essai + 3 reprises, jamais plus.
    expect(clock.waits, [_ms500, _s1, const Duration(milliseconds: 4500), _s2]);
  });

  test('does not retry a genuine client error (400)', () async {
    final adapter =
        _ScriptedAdapter(clock, failTimes: 100, failureType: DioExceptionType.badResponse, failureStatusCode: 400);

    await expectLater(clientOn(adapter).search('some query'), throwsA(isA<DioException>()));

    expect(adapter.callCount, 1); // aucune reprise sur une vraie erreur de requête.
    expect(clock.waits, isEmpty);
  });

  test('retryOnFailure: false gives up immediately on a transient error', () async {
    final adapter = _ScriptedAdapter(clock, failTimes: 100);

    await expectLater(clientOn(adapter).search('some query', retryOnFailure: false), throwsA(isA<DioException>()));

    expect(adapter.callCount, 1);
    expect(clock.waits, isEmpty);
  });

  test('retryOnFailure: false gives up immediately on an iTunes rate-limit block', () async {
    final adapter =
        _ScriptedAdapter(clock, failTimes: 100, failureType: DioExceptionType.badResponse, failureStatusCode: 403);

    await expectLater(clientOn(adapter).search('some query', retryOnFailure: false), throwsA(isA<DioException>()));

    expect(adapter.callCount, 1); // pas d'attente de plusieurs minutes sur le blocage 403.
    expect(clock.waits, isEmpty);
  });

  test('the metadata editor search never waits for retries', () async {
    final adapter = _ScriptedAdapter(clock, failTimes: 100);

    await expectLater(clientOn(adapter).searchByArtistAndTitle(artist: 'A', title: 'B'), throwsA(isA<DioException>()));

    expect(adapter.callCount, 1);
  });

  group('send queue', () {
    test('two simultaneous requests leave together, the next pair waits: average rate unchanged', () async {
      final adapter = _ScriptedAdapter(clock);
      final client = clientOn(adapter);

      // Paire US + FR (TrackAutoEnricher) puis une troisième requête aussitôt.
      final Future<void> all =
          Future.wait([client.search('a', country: 'US'), client.search('a', country: 'FR'), client.search('b')]);
      await clock.advance(_long);
      await all;

      expect(adapter.sentAt, [Duration.zero, Duration.zero, _s6]);
    });

    test('a screen request goes before the patient ones, in order inside each queue', () async {
      final adapter = _ScriptedAdapter(clock);
      final client = clientOn(adapter);

      final Future<void> all = Future.wait([
        client.search('a'),
        client.search('b'),
        client.search('c'),
        client.search('d', retryOnFailure: false),
        client.search('e', retryOnFailure: false),
        client.search('f'),
      ]);
      await clock.advance(_long);
      await all;

      expect(adapter.terms, ['a', 'b', 'd', 'e', 'c', 'f']);
      expect(adapter.sentAt, [Duration.zero, Duration.zero, _s6, _s6, _s6 * 2, _s6 * 2]);
    });

    test('a request arriving while the queue waits takes the next slot if it is a screen one', () async {
      final adapter = _ScriptedAdapter(clock);
      final client = clientOn(adapter);
      final List<Future<void>> all = [client.search('a'), client.search('b'), client.search('c')];
      await clock.advance(_s2);

      all.add(client.search('ui', retryOnFailure: false));
      await clock.advance(_long);
      await Future.wait(all);

      expect(adapter.terms, ['a', 'b', 'ui', 'c']);
    });

    test('a cancelled request leaves the queue at once and takes no slot', () async {
      final adapter = _ScriptedAdapter(clock);
      final client = clientOn(adapter);
      final CancelToken token = CancelToken();
      final List<Future<void>> all = [client.search('a'), client.search('b')];
      final Future<void> gone = expectLater(client.search('c', cancelToken: token), _cancelled);
      all
        ..add(client.search('d'))
        ..add(client.search('e'));
      await clock.advance(_s1);

      token.cancel();
      // Sans avancer l'horloge : l'annulation n'attend pas le créneau.
      await gone;
      await clock.advance(_long);
      await Future.wait(all);

      expect(adapter.terms, ['a', 'b', 'd', 'e']);
      expect(adapter.sentAt, [Duration.zero, Duration.zero, _s6, _s6]);
    });

    test('an already cancelled request is never queued', () async {
      final adapter = _ScriptedAdapter(clock);
      final CancelToken token = CancelToken()..cancel();

      await expectLater(clientOn(adapter).search('a', cancelToken: token), _cancelled);

      expect(adapter.callCount, 0);
    });

    test('a clock set back never holds a request for more than one window', () async {
      final adapter = _ScriptedAdapter(clock);
      final client = clientOn(adapter);
      final List<Future<void>> all = [client.search('a'), client.search('b')];
      await clock.advance(_s1);

      clock.shift = const Duration(hours: -3);
      all.addAll([client.search('c'), client.search('d'), client.search('e')]);
      await clock.advance(_long);
      await Future.wait(all);

      expect(adapter.terms, ['a', 'b', 'c', 'd', 'e']);
      expect(clock.waits, everyElement(lessThanOrEqualTo(_s6)));
    });

    test('a screen request still leaves while a patient one waits out a 403 block', () async {
      final adapter = _ScriptedAdapter(clock,
          failTimes: 1, failTerm: 'bg', failureType: DioExceptionType.badResponse, failureStatusCode: 403);
      final client = clientOn(adapter);
      final Future<void> background = client.search('bg');
      await clock.advance(_s1);

      await client.search('ui', retryOnFailure: false);

      expect(adapter.terms, ['bg', 'ui']);
      expect(adapter.sentAt.last, _s1);
      await clock.advance(_long);
      await background;
    });
  });

  group('artist identity', () {
    const String body = '{"results":['
        '{"artistName":"Queen Latifah","primaryGenreName":"Hip-Hop","collectionName":"Other","collectionId":1},'
        '{"artistName":"Beyoncé","primaryGenreName":"Pop","collectionName":"Lemonade","collectionId":2},'
        '{"artistName":"Sans numéro","collectionName":"Broken"}]}';

    test('searchArtist ignores a differently named artist, accents apart', () async {
      final adapter = _ScriptedAdapter(clock, body: body);
      final client = clientOn(adapter);

      expect((await client.searchArtist('Beyonce'))!.genre, 'Pop');
      expect(await client.searchArtist('Queen'), isNull);
    });

    test('the discography matches the artist without caring about accents', () async {
      final adapter = _ScriptedAdapter(clock, body: body);

      final albums = await clientOn(adapter).searchAlbumsByArtist('Beyonce');

      expect(albums.map((a) => a.title), ['Lemonade']);
    });
  });
}
