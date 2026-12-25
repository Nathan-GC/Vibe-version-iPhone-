import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/awake_timeout.dart';

void main() {
  const Duration limit = Duration(milliseconds: 200);

  test('gives back the result, or the error, of the work', () async {
    expect(await Future<int>.value(3).timeoutAwake(limit), 3);
    await expectLater(Future<int>.error(StateError('non')).timeoutAwake(limit), throwsStateError);
  });

  test('gives up once the whole limit has passed, not before', () async {
    final Stopwatch watch = Stopwatch()..start();

    await expectLater(Completer<int>().future.timeoutAwake(limit), throwsA(isA<TimeoutException>()));

    expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(limit.inMilliseconds - 10));
  });

  test('a freeze longer than the limit does not fail the work it interrupted', () async {
    final Completer<int> work = Completer<int>();
    final Future<int> result = work.future.timeoutAwake(limit);

    // Gel : rien ne tourne, puis le minuteur en retard passe avant le travail.
    final Stopwatch frozen = Stopwatch()..start();
    while (frozen.elapsed < limit * 2) {}
    Timer(const Duration(milliseconds: 20), () => work.complete(3));

    expect(await result, 3);
  });
}
