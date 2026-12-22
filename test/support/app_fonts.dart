import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:playlist_app/core/theme/global_theme/global_theme.dart';

/// À passer à `setUpAll` dans tout test qui affiche le thème de l'app.
///
/// google_fonts charge Outfit en tâche de fond au premier usage, puis Flutter
/// redessine tout l'arbre. Si ce chargement finit après le test, Flutter y voit
/// une animation encore en cours (« An animation is still running even after the
/// widget tree was disposed ») : on charge donc la police avant.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false; // comme main.dart
  buildLightTheme();
  buildDarkTheme();
  await GoogleFonts.pendingFonts();
}
