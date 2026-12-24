import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/platform/app_platform.dart';
import '../../../core/shared/text/french_count.dart';
import '../../../core/storage/metadata_extractor/embedded_cover_backfill.dart';
import '../../../core/storage/scanner/full_device_scan_service.dart';
import '../../library/data/documents_sync_controller.dart';
import '../../library/data/library_rescan_service.dart';
import '../../settings/data/auto_enrich_preference.dart';
import '../data/onboarding_providers.dart';

/// La page de l'app dans les réglages du téléphone ; remplacé dans les tests.
final Provider<Future<bool> Function()> openAppSettingsProvider =
    Provider<Future<bool> Function()>((ref) => openAppSettings);

/// Premier lancement, une fois les conditions acceptées (étape 1, écran
/// affiché avant l'app — voir runLegalConsentGate), dans cet ordre strict :
/// (2) autorisation des notifications, (3) accès aux fichiers audio, (4)
/// import automatique de l'appareil, (5) enrichissement automatique
/// (seulement si import). Aucun scan ni appel réseau avant (4) et (5).
/// Ensuite : progression du scan plein-appareil (Étape 8), puis lecteur.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final GoRouter router = GoRouter.of(context);
    final OnboardingPermissions permissions = ref.read(onboardingPermissionsProvider);
    // Une demande en échec vaut un refus : sinon l'accueil resterait une page vide.
    await permissions.requestNotifications(onTap: () => router.push('/space/cleanup')).catchError((Object _) {});
    final bool audioGranted = await permissions.requestAudio().catchError((Object _) => false);
    if (!mounted) return;
    if (!audioGranted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text(
          'Permission audio refusée — vous pourrez importer vos morceaux manuellement depuis Espace → Bibliothèque.',
        ),
        // Lu ici : le message reste après la fermeture de cette page.
        action: SnackBarAction(label: 'Réglages', onPressed: ref.read(openAppSettingsProvider)),
        // Avec une action, il resterait sinon jusqu'à ce qu'on le balaie.
        persist: false,
        duration: const Duration(seconds: 8),
      ));
      return _withoutImport();
    }

    final bool import = await _ask(
      // iOS : seul le dossier de l'app est accessible, pas tout l'appareil
      // (voir DeviceRootResolver) — la question le dit.
      AppPlatform.isIOS
          ? 'Souhaitez-vous importer automatiquement tous les titres audio présents dans '
              'Fichiers › Sur mon iPhone › Vibe ?'
          : 'Souhaitez-vous importer automatiquement tous les titres audio présents sur votre appareil ?',
      decline: 'Refuser',
      accept: 'Importer',
    );
    if (!import) return _withoutImport();

    final bool enrich = await _ask(
      'Souhaitez-vous renommer et enrichir automatiquement les pistes importées '
      '(pochettes et métadonnées via iTunes/MusicBrainz) ?',
      decline: 'Non merci',
      accept: 'Activer',
    );
    // Même réglage que Paramètres > Confidentialité, lu par le scan.
    await ref.read(autoEnrichOnImportProvider.notifier).set(enrich);
    if (!mounted) return;

    setState(() => _scanning = true);
    await _scan();
  }

  /// Aussi appelé par « Réessayer » : en cas d'échec, l'écran reste là.
  Future<void> _scan() async {
    await ref.read(onboardingScanControllerProvider.notifier).start();
    if (!mounted) return;
    final OnboardingScanState state = ref.read(onboardingScanControllerProvider);
    if (state.failed) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_summary(state))));
    context.go('/player');
  }

  static String _summary(OnboardingScanState state) {
    final int ready = state.readyCount;
    final int ignored = state.unreadable;
    return [
      if (ready == 0) 'Aucun titre trouvé' else if (ready == 1) '1 titre prêt' else '$ready titres prêts',
      if (ignored == 1) '1 fichier illisible ignoré' else if (ignored > 1) '$ignored fichiers illisibles ignorés',
    ].join(' · ');
  }

  /// Audio refusé (étape 3), import refusé (étape 4) ou abandonné faute de
  /// stockage lisible : les imports manuels ultérieurs restent hors-ligne
  /// (Paramètres > Confidentialité, réactivable à tout moment).
  Future<void> _withoutImport() async {
    await ref.read(autoEnrichOnImportProvider.notifier).set(false);
    // iOS (seul le refus de l'étape 4 mène ici) : plus de synchronisation du
    // dossier à l'ouverture, seulement depuis le bouton de la Bibliothèque.
    if (AppPlatform.isIOS) await DocumentsSyncController.disableAutomaticSync();
    await ref.read(onboardingStorageProvider).markCompleted();
    // Installation neuve (bibliothèque vide) : rien à rescanner, les imports
    // manuels suivants passent déjà par le pipeline courant.
    await LibraryRescanService.markDone();
    await EmbeddedCoverBackfill.markDone();
    if (mounted) context.go('/player');
  }

  /// Modale des étapes 4 et 5 ; fermée sans réponse (bouton retour) = refus.
  Future<bool> _ask(String question, {required String decline, required String accept}) async {
    if (!mounted) return false;
    final bool? answer = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        content: Text(question),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(decline)),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(accept)),
        ],
      ),
    );
    return answer ?? false;
  }

  @override
  Widget build(BuildContext context) {
    // Écran vide sous les demandes des étapes 2 à 5 : rien ne dépasse des
    // modales.
    if (!_scanning) return const Scaffold();

    final OnboardingScanState state = ref.watch(onboardingScanControllerProvider);
    final TextTheme text = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          // Défile si le texte agrandi ne tient pas à l'écran.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.library_music_outlined, size: 64),
                const SizedBox(height: 24),
                Text('Bienvenue', style: text.headlineSmall),
                const SizedBox(height: 8),
                if (state.failed) ...[
                  Text(
                    'Impossible de lire les fichiers de l\'appareil.',
                    textAlign: TextAlign.center,
                    style: text.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  FilledButton(onPressed: _scan, child: const Text('Réessayer')),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _withoutImport, child: const Text('Continuer sans importer')),
                ] else ...[
                  Text(_statusLabel(state), textAlign: TextAlign.center, style: text.bodyMedium),
                  const SizedBox(height: 24),
                  LinearProgressIndicator(value: state.total > 0 ? state.processed / state.total : null),
                  const SizedBox(height: 8),
                  if (state.total > 0)
                    Text('${state.processed} / ${state.total} titres traités', style: text.bodySmall),
                  if (state.skippedIncompleteDownloads > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      countOf(state.skippedIncompleteDownloads, 'téléchargement incomplet ignoré'),
                      textAlign: TextAlign.center,
                      style: text.bodySmall,
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _statusLabel(OnboardingScanState state) {
    switch (state.phase) {
      case FullDeviceScanPhase.listingFiles:
        // iOS : seul le dossier de l'app est accessible (Fichiers > Sur mon
        // iPhone > Vibe), pas tout l'appareil — voir DeviceRootResolver.
        return AppPlatform.isIOS
            ? 'Recherche des fichiers audio dans Fichiers › Sur mon iPhone › Vibe...'
            : 'Recherche des fichiers audio sur l\'appareil...';
      case FullDeviceScanPhase.indexing:
        return 'Indexation de votre bibliothèque...';
      case FullDeviceScanPhase.done:
        return 'Bibliothèque prête !';
    }
  }
}
