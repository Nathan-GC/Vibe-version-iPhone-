import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/media/pick_photo.dart';
import '../../../core/networking/metadata_api_client/online_track_result.dart';
import '../../../core/shared/widgets/choice_segments.dart';
import '../../../core/shared/widgets/preview_button.dart';
import '../../../core/shared/widgets/track_cover.dart';
import '../../../core/shared/widgets/track_row.dart';
import '../../../core/storage/cover_art/remote_cover_localizer.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_enricher.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/storage/filename_sanitizer/filename_sanitizer.dart';
import '../../settings/data/auto_enrich_preference.dart';
import '../data/library_providers.dart';

/// Terme de recherche par défaut tiré du nom du fichier audio, pour un
/// morceau "À renommer" (Titre/Artiste trop ambigus pour une recherche
/// automatique). Un fichier importé est stocké sous `{artiste}-{titre}`
/// (StorageManagerService.importAudioFile) : on retire le préfixe
/// `Unknown-` d'un artiste non déduit et le suffixe ` (2)` d'anti-collision,
/// et on remplace `_`/`-` par des espaces (texte libre pour iTunes/MusicBrainz).
/// Repli sur [fallbackTitle] (titre existant) si le nom n'apporte rien.
String searchQueryFromFilePath(String filePath, {required String fallbackTitle}) {
  final String query = p
      .basenameWithoutExtension(filePath)
      .replaceFirst(RegExp(r'\s\(\d+\)$'), '')
      .replaceFirst(RegExp(r'^unknown-', caseSensitive: false), '')
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return query.isEmpty ? fallbackTitle.trim() : query;
}

/// Éditeur manuel de métadonnées — accessible à tout moment sur n'importe
/// quel morceau ("À renommer" ou déjà enrichi, ré-enrichissement ou
/// simple correction), pas seulement au premier import. Deux façons de
/// renseigner les champs :
///   1. Recherche API : deux champs Artiste/Titre dédiés à la recherche
///      (pré-remplis à l'ouverture depuis les tags actuels ou, à défaut, le
///      nom de fichier nettoyé), recherche auto-déclenchée après un debounce
///      ou via le bouton "Rechercher", tap sur un résultat pour appliquer sa
///      fiche complète aux champs manuels ci-dessous.
///   2. Saisie manuelle : Titre, Artiste, Album, Année, Genre et Pochette
///      sont tous directement éditables, sans passer par une suggestion —
///      des champs distincts de ceux de la recherche (voir 1.), jamais
///      synchronisés automatiquement dans l'autre sens.
/// Toujours persisté immédiatement dans Drift via `TrackRepository.
/// updateMetadata` — jamais de brouillon local qui se perdrait.
class MetadataEditorModal extends ConsumerStatefulWidget {
  const MetadataEditorModal({super.key, required this.track, this.initialSearchQuery});

  final Track track;

  /// Terme de recherche imposé à l'ouverture (recherche lancée aussitôt), en
  /// texte libre dans le champ Titre de recherche, champ Artiste vide — voir
  /// [searchQueryFromFilePath] (bouton ✨ sur un morceau "À renommer").
  /// `null` : pré-remplissage habituel depuis Artiste/Titre actuels.
  final String? initialSearchQuery;

  @override
  ConsumerState<MetadataEditorModal> createState() => _MetadataEditorModalState();
}

class _MetadataEditorModalState extends ConsumerState<MetadataEditorModal> {
  late final TextEditingController _artistController;
  late final TextEditingController _titleController;
  late final TextEditingController _albumController;
  late final TextEditingController _yearController;
  late final TextEditingController _genreController;

  // Champs de recherche (Option 1), distincts des champs de saisie manuelle
  // ci-dessus : taper ici ne modifie jamais l'Artiste/Titre manuels tant que
  // l'utilisateur n'a pas explicitement tapé sur une suggestion.
  late final TextEditingController _searchArtistController;
  late final TextEditingController _searchTitleController;
  Timer? _searchDebounce;
  static const Duration _searchDebounceDelay = Duration(milliseconds: 500);

