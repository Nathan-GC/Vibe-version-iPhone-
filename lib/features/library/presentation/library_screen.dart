import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/shared/permission_retry.dart';
import '../../../core/shared/text/french_count.dart';
import '../../../core/shared/widgets/blacklisted_import_dialog.dart';
import '../../../core/shared/widgets/enrichment_source_dialog.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/library_category_picker.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/mini_player.dart';
import '../../../core/shared/widgets/state_message.dart';
import '../../../core/shared/widgets/track_actions_sheet.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/cover_art/remote_cover_localizer.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/blacklist_repository.dart';
import '../../../core/storage/database/duplicate_track_group.dart';
import '../../../core/storage/database/library_category.dart';
import '../../../core/storage/database/track_enricher.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/storage/scanner/audio_import_pipeline.dart';
import '../../../core/storage/scanner/documents_library_sync.dart';
import '../../../core/storage/scanner/scanned_track.dart';
import '../../../core/storage/storage_manager/picked_file_cache.dart';
import '../../settings/data/auto_enrich_preference.dart';
import '../data/documents_sync_controller.dart';
import '../data/library_enrichment_runner.dart';
import '../data/library_enrichment_session.dart';
import '../data/library_providers.dart';
import 'import/importable_audio_screen.dart';
import 'library_rescan_banner.dart';
import 'metadata_editor_modal.dart';

