import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/shared/text/french_count.dart';

void main() {
  test('the plural starts at two, and every word takes it', () {
    expect(countOf(0, 'titre'), '0 titre');
    expect(countOf(1, 'titre renommé'), '1 titre renommé');
    expect(countOf(2, 'titre'), '2 titres');
    expect(countOf(3, 'titre renommé'), '3 titres renommés');
  });
}
