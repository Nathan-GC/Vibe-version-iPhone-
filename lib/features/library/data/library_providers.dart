import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/identity/track_search.dart';
import '../../../core/networking/metadata_api_client/metadata_api_client.dart';
import '../../../core/networking/musicbrainz/musicbrainz_client.dart';
import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/database_provider.dart';
import '../../../core/storage/database/duplicate_detector_service.dart';
import '../../../core/storage/database/duplicate_track_group.dart';
import '../../../core/storage/database/library_category.dart';
import '../../../core/storage/database/musicbrainz_auto_enricher.dart';
import '../../../core/storage/database/track_auto_enricher.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../../core/shared/widgets/list_search_field.dart' show kSearchFieldMinTracks;
import '../../../core/storage/scanner/library_scan_service.dart';
import '../../../core/storage/storage_manager/storage_manager_service.dart';

final Provider<LibraryScanService> libraryScanServiceProvider = Provider<LibraryScanService>((ref) {
  return LibraryScanService();
});

final Provider<MetadataApiClient> metadataApiClientProvider = Provider<MetadataApiClient>((ref) {
  return MetadataApiClient();
});

/// Partagé entre l'enrichissement manuel (Bibliothèque) et l'enrichissement
/// automatique de post-import (onboarding, import manuel) — voir
/// [TrackAutoEnricher]. Ordre automatique : iTunes, puis MusicBrainz en repli.
final Provider<TrackAutoEnricher> trackAutoEnricherProvider = Provider<TrackAutoEnricher>((ref) {
  return TrackAutoEnricher(
    metadataApiClient: ref.watch(metadataApiClientProvider),
    trackRepository: ref.watch(trackRepositoryProvider),
    fallback: ref.watch(musicBrainzAutoEnricherProvider),
  );
});

final Provider<StorageManagerService> storageManagerServiceProvider = Provider<StorageManagerService>((ref) {
  return StorageManagerService(isUsed: ref.watch(trackRepositoryProvider).isCoverUsed);
});

final Provider<MusicBrainzClient> musicBrainzClientProvider = Provider<MusicBrainzClient>((ref) => MusicBrainzClient());

/// Source MusicBrainz + Cover Art Archive (remplace YouTube depuis la v1.3)
/// — voir [MusicBrainzAutoEnricher].
final Provider<MusicBrainzAutoEnricher> musicBrainzAutoEnricherProvider = Provider<MusicBrainzAutoEnricher>((ref) {
  return MusicBrainzAutoEnricher(
    client: ref.watch(musicBrainzClientProvider),
    trackRepository: ref.watch(trackRepositoryProvider),
  );
});

/// Demande « one-shot » de lancer « Enrichir tout » dès que la Bibliothèque est
/// à l'écran (posée par le renommage rapide, option « Réenrichir »). Elle est
/// posée AVANT la navigation puis consommée par `LibraryScreen` — au montage si
/// l'écran n'existe pas encore, ou via l'écoute si elle est déjà montée — et
/// remise à zéro dans la foulée : elle ne se relance donc jamais toute seule.
class EnrichAllRequestController extends Notifier<bool> {
  @override
  bool build() => false;

  void request() => state = true;

  /// `true` si une demande était en attente (et l'efface).
  bool consume() {
    final bool pending = state;
    if (pending) state = false;
    return pending;
  }
}

final NotifierProvider<EnrichAllRequestController, bool> enrichAllRequestProvider =
    NotifierProvider<EnrichAllRequestController, bool>(EnrichAllRequestController.new);

/// Morceaux déjà en base, les plus récents en premier.
final StreamProvider<List<Track>> libraryTracksProvider = StreamProvider<List<Track>>((ref) {
  final AppDatabase db = ref.watch(appDatabaseProvider);
  return (db.select(db.tracks)
        ..orderBy([
          (t) => OrderingTerm.desc(t.createdAt),
          // Départage stable à `created_at` égal (scan en masse).
          (t) => OrderingTerm.asc(t.title),
          (t) => OrderingTerm.asc(t.id),
        ]))
      .watch();
});

/// Cible des passes automatiques d'"Enrichir tout" : catégorie "À enrichir"
/// (voir [libraryCategoryOf]) hors `needsManualReview` (tentatives épuisées,
/// ne repasse plus dans la file automatique — voir [EnrichmentStatus],
/// [TrackRepository.shouldAttemptEnrichment]). Un morceau "À renommer" n'y
/// entre jamais : son Titre/Artiste doivent d'abord être confirmés ; un
/// morceau "Renommé et enrichi" non plus, y compris s'il y a été placé à la
/// main (Changer de catégorie).
bool trackNeedsEnrichment(Track track) =>
    libraryCategoryOf(track) == LibraryCategory.toEnrich &&
    track.enrichmentStatus != EnrichmentStatus.needsManualReview;

