import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/purge/local_notification_service.dart';

void main() {
  test('the notification speaks French, one title or several', () {
    expect(orphanCleanupText(1), startsWith('1 titre n\'est dans aucune'));
    expect(orphanCleanupText(12), startsWith('12 titres ne sont dans aucune'));
  });
}