/// Bibliothèque locale : import manuel de MP3 depuis le stockage (copiés
/// automatiquement dans le dossier de l'app, voir StorageManagerService),
/// liste des morceaux déjà connus (Étape 3).
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  /// Import en cours. L'enrichissement, lui, vit dans [LibraryEnrichmentSession].
  bool _busy = false;

  /// Avancement, hors de `setState` : à chaque titre, seule sa ligne se redessine.
  final ValueNotifier<String> _statusMessage = ValueNotifier('');

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Demande posée avant la navigation (renommage rapide) : l'écoute de
    // `build` ne voit pas la valeur initiale, on la consomme donc ici, une
    // fois le premier cadre posé (le dialogue de choix de source a besoin du
    // contexte monté).
    WidgetsBinding.instance.addPostFrameCallback((_) => _runRequestedEnrichment());
  }

  @override
  void dispose() {
    _statusMessage.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Lance « Enrichir tout » si une demande one-shot est en attente ; la
  /// consommation la remet à zéro, impossible de la rejouer. Jamais laissée de
  /// côté : pendant une passe, la nouvelle prend la suite.
  void _runRequestedEnrichment() {
    if (!mounted) return;
    if (ref.read(enrichAllRequestProvider.notifier).consume()) unawaited(_enrichLibrary());
  }

  /// « Importer des MP3 » : choisir les fichiers, puis les importer.
  Future<void> _importFiles() async {
    final List<String?> paths = await _chooseFiles();
    if (paths.isEmpty || !mounted) return;
    await _importPaths(paths);
  }

  /// Écran de l'app listant les fichiers audio du téléphone pas encore en
  /// bibliothèque ; le sélecteur système si l'autorisation audio est refusée
  /// ou si l'utilisateur choisit « Parcourir les dossiers… ». Liste vide =
  /// rien à importer.
  Future<List<String?>> _chooseFiles() async {
    // iOS : aucune app ne peut lister les fichiers audio du téléphone — le
    // sélecteur de l'app Fichiers reste le seul accès (Android : inchangé).
    if (AppPlatform.isIOS) return _pickWithSystemPicker();
    // Sans autorisation le recensement ne verrait rien (Android 12 et moins :
    // READ_EXTERNAL_STORAGE, voir requestAudioFilesAccess).
    if (!await requestAudioFilesAccess() || !mounted) return _pickWithSystemPicker();

    final ImportableAudioResult? result = await Navigator.of(context).push<ImportableAudioResult>(
      MaterialPageRoute(builder: (context) => const ImportableAudioScreen()),
    );
    return switch (result) {
      ImportableAudioPicked(:final paths) => paths,
      ImportableAudioBrowse() => await _pickWithSystemPicker(),
      null => const [],
    };
  }

  Future<List<String?>> _pickWithSystemPicker() async {
    final List<PlatformFile> picked = await FilePicker.pickFiles(type: FileType.audio);
    return [for (final PlatformFile file in picked) file.path];
  }

  /// Boucle d'import commune à l'écran et au sélecteur système. Un chemin
  /// `null` (le sélecteur n'en donne pas toujours) compte comme un échec.
  Future<void> _importPaths(List<String?> picked) async {
    _statusMessage.value = 'Import 0 / ${picked.length}...';
    setState(() => _busy = true);

    // Lue avant toute attente : l'enrichissement part même si l'écran est quitté.
    final LibraryEnrichmentSession session = ref.read(libraryEnrichmentSessionProvider.notifier);

    try {
      final AudioImportPipeline pipeline = AudioImportPipeline(
        storageManager: ref.read(storageManagerServiceProvider),
        scanService: ref.read(libraryScanServiceProvider),
        trackRepository: ref.read(trackRepositoryProvider),
        blacklistRepository: ref.read(blacklistRepositoryProvider),
      );

      int imported = 0;
      int tooShort = 0;
      int failed = 0;
      int restored = 0;
      int keptHidden = 0;
      int alreadyInLibrary = 0;
      final List<(String, BlacklistedTrack)> blacklisted = [];
      // Renommés (repli FilenameSanitizer, pas de tag ID3 exploitable) parmi
      // ce lot — seuls ceux-là seront enrichis automatiquement juste après,
      // une fois TOUS les fichiers du lot renommés et persistés (phase 1
      // renommage, puis phase 2 enrichissement, jamais entrelacées).
      final List<ScannedTrack> renamedTracks = [];

      for (int i = 0; i < picked.length; i++) {
        final String? path = picked[i];
        if (path != null) {
          try {
            // Copie privée supprimée d'office si le fichier est refusé
            // (< 30 s) ou échoue, voir AudioImportPipeline.
            final ScannedTrack? track = await pipeline.importFile(File(path));
            if (track != null) {
              imported++;
              if (track.wasRenamedFromFilename) renamedTracks.add(track);
            } else {
              tooShort++;
            }
          } on BlacklistedImportException catch (blocked) {
            blacklisted.add((path, blocked.entry));
          } on AlreadyInLibraryImportException {
            // Rien copié ni écrasé : compté à part, voir AudioImportPipeline.
            alreadyInLibrary++;
          } catch (error, stack) {
            // Distingué de "trop court" : un import qui échoue (stockage,
            // permission, fichier corrompu...) doit rester visible plutôt que
            // de se fondre dans les morceaux légitimement ignorés — c'est
            // justement ce qui rendait un vrai problème indétectable depuis
            // l'app installée sur téléphone.
            recordError('Import', error, stack);
            failed++;
          }
        } else {
          failed++;
        }

        if (mounted) _statusMessage.value = 'Import ${i + 1} / ${picked.length}...';
      }

      // Titres en liste noire : jamais réimportés sans l'accord explicite de
      // l'utilisateur, demandé une fois le reste du lot importé.
      for (final (String path, BlacklistedTrack entry) in blacklisted) {
        if (!mounted || !await confirmRestoreBlacklisted(context, entry)) {
          keptHidden++;
          continue;
        }
        try {
          if (await pipeline.restoreBlacklisted(File(path), entry) != null) {
            restored++;
          } else {
            tooShort++;
          }
        } catch (error, stack) {
          recordError('Import', error, stack);
          failed++;
        }
      }

      // Import manuel : enrichissement automatique des morceaux renommés (iTunes
      // puis MusicBrainz), sans question, en fond : l'écran reste libre. Seul le
      // bouton étoile ✨ ("Enrichir tout") propose un choix de source.
      // Droit d'opposition (Paramètres) : désactivé, l'import reste hors-ligne.
      final bool autoEnrich = await AutoEnrichPreference.isEnabled();
      if (renamedTracks.isNotEmpty && autoEnrich) {
        final Future<LibraryEnrichmentResult?> pass = session.start(
          automatic: true,
          only: {for (final ScannedTrack track in renamedTracks) track.id},
          queue: true,
        );
        unawaited(_reportImportEnrichment(pass, renamedTracks.length));
      }

      if (!mounted) return;
      final String summary = [
        countOf(imported, 'titre importé'),
        if (alreadyInLibrary > 0) '$alreadyInLibrary déjà dans la bibliothèque',
        if (restored > 0) countOf(restored, 'restauré'),
        if (keptHidden > 0) '${countOf(keptHidden, 'laissé')} en liste noire',
        if (renamedTracks.isNotEmpty && !autoEnrich) 'enrichissement automatique désactivé',
        if (tooShort > 0) '${countOf(tooShort, 'ignoré')} (durée trop courte ou fichier illisible)',
        if (failed > 0) '${countOf(failed, 'échec')} (détail dans Paramètres → Journal des erreurs)',
      ].join(', ');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(summary)));
    } catch (error, stack) {
      recordError('Import', error, stack);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Import impossible, réessaie.')));
      }
    } finally {
      // Copies intermédiaires du sélecteur de fichiers (cache Android) :
      // inutiles une fois les fichiers copiés dans le dossier de l'app.
      try {
        await clearPickedFileCache();
      } finally {
        if (mounted) {
          _statusMessage.value = '';
          setState(() => _busy = false);
        }
      }
    }
  }

  /// Bilan de l'enrichissement parti après un import, s'il reste quelqu'un pour
  /// le lire. Une panne de réseau a déjà son message.
  Future<void> _reportImportEnrichment(Future<LibraryEnrichmentResult?> pass, int renamed) async {
    final LibraryEnrichmentResult? result = await pass;
    if (!mounted || result == null || result.stoppedForNetwork) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('${countOf(result.enriched, 'titre enrichi')} sur $renamed.')));
  }

  void _openMetadataEditor(Track track) {
    showDialog<void>(context: context, builder: (context) => MetadataEditorModal(track: track));
  }

  /// Choix de la source pour un enrichissement global (Section 2.1) —
  /// affiché une fois par lancement d'"Enrichir tout" ou post-import, jamais
  /// pour un enrichissement individuel (voir MetadataEditorModal pour le
  /// choix de source par morceau). `null` si l'utilisateur annule.
  Future<EnrichmentSource?> _pickEnrichmentSource() => showEnrichmentSourceDialog(context);

  TrackEnricher _enricherFor(EnrichmentSource source) => switch (source) {
        EnrichmentSource.itunes => ref.read(trackAutoEnricherProvider),
        EnrichmentSource.musicBrainz => ref.read(musicBrainzAutoEnricherProvider),
      };

  /// Scanner de nettoyage des artistes (Feuille de route Vibe v5) : fusionne
  /// les variantes de casse d'un même nom ("DAFT PUNK"/"daft punk") sous une
  /// unique entité en Title Case.
  Future<void> _mergeArtists() async {
    final int mergedGroups = await ref.read(trackRepositoryProvider).mergeDuplicateCaseArtists();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          mergedGroups == 0 ? 'Aucun artiste en double.' : '${countOf(mergedGroups, 'artiste fusionné')}.',
        ),
      ),
    );
  }

  /// Enrichissement individuel (bouton rapide sur un morceau) — toujours
  /// iTunes : pas de sélection de source pour ce cas précis (voir Section
  /// 2.1, réservée à "Enrichir tout"/post-import), le choix par morceau se
  /// fait plutôt dans MetadataEditorModal (Section 2.3).
  ///
  /// Morceau "À renommer" (recette QA, choix 2-A) : son Titre/Artiste sont
  /// trop ambigus pour une recherche automatique (circuit-breaker
  /// `requiresReview`, qui répondait aussitôt "Aucune correspondance
  /// trouvée") — ouvre plutôt la recherche manuelle iTunes/MusicBrainz de
  /// l'éditeur, pré-remplie avec le nom du fichier audio.
  Future<void> _enrichSingle(Track track) async {
    if (!mounted) return;
    if (libraryCategoryOf(track) == LibraryCategory.toRename) {
      await showDialog<void>(
        context: context,
        builder: (context) => MetadataEditorModal(
          track: track,
          initialSearchQuery: searchQueryFromFilePath(track.filePath, fallbackTitle: track.title),
        ),
      );
      return;
    }

    final bool? found = await ref
        .read(trackAutoEnricherProvider)
        .enrichTrackNow(trackId: track.id, title: track.title, artists: track.artists);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(switch (found) {
      true => const SnackBar(content: Text('Pochette et genres mis à jour')),
      false => const SnackBar(content: Text('Aucune correspondance trouvée')),
      null => SnackBar(
          content: const Text('Pas de réponse du catalogue en ligne.'),
          action: SnackBarAction(label: 'Réessayer', onPressed: () => _enrichSingle(track)),
          // Avec une action, il resterait sinon jusqu'à ce qu'on le balaie.
          persist: false,
        ),
    });
  }

  /// Enrichit tous les morceaux de la catégorie "À enrichir" (hors échecs
  /// auto déjà épuisés, voir [trackNeedsEnrichment]) avec la source choisie. La
  /// passe est celle de [LibraryEnrichmentSession] : elle continue si l'écran est
  /// quitté.
  Future<void> _enrichLibrary() async {
    final TrackRepository repository = ref.read(trackRepositoryProvider);
    final LibraryEnrichmentSession session = ref.read(libraryEnrichmentSessionProvider.notifier);
    final RemoteCoverLocalizer localizer = ref.read(remoteCoverLocalizerProvider);
    final bool nothingToDo = (await repository.fetchAllTracks()).where(trackNeedsEnrichment).isEmpty;
    if (!mounted) return;
    if (nothingToDo) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rien à enrichir.')));
      return;
    }

    final EnrichmentSource? source = await _pickEnrichmentSource();
    if (source == null || !mounted) return;
    final LibraryEnrichmentResult? result = await session.start(enricher: _enricherFor(source), queue: true);
    if (result == null) return;

    // Pochettes http(s) fraîchement écrites : rapatriées tout de suite plutôt
    // que d'attendre l'anti-rebond du déclencheur automatique (3 s). Le
    // localiseur garde son garde-fou RGPD et ne lève jamais d'exception.
    unawaited(localizer.localizePending());

    if (!mounted || result.stoppedForNetwork) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${countOf(result.enriched, 'titre enrichi')} sur ${result.targets}.')),
    );
    await _proposeMergeArtists();
  }

  /// Proposée une fois l'enrichissement global terminé (voir "Recadrage du
  /// Workflow d'Enrichissement", 1.C) : l'enrichissement révèle souvent de
  /// nouveaux doublons de casse (ex. "DAFT PUNK" venu d'un tag ID3 vs "Daft
  /// Punk" déjà normalisé) — proposer la fusion tout de suite plutôt que de
  /// laisser l'utilisateur redécouvrir le bouton dédié.
  Future<void> _proposeMergeArtists() async {
    if (!mounted) return;
    final bool? proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        // Grand texte sur petit écran : le texte défile au lieu de déborder.
        scrollable: true,
        title: const Text('Fusionner les artistes en double ?'),
        content: const Text(
          'L\'enrichissement peut avoir révélé des variantes de casse du même artiste (ex. "DAFT PUNK" / "Daft Punk").',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Plus tard')),
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Fusionner')),
        ],
      ),
    );
    if (proceed == true) await _mergeArtists();
  }

  @override
  Widget build(BuildContext context) {
    // Écran déjà monté quand la demande arrive.
    ref.listen<bool>(enrichAllRequestProvider, (previous, requested) {
      if (requested) _runRequestedEnrichment();
    });
    ref.listen<bool>(
      libraryEnrichmentSessionProvider.select((session) => !session.running && session.stoppedForNetwork),
      (previous, stopped) {
        if (!stopped) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Enrichissement arrêté : pas de connexion.')));
      },
    );
    final bool enriching = ref.watch(libraryEnrichmentSessionProvider.select((session) => session.running));
    final int total = ref.watch(libraryTracksProvider.select((tracks) => tracks.value?.length ?? 0));
    final List<DuplicateTrackGroup> duplicateGroups = ref.watch(duplicateTrackGroupsProvider).value ?? const [];
    final LibraryFilterState filter = ref.watch(libraryFilterProvider);
    final LibrarySort sort = ref.watch(librarySortProvider);
    final (categories: categoryCounts, statuses: statusCounts) = ref.watch(libraryCountsProvider);
    // Sous-catégories de la catégorie sélectionnée qui ont au moins un
    // morceau — une puce à (0) n'apporterait rien.
    final List<EnrichmentProvenanceFilter> visibleProvenances = [
      for (final provenance in EnrichmentProvenanceFilter.values)
        if (provenance.category == filter.category && (statusCounts[provenance.matchingStatus] ?? 0) > 0) provenance,
    ];

    final bool searchable = total >= kSearchFieldMinTracks;
    final bool searching = searchable && ref.watch(librarySearchQueryProvider).trim().isNotEmpty;
    final AsyncValue<List<Track>> tracks = ref.watch(libraryShownTracksProvider);
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return PopScope(
      // Ergonomie navigation Android (2.B) : un filtre actif est un état de
      // la page, pas une vraie route/modale — le bouton Retour doit d'abord
      // l'effacer avant de vraiment quitter cette page.
      canPop: !filter.isActive,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        ref.read(libraryFilterProvider.notifier).clear();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Bibliothèque'),
          actions: [
            PopupMenuButton<LibrarySort>(
              icon: const Icon(Icons.sort),
              tooltip: 'Trier',
              initialValue: sort,
              onSelected: (value) => ref.read(librarySortProvider.notifier).setSort(value),
              itemBuilder: (context) =>
                  LibrarySort.values.map((value) => PopupMenuItem(value: value, child: Text(value.label))).toList(),
            ),
            IconButton(
              icon: const Icon(Icons.auto_awesome_outlined),
              tooltip: 'Enrichir les titres « À enrichir »',
              onPressed: _busy || enriching ? null : _enrichLibrary,
            ),
          ],
        ),
        body: Column(
          children: [
            // Une seule barre d'avancement : l'import, sinon l'enrichissement, sinon
            // le nouveau scan des métadonnées après une mise à jour.
            if (_busy)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Column(
                  children: [
                    const LinearProgressIndicator(),
                    const SizedBox(height: 4),
                    ValueListenableBuilder<String>(
                      valueListenable: _statusMessage,
                      builder: (context, message, _) => Text(message, style: Theme.of(context).textTheme.bodySmall),
                    ),
                  ],
                ),
              )
            else if (enriching)
              const _EnrichmentProgress()
            else
              const LibraryRescanBanner(),
            // Tout le reste défile : avec le clavier ou un grand texte, des blocs
            // fixes ne laisseraient plus de place aux titres.
            Expanded(
              child: FastScrollbar(
                controller: _scrollController,
                child: CustomScrollView(
                  controller: _scrollController,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    // Zone d'importation : import des fichiers + fusion des artistes
                    // (déplacée depuis les Réglages) — les doublons d'artistes
                    // apparaissent justement après un import. Repliée pendant une
                    // recherche, sans retirer le sliver : le champ garde le clavier.
                    SliverToBoxAdapter(child: searching ? null : _importButtons()),
                    SliverToBoxAdapter(
                      child: !searchable
                          ? null
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                              child: ListSearchField(
                                controller: _searchController,
                                results: _scrollController,
                                hintText: 'Titre, artiste ou album',
                                onChanged: (value) => ref.read(librarySearchQueryProvider.notifier).set(value),
                              ),
                            ),
                    ),
                    if (total > 0 || duplicateGroups.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: _ChipRow(
                            selected: filter.category?.index,
                            children: [
                              // Les 3 catégories principales, mutuellement
                              // exclusives (voir libraryCategoryOf) — toujours
                              // affichées, même à (0), pour que la structure de la
                              // bibliothèque reste lisible d'un coup d'œil.
                              for (final category in LibraryCategory.values)
                                FilterChip(
                                  label: Text('${category.label} (${categoryCounts[category]})'),
                                  avatar: Icon(category.icon, size: 18, color: category.iconColor(scheme)),
                                  // La coche recouvrirait l'icône.
                                  showCheckmark: false,
                                  selected: filter.category == category,
                                  onSelected: (_) => ref.read(libraryFilterProvider.notifier).toggleCategory(category),
                                ),
                              // Alerte doublons stricts (Titre + Artiste identiques) —
                              // navigue vers un écran dédié plutôt qu'un filtre en
                              // place : chaque groupe se corrige avec l'éditeur de
                              // métadonnées, pas avec un simple filtrage de la liste.
                              if (duplicateGroups.isNotEmpty)
                                ActionChip(
                                  label: Text('Doublons détectés (${duplicateGroups.length})'),
                                  avatar: Icon(Icons.content_copy_outlined, size: 18, color: scheme.error),
                                  onPressed: () => context.push('/space/library/duplicates'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    // Sous-catégories de provenance (QUI/COMMENT un morceau a été
                    // enrichi), affichées seulement sous la catégorie sélectionnée
                    // qui les contient — plusieurs cumulables (OU logique).
                    if (visibleProvenances.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: _ChipRow(
                            indent: 28,
                            children: [
                              for (final provenance in visibleProvenances)
                                FilterChip(
                                  label: Text('${provenance.label} (${statusCounts[provenance.matchingStatus]})'),
                                  selected: filter.provenances.contains(provenance),
                                  onSelected: (_) =>
                                      ref.read(libraryFilterProvider.notifier).toggleProvenance(provenance),
                                ),
                            ],
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: Divider(height: 1)),
                    tracks.when(
                      data: (data) => data.isEmpty
                          ? _message(
                              searching
                                  ? const StateMessage(
                                      icon: Icons.search_off,
                                      message: 'Aucun titre ne correspond à cette recherche.',
                                    )
                                  : filter.isActive
                                      ? const StateMessage(icon: Icons.filter_alt_off, message: 'Aucun titre ici.')
                                      : const StateMessage(
                                          icon: Icons.library_music_outlined,
                                          title: 'Ta bibliothèque est vide',
                                          message: 'Importe des fichiers audio pour les écouter ici.',
                                        ),
                            )
                          : SliverFixedExtentList.builder(
                              itemCount: data.length,
                              itemExtent: TrackRow.extentOf(context),
                              itemBuilder: (context, index) => _trackRow(data[index]),
                            ),
                      loading: () => const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (_, __) => _message(StateMessage.error(
                        'Ta bibliothèque n\'a pas pu être lue.',
                        onRetry: () => ref.invalidate(libraryTracksProvider),
                      )),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: const MiniPlayer(),
      ),
    );
  }

  // Pas de SliverFillRemaining : il mesure son contenu, ce qu'un message qui défile
  // ne permet pas.
  Widget _message(StateMessage message) => SliverToBoxAdapter(child: message);

  Widget _importButtons() {
    const ButtonStyle tight = ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)));
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Côte à côte tant que les deux libellés tiennent en entier, sinon l'un sous l'autre.
          OverflowBar(
            alignment: MainAxisAlignment.center,
            overflowAlignment: OverflowBarAlignment.center,
            spacing: 8,
            overflowSpacing: 8,
            children: [
              FilledButton.icon(
                style: tight,
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('Importer des MP3'),
                onPressed: _busy ? null : _importFiles,
              ),
              OutlinedButton.icon(
                style: tight,
                icon: const Icon(Icons.people_outline),
                label: const Text('Fusionner des artistes'),
                onPressed: _busy ? null : () => context.push('/space/library/artist-fusion'),
              ),
            ],
          ),
          // iOS : second canal d'import, propre à l'iPhone — les titres
          // déposés dans Fichiers > Sur mon iPhone > Vibe (ou via le
          // Finder) sont indexés automatiquement au lancement et au retour
          // dans l'app ; ce bouton force une synchronisation immédiate.
          if (AppPlatform.isIOS) _DocumentsSyncSection(enabled: !_busy),
        ],
      ),
    );
  }

  Widget _trackRow(Track track) {
    final LibraryCategory category = libraryCategoryOf(track);
    final bool toRename = category == LibraryCategory.toRename;
    // Rien à faire sur un titre déjà enrichi : l'action passe dans l'appui long.
    final bool done = category == LibraryCategory.done;
    final int minutes = track.durationSeconds ~/ 60;
    final int seconds = track.durationSeconds % 60;
    return TrackRow.track(
      track,
      key: ValueKey(track.id),
      coverOverlay: toRename ? const Icon(Icons.warning_amber_outlined) : null,
      note: toRename ? 'à renommer' : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$minutes:${seconds.toString().padLeft(2, '0')}'),
          // Place gardée sans le bouton : les durées restent alignées.
          if (done)
            const SizedBox(width: kMinInteractiveDimension)
          else
            IconButton(
              icon: const Icon(Icons.auto_awesome_outlined, size: 20),
              tooltip: 'Enrichir (pochette et infos)',
              onPressed: () => _enrichSingle(track),
            ),
        ],
      ),
      // À tout moment, pas seulement pour les morceaux "À renommer" : un
      // titre déjà enrichi doit pouvoir être ré-enrichi ou renommé.
      onTap: () => _openMetadataEditor(track),
      onLongPress: () => TrackActionsSheet.show(
        context,
        track,
        showChangeCategory: true,
        onEnrichAgain: done ? () => _enrichSingle(track) : null,
      ),
    );
  }
}

