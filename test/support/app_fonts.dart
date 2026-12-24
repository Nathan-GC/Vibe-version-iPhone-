import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// À passer à `setUpAll` dans tout test qui affiche le thème de l'app.
///
/// `flutter test` ne charge pas les polices déclarées dans pubspec.yaml : sans
/// cet appel, les textes sont mesurés avec la police de test, bien plus large.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final FontLoader outfit = FontLoader('Outfit');
  for (final String weight in const ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    outfit.addFont(rootBundle.load('assets/fonts/Outfit-$weight.ttf'));
  }
  await outfit.load();
}