/// Sous-catégories de provenance, affichées sous leur catégorie principale
/// ([category]) une fois celle-ci sélectionnée. Filtrent sur le statut exact
/// posé par [TrackRepository.recordEnrichmentOutcome]/[TrackRepository.
/// updateMetadata], donc sur QUI/COMMENT un morceau a été enrichi.
/// [autoFailed] (tentatives automatiques épuisées) est la seule rangée sous
/// "À enrichir".
enum EnrichmentProvenanceFilter {
  musicBrainzManual,
  itunesManual,
  fullyManual,
  musicBrainzAuto,
  itunesAuto,
  autoFailed
}

extension EnrichmentProvenanceFilterStyle on EnrichmentProvenanceFilter {
  String get label => switch (this) {
        EnrichmentProvenanceFilter.musicBrainzManual => 'Enrichi par MusicBrainz manuel',
        EnrichmentProvenanceFilter.itunesManual => 'Enrichi par iTunes manuel',
        EnrichmentProvenanceFilter.fullyManual => 'Enrichi totalement manuellement',
        EnrichmentProvenanceFilter.musicBrainzAuto => 'Enrichi par MusicBrainz auto',
        EnrichmentProvenanceFilter.itunesAuto => 'Enrichi par iTunes auto',
        EnrichmentProvenanceFilter.autoFailed => 'Échec auto, à enrichir manuellement',
      };

  EnrichmentStatus get matchingStatus => switch (this) {
        EnrichmentProvenanceFilter.musicBrainzManual => EnrichmentStatus.enrichedManualMusicBrainz,
        EnrichmentProvenanceFilter.itunesManual => EnrichmentStatus.enrichedManualItunes,
        EnrichmentProvenanceFilter.fullyManual => EnrichmentStatus.enrichedManualEdit,
        EnrichmentProvenanceFilter.musicBrainzAuto => EnrichmentStatus.enrichedAutoMusicBrainz,
        EnrichmentProvenanceFilter.itunesAuto => EnrichmentStatus.enrichedAutoItunes,
        EnrichmentProvenanceFilter.autoFailed => EnrichmentStatus.needsManualReview,
      };

  LibraryCategory get category =>
      this == EnrichmentProvenanceFilter.autoFailed ? LibraryCategory.toEnrich : LibraryCategory.done;
}

/// Filtre de la Bibliothèque : une catégorie principale au plus (sélection
/// exclusive) et, dans celle-ci, zéro, une ou plusieurs sous-catégories de
/// provenance (OU logique entre elles, voir [filterLibraryTracks]).
class LibraryFilterState {
  const LibraryFilterState({this.category, this.provenances = const {}});

  final LibraryCategory? category;
  final Set<EnrichmentProvenanceFilter> provenances;

  bool get isActive => category != null || provenances.isNotEmpty;
}

class LibraryFilterController extends Notifier<LibraryFilterState> {
  @override
  LibraryFilterState build() => const LibraryFilterState();

  /// Changer de catégorie efface les sous-catégories : elles n'ont de sens
  /// que sous leur propre catégorie.
  void toggleCategory(LibraryCategory category) {
    state = LibraryFilterState(category: state.category == category ? null : category);
  }

  void toggleProvenance(EnrichmentProvenanceFilter filter) {
    final Set<EnrichmentProvenanceFilter> next = {...state.provenances};
    if (!next.remove(filter)) next.add(filter);
    state = LibraryFilterState(category: filter.category, provenances: next);
  }

  void clear() => state = const LibraryFilterState();
}

final NotifierProvider<LibraryFilterController, LibraryFilterState> libraryFilterProvider =
    NotifierProvider<LibraryFilterController, LibraryFilterState>(LibraryFilterController.new);

List<Track> filterLibraryTracks(List<Track> tracks, LibraryFilterState filter) {
  if (!filter.isActive) return tracks;
  final Set<EnrichmentStatus> allowedStatuses = filter.provenances.map((f) => f.matchingStatus).toSet();
  return tracks
      .where((t) => filter.category == null || libraryCategoryOf(t) == filter.category)
      .where((t) => allowedStatuses.isEmpty || allowedStatuses.contains(t.enrichmentStatus))
      .toList();
}