/// Des puces sur une seule ligne, qui défile jusqu'aux bords de l'écran ; celle
/// de rang [selected] est amenée en vue.
class _ChipRow extends StatefulWidget {
  const _ChipRow({required this.children, this.selected, this.indent = 12});

  final List<Widget> children;
  final int? selected;
  final double indent;

  @override
  State<_ChipRow> createState() => _ChipRowState();
}

class _ChipRowState extends State<_ChipRow> {
  final ScrollController _controller = ScrollController();
  final Map<int, GlobalKey> _keys = {};

  @override
  void initState() {
    super.initState();
    _showSelected();
  }

  @override
  void didUpdateWidget(_ChipRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) _showSelected();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showSelected() {
    final int? selected = widget.selected;
    if (selected == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final RenderObject? chip = _keys[selected]?.currentContext?.findRenderObject();
      if (!mounted || chip == null) return;
      // La ligne seule : `Scrollable.ensureVisible` ferait aussi bouger la page.
      // Le début en dernier, pour une puce plus large que l'écran.
      for (final ScrollPositionAlignmentPolicy policy in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      ]) {
        _controller.position.ensureVisible(chip, alignmentPolicy: policy);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: EdgeInsets.only(left: widget.indent, right: 12),
      child: Row(
        spacing: 8,
        children: [
          for (final (int i, Widget chip) in widget.children.indexed)
            KeyedSubtree(key: _keys.putIfAbsent(i, GlobalKey.new), child: chip),
        ],
      ),
    );
  }
}

