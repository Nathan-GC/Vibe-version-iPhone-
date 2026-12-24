import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../design_system/vibe_design_system.dart';
import 'theme_preferences_storage.dart';

/// Palette de couleurs principales proposée dans Réglages (carrousel
/// horizontal façon Spotify) — teinte de base (`ColorScheme.fromSeed`) de
/// l'identité visuelle de toute l'app (voir [applyAccent]).
const List<Color> kAccentColorChoices = [
  Color(0xFF1DB954), // vert Spotify — repli par défaut, familier de l'UX visée.
  Color(0xFF9B51E0),
  Color(0xFF2F80ED),
  Color(0xFF00F0FF),
  Color(0xFFFF3D68),
  Color(0xFFFF8A00),
  Color(0xFFFFE14D),
  Color(0xFF6FCF97),
];

/// Lit le mode et la couleur enregistrés. Attendu par main.dart avant `runApp`,
/// pour que la première image les porte déjà.
Future<void> restoreThemePreferences(ProviderContainer container) => Future.wait([
      container.read(globalThemeModeProvider.notifier).restore(),
      container.read(userAccentColorProvider.notifier).restore(),
    ]);

/// Layer A : thème global de l'app (dark/light système), indépendant
/// du Vibe Engine par playlist (Layer B, voir vibe_engine.dart). Persisté
/// (voir ThemePreferencesStorage) et lu au démarrage (voir
/// [restoreThemePreferences]).
class GlobalThemeMode extends Notifier<ThemeMode> {
  final ThemePreferencesStorage _storage = ThemePreferencesStorage();

  @override
  ThemeMode build() {
    Future.microtask(restore);
    return ThemeMode.system;
  }

  Future<void> restore() async {
    final ThemeMode? persisted = await _storage.loadThemeMode();
    if (persisted != null && ref.mounted) state = persisted;
  }

  void setThemeMode(ThemeMode mode) {
    state = mode;
    unawaited(_storage.saveThemeMode(mode));
  }
}

final NotifierProvider<GlobalThemeMode, ThemeMode> globalThemeModeProvider =
    NotifierProvider<GlobalThemeMode, ThemeMode>(GlobalThemeMode.new);

/// Couleur principale choisie par l'utilisateur (Réglages > carrousel de
/// couleurs) — seed de [buildLightTheme]/[buildDarkTheme], donc de l'identité
/// visuelle stable de toute l'app (la Vibe d'une playlist ne reteinte que le
/// Lecteur, voir `MasterPlayerScreen`).
class UserAccentColor extends Notifier<Color> {
  final ThemePreferencesStorage _storage = ThemePreferencesStorage();

  @override
  Color build() {
    Future.microtask(restore);
    return kAccentColorChoices.first;
  }

  Future<void> restore() async {
    final Color? persisted = await _storage.loadAccentColor();
    if (persisted != null && ref.mounted) state = persisted;
  }

  void setAccentColor(Color color) {
    state = color;
    unawaited(_storage.saveAccentColor(color));
  }
}

final NotifierProvider<UserAccentColor, Color> userAccentColorProvider =
    NotifierProvider<UserAccentColor, Color>(UserAccentColor.new);

/// Famille déclarée dans pubspec.yaml (assets/fonts/, graisses 400 à 700).
const String _fontFamily = 'Outfit';

/// Hiérarchie typographique du Design System — Outfit,
/// sans-serif moderne et lisible, avec des poids marqués pour distinguer
/// clairement titres/corps/légendes (charte inspirée de Spotify).
TextTheme _buildTextTheme(Brightness brightness) {
  final Color baseColor = brightness == Brightness.dark ? Colors.white : Colors.black87;
  final TextTheme theme = ThemeData.light()
      .textTheme
      .apply(fontFamily: _fontFamily, bodyColor: baseColor, displayColor: baseColor)
      .copyWith(
        headlineSmall: TextStyle(fontFamily: _fontFamily, fontSize: 24, fontWeight: FontWeight.w700, color: baseColor),
        titleLarge: TextStyle(fontFamily: _fontFamily, fontSize: 20, fontWeight: FontWeight.w700, color: baseColor),
        titleMedium: TextStyle(fontFamily: _fontFamily, fontSize: 16, fontWeight: FontWeight.w600, color: baseColor),
        bodyLarge: TextStyle(fontFamily: _fontFamily, fontSize: 15, fontWeight: FontWeight.w400, color: baseColor),
        bodyMedium: TextStyle(fontFamily: _fontFamily, fontSize: 13, fontWeight: FontWeight.w400, color: baseColor),
        bodySmall: TextStyle(
          fontFamily: _fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: baseColor.withValues(alpha: 0.7),
        ),
        labelLarge: TextStyle(fontFamily: _fontFamily, fontSize: 14, fontWeight: FontWeight.w600, color: baseColor),
      );
  // Outfit n'a ni grec ni cyrillique ("Σ" rendu "C") : repli explicite, posé en
  // dernier pour ne pas être perdu par les styles remplacés ci-dessus.
  TextStyle? withFallback(TextStyle? style) => style?.copyWith(fontFamilyFallback: _fontFamilyFallback);
  return TextTheme(
    displayLarge: withFallback(theme.displayLarge),
    displayMedium: withFallback(theme.displayMedium),
    displaySmall: withFallback(theme.displaySmall),
    headlineLarge: withFallback(theme.headlineLarge),
    headlineMedium: withFallback(theme.headlineMedium),
    headlineSmall: withFallback(theme.headlineSmall),
    titleLarge: withFallback(theme.titleLarge),
    titleMedium: withFallback(theme.titleMedium),
    titleSmall: withFallback(theme.titleSmall),
    bodyLarge: withFallback(theme.bodyLarge),
    bodyMedium: withFallback(theme.bodyMedium),
    bodySmall: withFallback(theme.bodySmall),
    labelLarge: withFallback(theme.labelLarge),
    labelMedium: withFallback(theme.labelMedium),
    labelSmall: withFallback(theme.labelSmall),
  );
}