/// Morceaux strictement en double (Titre + Artiste identiques) — alerte
/// visible dans la Bibliothèque tant que la liste n'est pas vide, voir
/// [DuplicateDetectorService]. Tirés de [libraryTracksProvider] : pas de
/// deuxième lecture de la base.
final Provider<AsyncValue<List<DuplicateTrackGroup>>> duplicateTrackGroupsProvider =
    Provider<AsyncValue<List<DuplicateTrackGroup>>>((ref) {
  // À l'envers, les plus anciens d'abord : l'ordre d'arrivée dans la base.
  return ref.watch(libraryTracksProvider).whenData(
        (tracks) => DuplicateDetectorService.groupDuplicates(tracks.reversed.toList()),
      );
});

/// 3 tris disponibles sur la Bibliothèque (Feuille de route pt.5) — appliqué
/// côté client sur la liste déjà chargée plutôt qu'en base : la bibliothèque
/// reste de taille modeste (import manuel + scan device), et ça évite de
/// dupliquer la requête Drift `orderBy` de [libraryTracksProvider] par tri.
enum LibrarySort { dateAdded, titleAz, artistAz }

extension LibrarySortLabel on LibrarySort {
  String get label => switch (this) {
        LibrarySort.dateAdded => "Date d'ajout",
        LibrarySort.titleAz => 'Titre (A-Z)',
        LibrarySort.artistAz => 'Artiste (A-Z)',
      };
}

class LibrarySortController extends Notifier<LibrarySort> {
  @override
  LibrarySort build() => LibrarySort.dateAdded;

  void setSort(LibrarySort sort) => state = sort;
}

final NotifierProvider<LibrarySortController, LibrarySort> librarySortProvider =
    NotifierProvider<LibrarySortController, LibrarySort>(LibrarySortController.new);

/// [tracks] est déjà triée par date d'ajout décroissante par
/// [libraryTracksProvider] — seuls `titleAz`/`artistAz` retrient réellement.
List<Track> sortLibraryTracks(List<Track> tracks, LibrarySort sort) {
  if (sort == LibrarySort.dateAdded) return tracks;

  // Par artiste puis titre : le caractère nul passe avant toutes les lettres.
  return sortedFolded(
    tracks,
    sort == LibrarySort.titleAz ? (t) => t.title : (t) => '${t.artists.firstOrNull ?? ''}\u0000${t.title}',
  );
}

/// Texte cherché dans la Bibliothèque, oublié quand on la quitte.
class LibrarySearchQuery extends Notifier<String> {
  @override
  String build() => '';

  void set(String value) => state = value;
}

final librarySearchQueryProvider = NotifierProvider.autoDispose<LibrarySearchQuery, String>(LibrarySearchQuery.new);

/// La liste affichée : recalculée seulement quand les titres, le filtre, le tri
/// ou la recherche changent. La recherche et le filtre se combinent ; la
/// recherche ne vaut que si le champ est à l'écran.
final libraryShownTracksProvider = Provider.autoDispose<AsyncValue<List<Track>>>((ref) {
  final String typed = ref.watch(librarySearchQueryProvider);
  final LibraryFilterState filter = ref.watch(libraryFilterProvider);
  final LibrarySort sort = ref.watch(librarySortProvider);
  return ref.watch(libraryTracksProvider).whenData((tracks) {
    final matches = trackSearchMatcher(tracks.length >= kSearchFieldMinTracks ? typed : '');
    return sortLibraryTracks(
      filterLibraryTracks(tracks, filter).where((t) => matches(t.title, t.artists, t.album)).toList(),
      sort,
    );
  });
});

typedef LibraryCounts = ({Map<LibraryCategory, int> categories, Map<EnrichmentStatus, int> statuses});

/// Comptes des puces, sur toute la bibliothèque.
final libraryCountsProvider = Provider.autoDispose<LibraryCounts>((ref) {
  final Map<LibraryCategory, int> categories = {for (final category in LibraryCategory.values) category: 0};
  final Map<EnrichmentStatus, int> statuses = {};
  for (final Track track in ref.watch(libraryTracksProvider).value ?? const <Track>[]) {
    categories.update(libraryCategoryOf(track), (count) => count + 1);
    statuses.update(track.enrichmentStatus, (count) => count + 1, ifAbsent: () => 1);
  }
  return (categories: categories, statuses: statuses);
});
