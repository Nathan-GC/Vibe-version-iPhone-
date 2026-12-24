import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Un fichier oublié dans pubspec.yaml ferait retomber sans bruit sur la
  // police système, ou sur un gras simulé.
  test('the Outfit family declares every weight used by the theme, with its OFL licence', () async {
    final List<dynamic> families = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<dynamic>;
    final Map<String, dynamic> outfit =
        families.cast<Map<String, dynamic>>().singleWhere((family) => family['family'] == 'Outfit');

    expect(outfit['fonts'], [
      for (final (String name, int weight) in const [
        ('Regular', 400),
        ('Medium', 500),
        ('SemiBold', 600),
        ('Bold', 700),
      ])
        {'weight': weight, 'asset': 'assets/fonts/Outfit-$name.ttf'},
    ]);
    final List<String> assets = (await AssetManifest.loadFromAssetBundle(rootBundle)).listAssets();
    expect(assets, contains('assets/fonts/OFL.txt'));
  });
}