/// Noms absents ignorés par le moteur ; iOS retombe sur la police système.
const List<String> _fontFamilyFallback = ['Roboto', 'Noto Sans', 'sans-serif'];

/// Exposé pour les tests.
@visibleForTesting
TextTheme buildTextThemeForTest(Brightness brightness) => _buildTextTheme(brightness);

/// Applique les formes du Design System (cartes/modales à [AppRadii.card],
/// boutons d'action principale en "Pill" — voir `vibe_design_system.dart`) à
/// [base], commun aux thèmes clair et sombre.
ThemeData _applyDesignSystemShapes(ThemeData base) {
  return base.copyWith(
    textTheme: _buildTextTheme(base.brightness),
    cardTheme: base.cardTheme.copyWith(
      shape: AppShapes.card,
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          shape: AppShapes.pill, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
          shape: AppShapes.pill, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          shape: AppShapes.pill, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
    ),
    chipTheme: base.chipTheme.copyWith(shape: AppShapes.pill),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(shape: AppShapes.modalTop),
    dialogTheme: base.dialogTheme.copyWith(shape: AppShapes.card),
    snackBarTheme: base.snackBarTheme.copyWith(behavior: SnackBarBehavior.floating, shape: AppShapes.message),
  );
}

ThemeData buildLightTheme({Color seedColor = const Color(0xFF1DB954)}) {
  final ThemeData base = ThemeData(
    brightness: Brightness.light,
    useMaterial3: true,
    colorSchemeSeed: seedColor,
  );
  return _applyDesignSystemShapes(base);
}

ThemeData buildDarkTheme({Color seedColor = const Color(0xFF1DB954)}) {
  final ThemeData base = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorSchemeSeed: seedColor,
  );
  return _applyDesignSystemShapes(base);
}

/// Reteinte [base] avec [accent] — la couleur des Réglages pour le thème de l'app
/// (voir `PlaylistApp`), celle de la Vibe pour le Lecteur (voir
/// `MasterPlayerScreen`) :
/// `ColorScheme.fromSeed` dérive une palette harmonieuse et suffisamment
/// contrastée à partir de l'accent choisi, qui irrigue automatiquement AppBar,
/// Card, NavigationBar, boutons... (comportement par défaut de Material 3,
/// aucune sous-config à dupliquer).
///
/// Un seul fond : toutes les surfaces neutres reçoivent la même légère teinte de
/// l'accent. Posée sur la page seule, elle la détachait des barres du haut et du
/// bas, restées grises ou crème.
ThemeData applyAccent(ThemeData base, Color accent) {
  final ColorScheme seeded = ColorScheme.fromSeed(seedColor: accent, brightness: base.brightness);
  Color tinted(Color surface) => Color.alphaBlend(accent.withValues(alpha: 0.05), surface);
  final ColorScheme scheme = seeded.copyWith(
    surface: tinted(seeded.surface),
    surfaceDim: tinted(seeded.surfaceDim),
    surfaceBright: tinted(seeded.surfaceBright),
    surfaceContainerLowest: tinted(seeded.surfaceContainerLowest),
    surfaceContainerLow: tinted(seeded.surfaceContainerLow),
    surfaceContainer: tinted(seeded.surfaceContainer),
    surfaceContainerHigh: tinted(seeded.surfaceContainerHigh),
    surfaceContainerHighest: tinted(seeded.surfaceContainerHighest),
  );
  return base.copyWith(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    // Sinon, au défilement, Material ajoute l'accent par-dessus `surfaceContainer`.
    appBarTheme: base.appBarTheme.copyWith(surfaceTintColor: Colors.transparent),
  );
}