  bool _loadingSuggestions = true;
  // Faux tant qu'aucune recherche n'a été lancée (interrupteur « Enrichissement
  // automatique » sur OFF : rien ne part à l'ouverture, voir [initState]).
  bool _searched = false;
  List<OnlineTrackResult> _suggestions = const [];
  bool _fetchFailed = false;
  String? _selectedCoverArtUrl;
  // Vrai seulement si la pochette courante est une URL choisie dans les
  // suggestions pendant cette session (action explicite) : c'est la seule URL
  // http que l'éditeur affiche par le réseau, et la seule rapatriée à
  // l'enregistrement. Une URL venue de la base n'est jamais chargée ici.
  bool _coverChosenOnline = false;
  // Vrai si la pochette courante est une image choisie sur l'appareil : copiée
  // dans l'app à l'enregistrement seulement, « Annuler » ne doit rien changer.
  bool _coverPicked = false;
  bool _saving = false;
  bool _saveFailed = false;
  // Vrai après « Enregistrer » : un champ obligatoire vide le dit.
  bool _submitted = false;

  // Seule la dernière recherche s'affiche, la précédente est annulée.
  int _searchRun = 0;
  CancelToken? _searchCancel;
  EnrichmentSource _suggestionsSource = EnrichmentSource.itunes;

  // Valeurs à l'ouverture : seuls les champs changés depuis sont écrits, pour ne pas écraser
  // ce que « Enrichir tout » a rempli entre-temps.
  late final String _openedAlbum;
  late final String _openedYear;
  late final String _openedGenre;
  late final String? _openedCover;

  // Sélecteur de source (Section 2.3) — bascule laquelle des deux API
  // interroge les deux champs Artiste/Titre ci-dessus, sans changer le reste
  // du flux (affichage des résultats, application sur les champs manuels).
  EnrichmentSource _searchSource = EnrichmentSource.itunes;

  // Dernière suggestion appliquée (Section 1) — comparée à l'enregistrement
  // pour distinguer une "validation de match" d'une simple saisie manuelle,
  // voir [_resolveEnrichmentStatus]. `null` tant qu'aucune suggestion n'a été
  // tapée dans cette session d'édition.
  OnlineTrackResult? _lastAppliedSuggestion;
  EnrichmentSource? _appliedSuggestionSource;

  @override
  void initState() {
    super.initState();
    final String initialArtist = widget.track.artists.isNotEmpty ? widget.track.artists.first : '';
    _artistController = TextEditingController(text: initialArtist == 'Unknown' ? '' : initialArtist);
    _titleController = TextEditingController(text: widget.track.title);
    _albumController = TextEditingController(text: widget.track.album);
    _yearController = TextEditingController(text: widget.track.releaseYear > 0 ? '${widget.track.releaseYear}' : '');
    _genreController = TextEditingController(text: widget.track.tags.isNotEmpty ? widget.track.tags.first : '');
    _openedAlbum = _albumController.text.trim();
    _openedYear = _yearController.text.trim();
    _openedGenre = _genreController.text.trim();

    // Pré-remplissage : privilégie l'Artiste/Titre déjà connus (déjà tagués
    // ou en cours de ré-enrichissement) — le repli sur le nom de fichier
    // nettoyé ne sert plus qu'aux morceaux réellement ambigus ("À renommer",
    // artiste/titre encore vides à ce stade).
    String initialSearchArtist = _artistController.text.trim();
    String initialSearchTitle = _titleController.text.trim();
    if (widget.initialSearchQuery != null) {
      initialSearchArtist = '';
      initialSearchTitle = widget.initialSearchQuery!;
    } else if (initialSearchArtist.isEmpty && initialSearchTitle.isEmpty) {
      final SanitizedFilename cleaned = FilenameSanitizer().sanitizeFilename(p.basename(widget.track.filePath));
      initialSearchArtist = cleaned.artist == 'Unknown' ? '' : cleaned.artist;
      initialSearchTitle = cleaned.title;
    }
    _searchArtistController = TextEditingController(text: initialSearchArtist);
    _searchTitleController = TextEditingController(text: initialSearchTitle);

    _selectedCoverArtUrl = widget.track.coverArtPath.isEmpty ? null : widget.track.coverArtPath;
    _openedCover = _selectedCoverArtUrl;
    WidgetsBinding.instance.addPostFrameCallback((_) => _searchOnOpen());
  }