/// iOS uniquement : synchronisation du dossier Documents de l'app (voir
/// DocumentsLibrarySync) — rappel de l'emplacement où déposer ses morceaux,
/// bouton d'actualisation immédiate et progression pendant l'indexation
/// (qu'elle ait été lancée ici ou automatiquement au retour dans l'app).
class _DocumentsSyncSection extends ConsumerWidget {
  const _DocumentsSyncSection({required this.enabled});

  final bool enabled;

  Future<void> _sync(BuildContext context, WidgetRef ref) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final DocumentsSyncResult? result = await ref.read(documentsSyncControllerProvider.notifier).sync();
    if (result == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.added == 0
              ? 'Aucun nouveau titre dans Fichiers › Sur mon iPhone › Vibe.'
              : [
                  '${countOf(result.added, 'titre ajouté')} depuis Fichiers',
                  if (result.unreadable > 0) countOf(result.unreadable, 'illisible'),
                  if (result.skippedIncompleteDownloads > 0)
                    countOf(result.skippedIncompleteDownloads, 'téléchargement incomplet ignoré'),
                ].join(', '),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DocumentsSyncState sync = ref.watch(documentsSyncControllerProvider);
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Actualiser depuis l\'app Fichiers'),
            onPressed: enabled && !sync.isRunning ? () => _sync(context, ref) : null,
          ),
          const SizedBox(height: 4),
          if (sync.isRunning) ...[
            LinearProgressIndicator(value: sync.total > 0 ? sync.processed / sync.total : null),
            const SizedBox(height: 4),
            Text(
              sync.total > 0
                  ? 'Indexation depuis Fichiers ${sync.processed} / ${sync.total}...'
                  : 'Recherche de nouveaux titres dans Fichiers...',
              style: textTheme.bodySmall,
            ),
          ] else
            Text(
              'Astuce : dépose tes titres (MP3, M4A, FLAC, AAC) dans Fichiers › Sur mon iPhone › Vibe, '
              'ou depuis le Finder de ton Mac — ils apparaissent ici automatiquement.',
              style: textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// La passe d'enrichissement en cours, où qu'elle ait été lancée, avec de quoi
/// l'arrêter.
class _EnrichmentProgress extends ConsumerWidget {
  const _EnrichmentProgress();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LibraryEnrichmentState pass = ref.watch(libraryEnrichmentSessionProvider);
    // Les titres sans réponse sont redemandés : le compte repart, sur moins de titres.
    final String step = pass.pass > 1 ? 'Nouvel essai' : 'Enrichissement';
    final String message = pass.stopRequested
        ? 'Arrêt après ce titre...'
        : pass.total == 0
            ? 'Enrichissement...'
            : '$step ${(pass.done + 1).clamp(0, pass.total)} / ${pass.total}...';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Column(
        children: [
          const LinearProgressIndicator(),
          Row(
            children: [
              Expanded(child: Text(message, style: Theme.of(context).textTheme.bodySmall)),
              TextButton(
                onPressed: pass.stopRequested ? null : ref.read(libraryEnrichmentSessionProvider.notifier).stop,
                child: const Text('Arrêter'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
