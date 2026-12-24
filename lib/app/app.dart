import 'dart:async';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform/app_platform.dart';
import '../core/purge/purge_providers.dart';
import '../core/shared/onboarding_storage.dart';
import '../core/storage/cover_art/remote_cover_auto_trigger.dart';
import '../core/storage/database/database_backup.dart';
import '../core/storage/database/database_provider.dart';
import '../core/storage/metadata_extractor/embedded_cover_backfill.dart';
import '../core/theme/global_theme/global_theme.dart';
import '../core/theme/global_theme/system_bars.dart';
import '../features/library/data/library_rescan_providers.dart';
import '../features/library/data/documents_sync_controller.dart';
import 'bootstrap.dart';
import 'router.dart';

class PlaylistApp extends ConsumerStatefulWidget {
  const PlaylistApp({super.key});

  @override
  ConsumerState<PlaylistApp> createState() => _PlaylistAppState();
}

class _PlaylistAppState extends ConsumerState<PlaylistApp> {
  // iOS : retour au premier plan -> synchronisation du dossier Documents
  // (morceaux déposés entre-temps depuis l'app Fichiers ou le Finder).
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    if (AppPlatform.isIOS) {
      _lifecycleListener = AppLifecycleListener(onResume: _syncDocumentsLibraryIfOnboarded);
    }
    // Après la première frame (Activity Android attachée), les conditions
    // étant déjà acceptées (voir runLegalConsentGate dans main.dart).
    // Repli premier-plan de la purge mensuelle (Étape 7) : le tap sur la
    // notification navigue vers la vue de nettoyage via le routeur global.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Premier lancement : l'onboarding demande lui-même notifications et
      // audio, une seule fois (voir OnboardingScreen). Lancements suivants :
      // aucune nouvelle demande d'autorisation — un refus reste respecté —,
      // seul le tap sur la notification de nettoyage est câblé. La
      // vérification de purge, simple lecture de la base locale, est faite
      // dans les deux cas.
      if (await OnboardingStorage().isFirstLaunch()) {
        appRouter.go('/onboarding');
      } else {
        if (AppPlatform.isIOS) {
          // iOS : indexation incrémentale des morceaux déposés dans Fichiers >
          // Sur mon iPhone > Vibe, en tâche de fond (sauf si l'import a été
          // refusé à l'onboarding, voir DocumentsSyncController).
          unawaited(ref.read(documentsSyncControllerProvider.notifier).sync(automatic: true));
        }
        // Des notifications en échec ne doivent pas emporter la suite.
        await runStartupStep(
          'notifications',
          () => ref.read(localNotificationServiceProvider).initialize(
                // Par-dessus la page en cours : `go` la remplaçait (Retour quittait l'app).
                onNotificationTap: () => appRouter.push('/space/cleanup'),
              ),
        );
        // Pochettes trouvées en ligne et encore stockées sous forme d'URL :
        // téléchargées une fois pour toutes sur l'appareil (jamais avant la
        // fin de l'onboarding, ni interrupteur « Enrichissement automatique »
        // sur OFF — relus par le localiseur à chaque passe). Le service reste
        // ensuite à l'écoute des nouvelles pochettes et de l'interrupteur.
        unawaited(ref.read(remoteCoverAutoTriggerProvider).runPass());
        // Nouveau scan des métadonnées après une mise à jour (nouveau découpage
        // des noms + correspondance iTunes sur TOUS les titres), une seule fois,
        // reprenable. Même garde RGPD que ci-dessus, relue avant chaque titre ;
        // ses pochettes sont rapatriées à sa fin.
        unawaited(ref.read(libraryRescanServiceProvider).runIfPending());
        // Rattrapage des pochettes et des années écrites dans les fichiers déjà importés (local, sans réseau).
        unawaited(ref.read(embeddedCoverBackfillProvider).runOnce());
      }

      // Copies d'avant mise à jour de la base : déposées là où l'utilisateur
      // peut les récupérer (dossier externe de l'app). La base est ouverte ici
      // exprès : la vérification qui suit s'en passe si la précédente est récente.
      unawaited(publishDatabaseBackups(ref.read(appDatabaseProvider).customSelect('SELECT 1').get()));

      await runStartupStep('purge', () => ref.read(purgeCheckOnLaunchProvider.future));
    });
  }

  Future<void> _syncDocumentsLibraryIfOnboarded() async {
    // Pendant l'onboarding, c'est son propre scan qui indexe ce dossier.
    if (await OnboardingStorage().isFirstLaunch() || !mounted) return;
    await ref.read(documentsSyncControllerProvider.notifier).sync(automatic: true);
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeMode themeMode = ref.watch(globalThemeModeProvider);
    final Color userAccent = ref.watch(userAccentColorProvider);

    return MaterialApp.router(
      title: 'Vibe',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      // Textes de Flutter (« Copier », « Retour », lecteurs d'écran) : l'app est en
      // français quelle que soit la langue du téléphone.
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Identité visuelle UNIQUE de l'app : mode clair/sombre + couleur principale
      // des Réglages, jamais la Vibe de la playlist en cours de lecture (celle-ci
      // ne teinte que le Lecteur et sa file d'attente, voir MasterPlayerScreen).
      theme: applyAccent(buildLightTheme(seedColor: userAccent), userAccent),
      darkTheme: applyAccent(buildDarkTheme(seedColor: userAccent), userAccent),
      // Fondu lors d'un changement d'identité dans les Réglages (barre de
      // navigation, fond des cartes...). Une seule animation de thème : celle
      // de MaterialApp.
      themeAnimationDuration: const Duration(milliseconds: 800),
      themeAnimationCurve: Curves.easeInOutCubic,
      // Icônes du système selon le thème de l'app, qui peut différer de celui du
      // téléphone. Le Lecteur pose les siennes, selon sa Vibe.
      builder: (context, child) {
        final Color ground = Theme.of(context).scaffoldBackgroundColor;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: systemBars(context, top: ground, bottom: ground),
          child: child!,
        );
      },
      routerConfig: appRouter,
    );
  }
}