  /// Ouvrir l'éditeur n'est pas une demande de recherche : sans l'accord de
  /// l'interrupteur « Enrichissement automatique » (droit d'opposition), rien
  /// n'est envoyé à Apple/MusicBrainz et c'est un bouton qui lance la
  /// recherche. Exception : le bouton ✨ d'un morceau « À renommer » (terme
  /// imposé, [MetadataEditorModal.initialSearchQuery]) EST une demande explicite.
  Future<void> _searchOnOpen() async {
    final bool allowed = widget.initialSearchQuery != null || await AutoEnrichPreference.isEnabled();
    if (!mounted) return;
    if (allowed) {
      await _performSearch();
    } else {
      setState(() => _loadingSuggestions = false);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCancel?.cancel();
    _artistController.dispose();
    _titleController.dispose();
    _albumController.dispose();
    _yearController.dispose();
    _genreController.dispose();
    _searchArtistController.dispose();
    _searchTitleController.dispose();
    super.dispose();
  }

  /// Redéclenche la recherche après [_searchDebounceDelay] d'inactivité dans
  /// l'un ou l'autre champ — annule tout timer déjà en attente pour ne
  /// lancer qu'une requête par pause de saisie.
  void _onSearchFieldChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(_searchDebounceDelay, _performSearch);
  }

  /// Recherche iTunes (Option 1) à partir des deux champs Artiste/Titre
  /// dédiés — déclenchée par le debounce, le bouton "Rechercher", ou à
  /// l'ouverture de la modale.
  Future<void> _performSearch() async {
    _searchDebounce?.cancel();
    final String artist = _searchArtistController.text.trim();
    final String title = _searchTitleController.text.trim();
    final int run = ++_searchRun;
    final EnrichmentSource source = _searchSource;
    _searchCancel?.cancel();
    final CancelToken cancel = _searchCancel = CancelToken();

    setState(() {
      _searched = true;
      _loadingSuggestions = true;
      _fetchFailed = false;
    });

    List<OnlineTrackResult> results = const [];
    bool failed = false;
    if (artist.isNotEmpty || title.isNotEmpty) {
      try {
        results = switch (source) {
          EnrichmentSource.itunes => await ref
              .read(metadataApiClientProvider)
              .searchByArtistAndTitle(artist: artist, title: title, limit: 5, cancelToken: cancel),
          EnrichmentSource.musicBrainz =>
            await ref.read(musicBrainzClientProvider).searchRecordings(artist: artist, title: title),
        };
      } catch (error, stack) {
        // Pas de réseau, timeout, API indisponible... — la modale reste
        // utilisable en saisie manuelle, mais on distingue ce cas de "aucune
        // correspondance trouvée" pour permettre une nouvelle tentative.
        recordError('Catalogue', error, stack);
        failed = true;
      }
    }

    if (!mounted || run != _searchRun) return;
    setState(() {
      _suggestionsSource = source;
      _suggestions = results.take(5).toList();
      _loadingSuggestions = false;
      _fetchFailed = failed;
    });
  }

  void _applySuggestion(OnlineTrackResult suggestion) {
    setState(() {
      _artistController.text = suggestion.artist;
      _titleController.text = suggestion.title;
      _albumController.text = suggestion.album ?? '';
      // Sans année trouvée, celle du titre reste : un champ vidé l'effacerait.
      if (suggestion.releaseYear != null) _yearController.text = '${suggestion.releaseYear}';
      if (suggestion.genre != null) _genreController.text = suggestion.genre!;
      // Sans pochette trouvée, celle du titre (ou l'image choisie sur l'appareil) reste.
      if (suggestion.coverArtUrl != null || _coverChosenOnline) {
        _selectedCoverArtUrl = suggestion.coverArtUrl ?? _openedCover;
        _coverChosenOnline = suggestion.coverArtUrl != null;
        _coverPicked = false;
      }
      _lastAppliedSuggestion = suggestion;
      _appliedSuggestionSource = _suggestionsSource;
    });
  }

  /// Statut de provenance appliqué à l'enregistrement (Section 1) : si
  /// Artiste/Titre sont encore exactement ceux de la dernière suggestion
  /// tapée, l'utilisateur vient de "valider un match" (source de cette
  /// suggestion) ; toute retouche d'Artiste/Titre après coup repasse en
  /// édition manuelle pure, même si une suggestion avait été tapée avant.
  EnrichmentStatus _resolveEnrichmentStatus() {
    final OnlineTrackResult? suggestion = _lastAppliedSuggestion;
    final EnrichmentSource? source = _appliedSuggestionSource;
    if (suggestion == null || source == null) return EnrichmentStatus.enrichedManualEdit;
    if (_artistController.text.trim() != suggestion.artist || _titleController.text.trim() != suggestion.title) {
      return EnrichmentStatus.enrichedManualEdit;
    }
    return source == EnrichmentSource.itunes
        ? EnrichmentStatus.enrichedManualItunes
        : EnrichmentStatus.enrichedManualMusicBrainz;
  }

