import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/text/clock.dart';

void main() {
  test('minutes and two-digit seconds, without hours', () {
    expect(clock(Duration.zero), '0:00');
    expect(clock(const Duration(seconds: 9, milliseconds: 900)), '0:09');
    expect(clock(const Duration(minutes: 4, seconds: 5)), '4:05');
    expect(clock(const Duration(hours: 1, minutes: 2, seconds: 3)), '62:03');
  });
}
