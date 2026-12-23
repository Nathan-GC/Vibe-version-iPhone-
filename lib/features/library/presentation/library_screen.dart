import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/identity/track_search.dart';
import '../../../core/platform/app_platform.dart';
import '../../../core/shared/permission_retry.dart';
import '../../../core/shared/widgets/blacklisted_import_dialog.dart';
import '../../../core/shared/widgets/enrichment_source_dialog.dart';
import '../../../core/shared/widgets/fast_scrollbar.dart';
import '../../../core/shared/widgets/library_category_picker.dart';
import '../../../core/shared/widgets/list_search_field.dart';
import '../../../core/shared/widgets/mini_player.dart';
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
  bool _busy = false;
  String? _statusMessage;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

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
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Lance « Enrichir tout » si une demande one-shot est en attente ; la
  /// consommation la remet à zéro, impossible de la rejouer.
  void _runRequestedEnrichment() {
    if (!mounted || _busy) return;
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
    setState(() {
      _busy = true;
      _statusMessage = 'Import 0 / ${picked.length}...';
    });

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
      String? lastError;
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
          } catch (error) {
            // Distingué de "trop court" : un import qui échoue (stockage,
            // permission, fichier corrompu...) doit rester visible plutôt que
            // de se fondre dans les morceaux légitimement ignorés — c'est
            // justement ce qui rendait un vrai problème indétectable depuis
            // l'app installée sur téléphone.
            failed++;
            lastError = error.toString();
          }
        } else {
          failed++;
        }

        if (mounted) {
          setState(() => _statusMessage = 'Import ${i + 1} / ${picked.length}...');
        }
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
        } catch (error) {
          failed++;
          lastError = error.toString();
        }
      }

      // Import manuel : enrichissement automatique des morceaux renommés via
      // iTunes exclusivement, sans aucune question posée à l'utilisateur —
      // même principe que le premier scan (voir "Recadrage du Workflow
      // d'Enrichissement"). Seul le bouton étoile ✨ ("Enrichir tout")
      // propose un choix de source.
      // Droit d'opposition (Paramètres) : désactivé, l'import reste hors-ligne.
      int enriched = 0;
      final bool autoEnrich = await AutoEnrichPreference.isEnabled();
      if (renamedTracks.isNotEmpty && mounted && autoEnrich) {
        final TrackEnricher enricher = ref.read(trackAutoEnricherProvider);
        for (int i = 0; i < renamedTracks.length; i++) {
          if (mounted) {
            setState(() => _statusMessage = 'Enrichissement ${i + 1} / ${renamedTracks.length}...');
          }
          final ScannedTrack track = renamedTracks[i];
          final bool ok = await enricher.enrichTrack(
            trackId: track.id,
            title: track.title,
            artists: track.artists,
          );
          if (ok) enriched++;
        }
      }

      if (!mounted) return;
      final String summary = [
        '$imported importé(s)',
        if (alreadyInLibrary > 0) '$alreadyInLibrary déjà dans la bibliothèque',
        if (restored > 0) '$restored restauré(s)',
        if (keptHidden > 0) '$keptHidden laissé(s) en liste noire',
        if (renamedTracks.isNotEmpty)
          autoEnrich ? '$enriched/${renamedTracks.length} renommé(s) enrichi(s)' : 'enrichissement auto désactivé',
        if (tooShort > 0) '$tooShort trop court(s) ou illisible(s)',
        if (failed > 0) '$failed échec(s)${lastError == null ? '' : ' : $lastError'}',
      ].join(', ');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(summary)));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Import impossible : $error')));
      }
    } finally {
      // Copies intermédiaires du sélecteur de fichiers (cache Android) :
      // inutiles une fois les fichiers copiés dans le dossier de l'app.
      await clearPickedFileCache();
      if (mounted) {
        setState(() {
          _busy = false;
          _statusMessage = null;
        });
      }
    }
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
          mergedGroups == 0 ? 'Aucun doublon de casse trouvé.' : '$mergedGroups artiste(s) fusionné(s).',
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

    final TrackEnricher enricher = ref.read(trackAutoEnricherProvider);
    bool found = false;
    for (int attempt = 1; attempt <= _maxEnrichmentPasses && !found; attempt++) {
      // Non destructif (voir TrackRepository.enrichFromOnlineMetadata) : sûr à relancer.
      found = await enricher.enrichTrack(trackId: track.id, title: track.title, artists: track.artists);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(found ? 'Pochette et genres mis à jour' : 'Aucune correspondance trouvée')),
    );
  }

  /// Passes d'"Enrichir tout" ([LibraryEnrichmentRunner]) et tentatives du
  /// bouton ✨ individuel ([_enrichSingle]).
  static const int _maxEnrichmentPasses = 3;

  /// Enrichit tous les morceaux de la catégorie "À enrichir" (hors échecs
  /// auto déjà épuisés, voir [trackNeedsEnrichment]) — boucle de passes et
  /// synchronisation avec la base dans [LibraryEnrichmentRunner].
  /// L'espacement des requêtes iTunes est géré côté [MetadataApiClient]
  /// (throttle + reprise sur blocage de débit), pas ici.
  Future<void> _enrichLibrary() async {
    final TrackRepository repository = ref.read(trackRepositoryProvider);
    final bool nothingToDo = (await repository.fetchAllTracks()).where(trackNeedsEnrichment).isEmpty;
    if (nothingToDo) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rien à enrichir.')));
      }
      return;
    }

    final EnrichmentSource? source = await _pickEnrichmentSource();
    if (source == null || !mounted) return;
    final LibraryEnrichmentRunner runner = LibraryEnrichmentRunner(
      repository: repository,
      enricher: _enricherFor(source),
      maxPasses: _maxEnrichmentPasses,
    );

    setState(() => _busy = true);

    final LibraryEnrichmentResult result = await runner.run(
      onProgress: (pass, index, passSize) {
        if (mounted) {
          setState(() => _statusMessage = 'Enrichissement (passe $pass/${runner.maxPasses}) $index / $passSize...');
        }
      },
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${result.enriched} / ${result.targets} morceau(x) enrichi(s)')),
    );
    setState(() {
      _busy = false;
      _statusMessage = null;
    });

    // Pochettes http(s) fraîchement écrites : rapatriées tout de suite plutôt
    // que d'attendre l'anti-rebond du déclencheur automatique (3 s). Le
    // localiseur garde son garde-fou RGPD et ne lève jamais d'exception.
    unawaited(ref.read(remoteCoverLocalizerProvider).localizePending());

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
    final AsyncValue<List<Track>> allTracks = ref.watch(libraryTracksProvider);
    final List<DuplicateTrackGroup> duplicateGroups = ref.watch(duplicateTrackGroupsProvider).value ?? const [];
    final LibraryFilterState filter = ref.watch(libraryFilterProvider);
    final LibrarySort sort = ref.watch(librarySortProvider);
    final List<Track> allTracksData = allTracks.value ?? const [];

    final Map<LibraryCategory, int> categoryCounts = {for (final category in LibraryCategory.values) category: 0};
    final Map<EnrichmentStatus, int> statusCounts = {};
    for (final track in allTracksData) {
      categoryCounts.update(libraryCategoryOf(track), (count) => count + 1);
      statusCounts.update(track.enrichmentStatus, (count) => count + 1, ifAbsent: () => 1);
    }
    // Sous-catégories de la catégorie sélectionnée qui ont au moins un
    // morceau — une puce à (0) n'apporterait rien.
    final List<EnrichmentProvenanceFilter> visibleProvenances = [
      for (final provenance in EnrichmentProvenanceFilter.values)
        if (provenance.category == filter.category && (statusCounts[provenance.matchingStatus] ?? 0) > 0) provenance,
    ];

    final bool searchable = allTracksData.length >= kSearchFieldMinTracks;
    final String query = searchable ? _query : '';
    final bool searching = query.trim().isNotEmpty;
    // La recherche et le filtre se combinent.
    final AsyncValue<List<Track>> tracks = allTracks.whenData(
      (data) => sortLibraryTracks(
        filterLibraryTracks(data, filter)
            .where((t) => trackMatchesSearch(title: t.title, artists: t.artists, album: t.album, query: query))
            .toList(),
        sort,
      ),
    );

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
              onPressed: _busy ? null : _enrichLibrary,
            ),
          ],
        ),
        body: Column(
          children: [
            // Nouveau scan des métadonnées après une mise à jour (invisible hors passe).
            const LibraryRescanBanner(),
            if (_busy)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Column(
                  children: [
                    const LinearProgressIndicator(),
                    const SizedBox(height: 4),
                    Text(_statusMessage ?? '', style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              ),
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
                                onChanged: (value) => setState(() => _query = value),
                              ),
                            ),
                    ),
                    if (allTracksData.isNotEmpty || duplicateGroups.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                // Les 3 catégories principales, mutuellement
                                // exclusives (voir libraryCategoryOf) — toujours
                                // affichées, même à (0), pour que la structure de la
                                // bibliothèque reste lisible d'un coup d'œil.
                                for (final category in LibraryCategory.values)
                                  FilterChip(
                                    label: Text('${category.label} (${categoryCounts[category]})'),
                                    avatar: Icon(category.icon, size: 18, color: category.iconColor),
                                    selected: filter.category == category,
                                    onSelected: (_) =>
                                        ref.read(libraryFilterProvider.notifier).toggleCategory(category),
                                  ),
                                // Alerte doublons stricts (Titre + Artiste identiques) —
                                // navigue vers un écran dédié plutôt qu'un filtre en
                                // place : chaque groupe se corrige avec l'éditeur de
                                // métadonnées, pas avec un simple filtrage de la liste.
                                if (duplicateGroups.isNotEmpty)
                                  ActionChip(
                                    label: Text('Doublons détectés (${duplicateGroups.length})'),
                                    avatar: const Icon(Icons.content_copy_outlined, size: 18, color: Colors.redAccent),
                                    onPressed: () => context.push('/space/library/duplicates'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    // Sous-catégories de provenance (QUI/COMMENT un morceau a été
                    // enrichi), affichées seulement sous la catégorie sélectionnée
                    // qui les contient — plusieurs cumulables (OU logique).
                    if (visibleProvenances.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(28, 0, 12, 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                for (final provenance in visibleProvenances)
                                  FilterChip(
                                    label: Text('${provenance.label} (${statusCounts[provenance.matchingStatus]})'),
                                    visualDensity: VisualDensity.compact,
                                    selected: filter.provenances.contains(provenance),
                                    onSelected: (_) =>
                                        ref.read(libraryFilterProvider.notifier).toggleProvenance(provenance),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const SliverToBoxAdapter(child: Divider(height: 1)),
                    tracks.when(
                      data: (data) => data.isEmpty
                          ? _message(searching
                              ? 'Aucun titre ne correspond à cette recherche.'
                              : filter.isActive
                                  ? 'Aucun morceau dans ce filtre.'
                                  : 'Aucun morceau — importe des MP3.')
                          : SliverFixedExtentList.builder(
                              itemCount: data.length,
                              itemExtent: TrackRow.extentOf(context),
                              itemBuilder: (context, index) => _trackRow(data[index]),
                            ),
                      loading: () => const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                      error: (error, _) => _message('Erreur : $error'),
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

  Widget _message(String text) => SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: Padding(padding: const EdgeInsets.all(16), child: Text(text, textAlign: TextAlign.center)),
        ),
      );

  Widget _importButtons() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.upload_file_outlined),
            label: const Text('Importer des MP3'),
            onPressed: _busy ? null : _importFiles,
          ),
          // iOS : second canal d'import, propre à l'iPhone — les morceaux
          // déposés dans Fichiers > Sur mon iPhone > Vibe (ou via le
          // Finder) sont indexés automatiquement au lancement et au retour
          // dans l'app ; ce bouton force une synchronisation immédiate.
          if (AppPlatform.isIOS) _DocumentsSyncSection(enabled: !_busy),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.people_outline),
            label: const Text('Fusionner des artistes'),
            onPressed: _busy ? null : () => context.push('/space/library/artist-fusion'),
          ),
        ],
      ),
    );
  }

  Widget _trackRow(Track track) {
    final bool toRename = libraryCategoryOf(track) == LibraryCategory.toRename;
    final int minutes = track.durationSeconds ~/ 60;
    final int seconds = track.durationSeconds % 60;
    return TrackRow.track(
      track,
      key: ValueKey(track.id),
      coverOverlay: toRename ? const Icon(Icons.warning_amber_outlined, color: Colors.amber) : null,
      note: toRename ? 'à renommer' : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$minutes:${seconds.toString().padLeft(2, '0')}'),
          IconButton(
            icon: const Icon(Icons.auto_awesome_outlined, size: 20),
            tooltip: 'Enrichir (pochette HD + genres)',
            onPressed: () => _enrichSingle(track),
          ),
        ],
      ),
      // À tout moment, pas seulement pour les morceaux "À renommer" : un
      // titre déjà enrichi doit pouvoir être ré-enrichi ou renommé.
      onTap: () => _openMetadataEditor(track),
      onLongPress: () => TrackActionsSheet.show(context, track, showChangeCategory: true),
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
              ? 'Aucun nouveau morceau dans Fichiers › Sur mon iPhone › Vibe.'
              : [
                  '${result.added} morceau(x) ajouté(s) depuis Fichiers',
                  if (result.enriched > 0) '${result.enriched} enrichi(s)',
                  if (result.skippedIncompleteDownloads > 0)
                    '${result.skippedIncompleteDownloads} téléchargement(s) incomplet(s) ignoré(s)',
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
                  : 'Recherche de nouveaux morceaux dans Fichiers...',
              style: textTheme.bodySmall,
            ),
          ] else
            Text(
              'Astuce : dépose tes morceaux (MP3, M4A, FLAC, AAC) dans Fichiers › Sur mon iPhone › Vibe, '
              'ou depuis le Finder de ton Mac — ils apparaissent ici automatiquement.',
              style: textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}