  /// Pochette manuelle (Option 2) : son chemin remplace l'URL distante des
  /// suggestions dans `coverArtPath`, voir [_save].
  Future<void> _pickCoverManually() async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      final String? picked = await pickPhoto(Navigator.of(context), PhotoUse.cover);
      if (picked == null || !mounted) return;

      setState(() {
        _selectedCoverArtUrl = picked;
        _coverPicked = true;
        _coverChosenOnline = false;
      });
    } on Object catch (error, stack) {
      recordError('Pochette', error, stack);
      messenger.showSnackBar(const SnackBar(content: Text("Impossible d'importer l'image")));
    }
  }

  Future<void> _save() async {
    final String artist = _artistController.text.trim();
    final String title = _titleController.text.trim();
    setState(() => _submitted = true);
    if (artist.isEmpty || title.isEmpty) return;

    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    // Tout est lu avant le premier `await` : la fenêtre peut être fermée entre-temps.
    final TrackRepository repository = ref.read(trackRepositoryProvider);
    final RemoteCoverLocalizer localizer = ref.read(remoteCoverLocalizerProvider);
    final String album = _albumController.text.trim();
    final String year = _yearController.text.trim();
    final String genre = _genreController.text.trim();
    final EnrichmentStatus status = _resolveEnrichmentStatus();
    final String? cover = _selectedCoverArtUrl;
    Future<void> write(String? newCover) => repository.updateMetadata(
          widget.track.id,
          title: title,
          artist: artist,
          album: album == _openedAlbum ? null : album,
          releaseYear: year == _openedYear ? null : (int.tryParse(year) ?? 0),
          coverArtUrl: newCover,
          genre: genre == _openedGenre ? null : genre,
          enrichmentStatus: status,
        );
    try {
      if (_coverPicked) {
        await ref.read(storageManagerServiceProvider).importTrackCoverImage(File(cover!), widget.track.id, save: write);
      } else {
        await write(cover == _openedCover ? null : cover);
      }
    } catch (error, stack) {
      recordError('Bibliothèque', error, stack);
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = true;
        });
      }
      return;
    }
    // Pochette choisie en ligne = action explicite : téléchargée sur
    // l'appareil même interrupteur OFF, en arrière-plan (la fermeture n'attend
    // pas, et `localizeTrack` ne lève jamais d'exception).
    if (_coverChosenOnline && cover != null && cover.startsWith('http')) {
      unawaited(localizer.localizeTrack(widget.track.id));
    }
    // Déjà en cours de fermeture (« Retour » juste après) : `pop` fermerait l'écran du dessous.
    if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.of(context).pop();
  }

  Widget _requiredField(TextEditingController controller, String label, String error) => TextField(
        controller: controller,
        decoration: InputDecoration(
          labelText: label,
          errorText: _submitted && controller.text.trim().isEmpty ? error : null,
          errorMaxLines: 3,
        ),
        onChanged: (_) {
          if (_submitted) setState(() {});
        },
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Modifier les infos'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _CoverPreview(
                          path: _selectedCoverArtUrl,
                          allowNetwork: _coverChosenOnline,
                          onTap: _pickCoverManually,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _requiredField(_artistController, 'Artiste', 'Indique un artiste.'),
                              const SizedBox(height: 12),
                              _requiredField(_titleController, 'Titre', 'Indique un titre.'),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: _albumController, decoration: const InputDecoration(labelText: 'Album')),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _yearController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Année'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: TextField(
                              controller: _genreController, decoration: const InputDecoration(labelText: 'Genre')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text('Recherche en ligne', style: Theme.of(context).textTheme.labelLarge),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: ChoiceSegments<EnrichmentSource>(
                        segments: const [
                          ButtonSegment(
                              value: EnrichmentSource.itunes, label: Text('iTunes'), icon: Icon(Icons.apple, size: 16)),
                          ButtonSegment(
                            value: EnrichmentSource.musicBrainz,
                            label: Text('MusicBrainz'),
                            icon: Icon(Icons.library_music_outlined, size: 16),
                          ),
                        ],
                        selected: _searchSource,
                        onChanged: (source) {
                          setState(() => _searchSource = source);
                          _performSearch();
                        },
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              TextField(
                                controller: _searchArtistController,
                                decoration: const InputDecoration(labelText: 'Artiste', hintText: 'Artiste recherché'),
                                onChanged: (_) => _onSearchFieldChanged(),
                                onSubmitted: (_) => _performSearch(),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: _searchTitleController,
                                decoration: const InputDecoration(labelText: 'Titre', hintText: 'Titre recherché'),
                                onChanged: (_) => _onSearchFieldChanged(),
                                onSubmitted: (_) => _performSearch(),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.search),
                          tooltip: 'Rechercher',
                          onPressed: _performSearch,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_loadingSuggestions)
                      const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())
                    else if (!_searched)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                              'La recherche en ligne ne démarre pas toute seule : rien n\'est envoyé tant que tu ne la lances pas.'),
                          const SizedBox(height: 8),
                          Semantics(
                            button: true,
                            label:
                                'Rechercher sur ${_searchSource == EnrichmentSource.itunes ? 'iTunes' : 'MusicBrainz'}',
                            excludeSemantics: true,
                            child: OutlinedButton.icon(
                              onPressed: _performSearch,
                              icon: const Icon(Icons.search),
                              label: Text(
                                  'Rechercher sur ${_searchSource == EnrichmentSource.itunes ? 'iTunes' : 'MusicBrainz'}'),
                            ),
                          ),
                        ],
                      )
                    else if (_fetchFailed)
                      Row(
                        children: [
                          Expanded(
                            child: Text('Pas de réponse '
                                '${_suggestionsSource == EnrichmentSource.itunes ? 'd\'iTunes' : 'de MusicBrainz'}.'),
                          ),
                          TextButton(onPressed: _performSearch, child: const Text('Réessayer')),
                        ],
                      )
                    else if (_suggestions.isEmpty)
                      const Text('Aucune suggestion trouvée.')
                    else
                      ..._suggestions.map((suggestion) {
                        final String? previewUrl = suggestion.previewUrl;

                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          // Miniature à la taille affichée : la grande image pesait 15 fois plus.
                          leading: TrackCover.online(url: suggestion.coverArtUrl, size: 48),
                          title: Text(suggestion.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            [
                              trackSubtitle([suggestion.artist], suggestion.album ?? ''),
                              if (suggestion.releaseYear != null) '${suggestion.releaseYear}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: previewUrl == null ? null : PreviewButton(url: previewUrl),
                          onTap: () => _applySuggestion(suggestion),
                        );
                      }),
                  ],
                ),
              ),
            ),
            // Hors de la zone qui défile : toujours visible au-dessus des boutons.
            if (_saveFailed)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Enregistrement impossible. Réessaie.',
                      style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Annuler')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Enregistrer'),
        ),
      ],
    );
  }
}

/// Aperçu 56x56 de la pochette sélectionnée (suggestion API ou import
/// manuel) — double-usage URL distante/chemin local, comme partout ailleurs
/// dans l'app (voir `PlaylistCoverImage`).
class _CoverPreview extends StatelessWidget {
  const _CoverPreview({required this.path, required this.allowNetwork, required this.onTap});

  final String? path;

  /// Une URL http(s) n'est chargée par le réseau que si elle vient d'être
  /// choisie dans les suggestions ; sinon (URL déjà en base) : placeholder.
  final bool allowNetwork;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String? p = path;
    final bool hidden = p != null && p.startsWith('http') && !allowNetwork;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 56,
          height: 56,
          child: p == null || p.isEmpty || hidden
              ? ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: const Icon(Icons.add_photo_alternate_outlined),
                )
              : Image(
                  // Décodée à sa taille : une pochette de 1 000 px pesait 4 Mo en mémoire.
                  image: ResizeImage.resizeIfNeeded(null, (56 * MediaQuery.devicePixelRatioOf(context)).round(),
                      p.startsWith('http') ? NetworkImage(p) : FileImage(File(p)) as ImageProvider),
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => const ColoredBox(
                    color: Colors.black26,
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
        ),
      ),
    );
  }
}
