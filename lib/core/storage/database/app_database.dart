import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart' show getApplicationSupportDirectory;
import 'package:sqlite3/common.dart' show CommonDatabase;

import '../../platform/app_platform.dart';
import '../../../features/playlists/data/playlist_repository.dart' show kLikedPlaylistId;
import '../../diagnostics/error_journal.dart';
import '../../identity/track_key.dart';
import '../../identity/track_match_key.dart';
import '../../theme/vibe_engine/vibe_engine.dart';
import 'database_backup.dart';
import 'track_repository.dart' show kAllImportedPlaylistId;

part 'app_database.g.dart';

/// Sérialise les colonnes `json text array` (artists, tags, bg_colors) en JSON.
class StringListConverter extends TypeConverter<List<String>, String> {
  const StringListConverter();

  @override
  List<String> fromSql(String fromDb) {
    if (fromDb.isEmpty) return const [];
    return (jsonDecode(fromDb) as List<dynamic>).cast<String>();
  }

  @override
  String toSql(List<String> value) => jsonEncode(value);
}

/// Mappe `playlists.vibe_style` ('neon' (Behind the window) | 'retro' | 'organic' | 'oled' | 'custom' | 'newOled').
class VibePresetConverter extends TypeConverter<VibePreset, String> {
  const VibePresetConverter();

  @override
  VibePreset fromSql(String fromDb) => vibePresetFromName(fromDb);

  @override
  String toSql(VibePreset value) => value.name;
}

/// Mappe `playlists.window_animation` — voir [WindowAnimation]. Tolérant comme
/// [VibeCustomEffectConverter] : un nom inconnu donne l'animation par défaut
/// plutôt que de rendre la playlist illisible.
class WindowAnimationConverter extends TypeConverter<WindowAnimation, String> {
  const WindowAnimationConverter();

  @override
  WindowAnimation fromSql(String fromDb) => WindowAnimation.values.asNameMap()[fromDb] ?? WindowAnimation.neon;

  @override
  String toSql(WindowAnimation value) => value.name;
}

/// Mappe `playlists.custom_effect` — voir [VibeCustomEffect].
class VibeCustomEffectConverter extends TypeConverter<VibeCustomEffect, String> {
  const VibeCustomEffectConverter();

  @override
  VibeCustomEffect fromSql(String fromDb) {
    return VibeCustomEffect.values.firstWhere((effect) => effect.name == fromDb, orElse: () => VibeCustomEffect.fluid);
  }

  @override
  String toSql(VibeCustomEffect value) => value.name;
}

/// Statut du circuit-breaker d'enrichissement automatique ET provenance de
/// l'enrichissement (Section 1 — voir `Tracks.enrichmentStatus`,
/// `TrackAutoEnricher`, `MusicBrainzAutoEnricher`, `TrackRepository.
/// shouldAttemptEnrichment`/`recordEnrichmentOutcome`/`updateMetadata`) :
///  - [pending] : éligible aux prochaines tentatives auto (post-import,
///    "Enrichir tout").
///  - [enrichedAutoItunes] / [enrichedAutoMusicBrainz] : enrichi automatiquement
///    avec confiance par la source indiquée, plus besoin de retenter.
///  - [enrichedManualEdit] : Titre/Artiste/Album saisis à la main dans
///    l'éditeur, sans passer par une suggestion réseau.
///  - [enrichedManualItunes] / [enrichedManualMusicBrainz] : suggestion de
///    l'onglet réseau correspondant validée telle quelle dans l'éditeur.
///  - [needsManualReview] : `maxEnrichmentAttempts` tentatives auto épuisées
///    sans correspondance fiable — ne repasse plus jamais dans la file
///    automatique et s'affiche sous "À enrichir manuellement" (jusqu'à une
///    correction manuelle, voir `TrackRepository.updateMetadata`, qui
///    réinitialise ce statut).
///  - [requiresReview] : titre/artiste trop ambigus dès le nom de fichier
///    (`requiresUserReview`) pour même tenter une requête API — évite de
///    gaspiller des appels réseau sur un morceau qu'une confirmation humaine
///    va de toute façon changer.
///
/// Stocké en texte (nom de la valeur) : une valeur retirée doit être
/// remappée par une migration (voir `from < 14` et `from < 15`), sans quoi
/// [EnrichmentStatusConverter.fromSql] la ferait retomber sur `pending`.
enum EnrichmentStatus {
  pending,
  enrichedAutoItunes,
  enrichedAutoMusicBrainz,
  enrichedManualEdit,
  enrichedManualItunes,
  enrichedManualMusicBrainz,
  needsManualReview,
  requiresReview,
}

class EnrichmentStatusConverter extends TypeConverter<EnrichmentStatus, String> {
  const EnrichmentStatusConverter();

  @override
  EnrichmentStatus fromSql(String fromDb) {
    return EnrichmentStatus.values
        .firstWhere((status) => status.name == fromDb, orElse: () => EnrichmentStatus.pending);
  }

  @override
  String toSql(EnrichmentStatus value) => value.name;
}

/// `id` = sanitized key (title_slug + album_slug + primary_artist_slug), voir
/// core/identity/track_key.dart. `artists` conserve tous les featurings en
/// tableau JSON, jamais aplatis en string ("Daft Punk feat. Justice" interdit).
class Tracks extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get album => text()();
  IntColumn get releaseYear => integer().withDefault(const Constant(0))();
  TextColumn get artists => text().map(const StringListConverter())();
  IntColumn get durationSeconds => integer()();
  IntColumn get bpm => integer().withDefault(const Constant(120))();
  IntColumn get trimStartMs => integer().withDefault(const Constant(0))();
  IntColumn get trimEndMs => integer().withDefault(const Constant(0))();
  TextColumn get filePath => text().unique()();
  TextColumn get coverArtPath => text().withDefault(const Constant(''))();
  TextColumn get tags => text().map(const StringListConverter()).withDefault(const Constant('[]'))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // true quand l'extraction ID3 a échoué et que le repli sur le nom de fichier
  // (FilenameSanitizer) est resté ambigu — voir LibraryScanService (Étape 2).
  BoolColumn get requiresUserReview => boolean().withDefault(const Constant(false))();
  // Nombre de lectures locales, utilisé par le tri "Popularité" (Étape 3).
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  // Dernière lecture, affichée dans la vue de purge des orphelins (Étape 7).
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
  // Empreinte de fichier pour le scan incrémental (import zero-click, Étape 8) :
  // `lastModifiedEpochMs` (mtime du fichier au dernier scan) permet un test de
  // changement quasi instantané (pas de lecture du contenu) ; `fileHash`
  // (SHA-256, calculé seulement quand mtime/taille diffèrent) confirme qu'un
  // contenu a réellement changé avant de relancer extraction ID3 + trim.
  IntColumn get lastModifiedEpochMs => integer().withDefault(const Constant(0))();
  TextColumn get fileHash => text().nullable()();
  // Numéro de piste/disque officiel (iTunes `trackNumber`/`discNumber`) —
  // alimenté par l'enrichissement (Étape "audit iTunes"), 0 si inconnu.
  // Permet de trier les morceaux d'un album dans leur ordre officiel plutôt
  // que par ordre d'ajout à la bibliothèque (voir AlbumGroup).
  IntColumn get trackNumber => integer().withDefault(const Constant(0))();
  IntColumn get discNumber => integer().withDefault(const Constant(0))();
  IntColumn get trackCount => integer().withDefault(const Constant(0))();
  // Circuit-breaker de l'enrichissement automatique — voir [EnrichmentStatus].
  // Un morceau nouvellement scanné démarre à `requiresReview` s'il est déjà
  // `requiresUserReview` (nom de fichier ambigu), sinon `pending`.
  IntColumn get enrichmentAttempts => integer().withDefault(const Constant(0))();
  TextColumn get enrichmentStatus =>
      text().map(const EnrichmentStatusConverter()).withDefault(const Constant('pending'))();
  // BPM estimé hors ligne quand le tag manque (distinct de `bpm`, valeur de
  // tag ou 120 par défaut). Null : pas d'estimation.
  IntColumn get estimatedBpm => integer().nullable()();
  // Titre/artistes figés (v22) : posé par le renommage rapide. Le nouveau scan,
  // la ré-extraction d'un fichier modifié et la correction "titre/artiste
  // inversés" ne les réécrivent plus — sinon une relecture des tags du fichier
  // annulerait le renommage de l'utilisateur. Les éditions manuelles
  // (éditeur de métadonnées, fusion d'artistes) restent permises.
  BoolColumn get identityLocked => boolean().withDefault(const Constant(false))();
  // Réenrichissement demandé (v22) : le prochain enrichissement fiable (iTunes
  // ou MusicBrainz) ÉCRASE album, année, pochette, genre et n° de piste/disque
  // au lieu de ne combler que les champs vides, puis remet ce drapeau à false.
  // Un échec (correspondance non fiable) le laisse en place.
  BoolColumn get overwriteOnEnrich => boolean().withDefault(const Constant(false))();
  // Date de publication complète (v23), ISO `AAAA-MM-JJ`, vide si inconnue :
  // `releaseYear` seul ne suffit pas à ranger la discographie d'un artiste du
  // plus ancien au plus récent.
  TextColumn get releaseDate => text().withDefault(const Constant(''))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Index dérivé de `tracks.artists` : une ligne par artiste crédité sur un morceau.
/// Permet de retrouver tous les morceaux d'un artiste (y compris en featuring)
/// sans dupliquer le fichier physique ni scanner le JSON à chaque requête.
/// Tenu à jour par TrackRepository.upsertTrack à chaque insert/update de track.
@TableIndex(name: 'idx_track_artists_artist_name', columns: {#artistName})
class TrackArtists extends Table {
  TextColumn get trackId => text().references(Tracks, #id)();
  TextColumn get artistName => text()();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {trackId, artistName};
}

/// Enveloppe des basses d'un morceau, calculée hors ligne (1 octet par pas de
/// 40 ms, ~6 Ko) pour la réactivité de la Vibe. Table à part plutôt qu'une
/// colonne de [Tracks] : les requêtes de bibliothèque et de file d'attente
/// chargent toutes les colonnes de `tracks` en continu, ce blob y coûterait de
/// la mémoire pour rien. Volontairement sans `references(Tracks)` : cette base
/// n'active jamais `PRAGMA foreign_keys` (voir [AppDatabase.configureConnection]),
/// une cascade ne s'exécuterait donc jamais. Les lignes orphelines (morceau
/// supprimé) sont purgées à chaque enregistrement d'une analyse, voir
/// TrackRepository.saveAudioAnalysis.
class TrackBassEnvelopes extends Table {
  TextColumn get trackId => text()();
  BlobColumn get envelope => blob()();

  @override
  Set<Column> get primaryKey => {trackId};
}

/// `original_creator` n'est plus ni écrit ni affiché : seule la mise à jour vers
/// la v23 le lit, pour ranger les playlists importées après les autres.
class Playlists extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get originalCreator => text().nullable()();
  // `manifest.id` du JSON importé au moment du fork — distinct de `id` (qui,
  // lui, inclut un suffixe `-fork-<timestamp>` unique par copie locale). Sert
  // à reconnaître qu'un JSON réimporté est une mise à jour d'une playlist déjà
  // forkée ici plutôt que de créer un doublon (voir PlaylistManifestService).
  TextColumn get sourceManifestId => text().nullable()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get tags => text().map(const StringListConverter()).withDefault(const Constant('[]'))();
  // Défaut 'newOled' pour les bases neuves ; les bases migrées gardent l'ancien
  // défaut SQL 'minimal' (SQLite ne sait pas le changer), que
  // [VibePresetConverter] relit en OLED.
  TextColumn get vibeStyle => text().map(const VibePresetConverter()).withDefault(const Constant('newOled'))();
  // Pour `vibeStyle == VibePreset.custom` : couleurs choisies dans le Vibe
  // Creator (format hex ARGB, ex. "FFFF00E5"), voir PlaylistVibeResolver.
  TextColumn get bgColors => text().map(const StringListConverter()).withDefault(const Constant('[]'))();
  // Image de fond importée via image_picker pour la Vibe personnalisée
  // (chemin local sous Music/AppFolder/vibe_backgrounds/) — vide si non définie.
  TextColumn get customBackgroundImagePath => text().withDefault(const Constant(''))();
  // Couleur d'accentuation choisie explicitement dans le Vibe Creator (format
  // hex ARGB) — distincte des couleurs de `bgColors` (dégradé de fond). Vide :
  // repli sur la dernière couleur du dégradé (comportement historique).
  TextColumn get customAccentColor => text().withDefault(const Constant(''))();
  // Pochette personnalisée (Design System — carte PlaylistCard), distincte de
  // `customBackgroundImagePath` (fond plein écran du Player, Vibe Creator) :
  // chemin local sous Music/AppFolder/playlist_covers/, vide si non définie
  // — auquel cas l'UI compose un visuel 2x2 des 4 premières pochettes de la
  // playlist (voir PlaylistCoverImage), ou un repli générique Vibe si vide.
  TextColumn get coverImagePath => text().withDefault(const Constant(''))();
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
  // Effet de fond du Vibe Creator (Section 4.2) pour `vibeStyle == custom`
  // uniquement — voir [VibeCustomEffect]. Sans effet pour les autres presets.
  TextColumn get customEffect => text().map(const VibeCustomEffectConverter()).withDefault(const Constant('fluid'))();
  // Vidéo de fond personnalisée (Section 4.3, `vibeStyle == custom`) —
  // chemin local sous Music/AppFolder/vibe_backgrounds/, vide si non définie.
  // Remplace entièrement le rendu shader/dégradé/image du Master Player
  // quand renseignée (voir MasterPlayerScreen) : mutuellement exclusive avec
  // `customEffect`/`customBackgroundImagePath`, jamais superposée.
  TextColumn get customBackgroundVideoPath => text().withDefault(const Constant(''))();
  // Pochette masquable dans le Player ("Afficher la pochette", proposé sur
  // toutes les Vibes depuis la v1.2 — voir VibeCustomizerScreen) : visible
  // par défaut (`true`).
  BoolColumn get showCoverImage => boolean().withDefault(const Constant(true))();
  // Image de la Vibe "Behind the window" (`vibeStyle == neon`) importée depuis
  // la galerie : chemin local sous Music/AppFolder/window_backgrounds/, vide si
  // aucune. Volontairement distincte de `customBackgroundImagePath` (Vibe
  // personnalisée) : importer l'une ne doit jamais supprimer ni remplacer
  // l'autre, et la couche plein écran du Player ne la lit pas (c'est
  // FluidBackground qui l'affiche derrière la vitre).
  TextColumn get windowBackgroundImagePath => text().withDefault(const Constant(''))();
  // Playlist d'un artiste (v23) : clé de l'artiste, null pour une playlist
  // ordinaire. Une vraie ligne de cette table, pour que sa Vibe, sa pochette et
  // son ordre réutilisent tout l'existant.
  TextColumn get artistKey => text().nullable()();
  // L'utilisateur a réordonné lui-même les titres (v23) : l'ordre
  // chronologique ne doit plus écraser son choix.
  BoolColumn get manualOrder => boolean().withDefault(const Constant(false))();
  // Animation et pluie de "Behind the window" (v23), choisies par playlist.
  TextColumn get windowAnimation => text().map(const WindowAnimationConverter()).withDefault(const Constant('neon'))();
  BoolColumn get windowRain => boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// Nature d'un carrousel : les playlists (Espace) ou les artistes (Découverte).
enum CarouselKind { playlists, artists }

/// Id fixe du carrousel « Mes playlists », créé d'office : il recueille toute
/// playlist qui n'est rangée nulle part, et ne se supprime jamais.
const String kMyPlaylistsCarouselId = 'my-playlists';

/// Carrousels créés par l'utilisateur (v23), affichés dans l'ordre de
/// [position].
class Carousels extends Table {
  TextColumn get id => text()();
  TextColumn get kind => textEnum<CarouselKind>()();
  TextColumn get title => text()();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Playlists d'un carrousel (v23). Table de liaison plutôt qu'une colonne de
/// [Playlists] : une même playlist peut figurer dans plusieurs carrousels.
class CarouselItems extends Table {
  TextColumn get carouselId => text().references(Carousels, #id)();
  TextColumn get playlistId => text().references(Playlists, #id)();
  IntColumn get position => integer()();

  @override
  Set<Column> get primaryKey => {carouselId, playlistId};
}

/// `is_pending_placement` : true tant qu'un morceau ajouté (import, fork, suggestion)
/// n'a pas encore été positionné manuellement dans l'éditeur drag-and-drop (Étape 5).
@DataClassName('PlaylistTrack')
// Index (v23) : « dans quelles playlists est ce morceau ? » parcourait toute la
// table, la clé primaire commençant par `playlist_id`.
@TableIndex(name: 'idx_playlist_tracks_track_id', columns: {#trackId})
class PlaylistTracks extends Table {
  TextColumn get playlistId => text().references(Playlists, #id)();
  TextColumn get trackId => text().references(Tracks, #id)();
  IntColumn get position => integer()();
  BoolColumn get isPendingPlacement => boolean().withDefault(const Constant(true))();
  // True pour un morceau ajouté à la playlist depuis la dernière sauvegarde de
  // l'éditeur (v1.3.7) — remis à false par une sauvegarde, complète ou partielle.
  BoolColumn get addedSinceSave => boolean().withDefault(const Constant(false))();
  // Titre masqué dans CETTE playlist seulement (v23) : sauté à la lecture mais
  // gardé à sa place, pour pouvoir le réafficher.
  BoolColumn get hidden => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {playlistId, trackId};
}

/// Titre d'une playlist importée (manifeste JSON) sans morceau local associé
/// — affiché "grisé" dans la playlist, jamais lu (seuls les
/// [PlaylistTracks] sont joués, voir `fetchOrderedTracks`).
///
/// Table distincte de [PlaylistTracks] plutôt qu'une ligne de celle-ci : sa
/// clé étrangère `track_id -> tracks.id` impose un morceau réellement présent
/// en bibliothèque. [position] partage l'espace de numérotation de
/// `playlist_tracks.position` pour la même playlist : l'ordre d'affichage
/// fusionne les deux tables, le titre grisé garde ainsi sa place d'origine.
///
/// Dégrisage automatique : [TrackRepository.upsertTrack] convertit la ligne
/// en [PlaylistTracks] (même position) dès qu'un morceau importé correspond
/// à [sanitizedKey] ou à [matchKey] (titre + artiste normalisés).
@DataClassName('PlaylistMissingTrack')
// Index (v23) : les titres attendus se lisent et se comptent par playlist.
@TableIndex(name: 'idx_playlist_missing_tracks_playlist_id', columns: {#playlistId})
class PlaylistMissingTracks extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get playlistId => text().references(Playlists, #id)();
  IntColumn get position => integer()();
  TextColumn get title => text()();
  TextColumn get artist => text()();
  TextColumn get album => text().withDefault(const Constant(''))();
  // `buildSanitizedKey` du manifeste (titre + album + artiste principal).
  TextColumn get sanitizedKey => text()();
  // `buildTrackMatchKey` (titre + artiste principal normalisés, sans album).
  TextColumn get matchKey => text()();
}

/// Motif de mise en liste noire (voir [BlacklistedTracks]).
enum BlacklistReason {
  /// Suppression du fichier refusée par le système (stockage cloisonné
  /// Android, fichier en lecture seule…).
  deletionFailed,

  /// Masqué volontairement depuis la page Import.
  manual,
}

/// Liste noire (v17) : fichiers audio que Vibe ne doit plus jamais indexer ni
/// lire. Y mettre un morceau SUPPRIME sa ligne de [Tracks] et ses liaisons :
/// bibliothèque, recherche, classements, playlists et file de lecture ne
/// peuvent donc plus le voir, sans filtre à maintenir dans chaque requête —
/// seuls le scan et l'import consultent cette table
/// (`TrackRepository.isBlacklisted`). [trackSnapshot] garde la ligne
/// complète (JSON, voir BlacklistRepository) pour une restauration à
/// l'identique, métadonnées enrichies comprises.
@DataClassName('BlacklistedTrack')
class BlacklistedTracks extends Table {
  TextColumn get filePath => text()();
  TextColumn get title => text()();
  TextColumn get artists => text().map(const StringListConverter())();
  TextColumn get reason => textEnum<BlacklistReason>()();
  DateTimeColumn get blacklistedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get trackSnapshot => text()();

  @override
  Set<Column> get primaryKey => {filePath};
}

@DriftDatabase(tables: [
  Tracks,
  Playlists,
  PlaylistTracks,
  TrackArtists,
  PlaylistMissingTracks,
  BlacklistedTracks,
  TrackBassEnvelopes,
  Carousels,
  CarouselItems,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.executor);

  /// Version courante du schéma — aussi celle à partir de laquelle
  /// [configureConnection] ne fait plus de copie avant mise à jour.
  static const int latestSchemaVersion = 23;

  @override
  int get schemaVersion => latestSchemaVersion;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) => _atomically((_) async {
          await m.createAll();
          await _createMyPlaylistsCarousel();
        }),
        // Le `from` de Drift est ignoré (lu avant le verrou, il peut être
        // périmé) : les étapes partent de la version relue par [_atomically].
        // Jamais de `batch()` dans une étape : il ouvrirait une transaction
        // imbriquée.
        onUpgrade: (Migrator m, int _, int __) => _atomically((int from) async {
          if (from < 2) {
            await m.addColumn(playlists, playlists.sourceManifestId);
          }
          if (from < 3) {
            await m.addColumn(tracks, tracks.lastModifiedEpochMs);
            await m.addColumn(tracks, tracks.fileHash);
          }
          if (from < 4) {
            await m.addColumn(playlists, playlists.customBackgroundImagePath);
          }
          if (from < 5) {
            await m.addColumn(playlists, playlists.customAccentColor);
          }
          if (from < 6) {
            await m.addColumn(tracks, tracks.trackNumber);
            await m.addColumn(tracks, tracks.discNumber);
            await m.addColumn(tracks, tracks.trackCount);
          }
          if (from < 7) {
            await m.addColumn(playlists, playlists.coverImagePath);
          }
          if (from < 8) {
            await m.addColumn(tracks, tracks.enrichmentAttempts);
            await m.addColumn(tracks, tracks.enrichmentStatus);
            // Les morceaux déjà en base avant cette version n'ont jamais eu de
            // statut : les tracks encore "à vérifier" démarrent directement en
            // `requiresReview` (comme un nouveau scan) pour ne pas gaspiller de
            // requêtes API dessus tant qu'un humain n'a pas confirmé
            // Titre/Artiste.
            await (update(tracks)..where((t) => t.requiresUserReview.equals(true))).write(
              const TracksCompanion(enrichmentStatus: Value(EnrichmentStatus.requiresReview)),
            );
          }
          if (from < 9) {
            await m.addColumn(playlists, playlists.customEffect);
            await m.addColumn(playlists, playlists.customBackgroundVideoPath);
          }
          if (from < 10) {
            // Éclatement de [EnrichmentStatus] (Section 1) : les anciennes
            // valeurs texte 'success'/'failedPermanently' n'existent plus
            // côté Dart (EnrichmentStatusConverter.fromSql retomberait
            // silencieusement sur `pending`, perdant tout historique
            // d'enrichissement) — remappées en SQL brut vers leurs
            // équivalents le plus proche avant que l'app ne relise ces
            // lignes : la provenance exacte (iTunes vs YouTube) d'un ancien
            // `success` n'est pas connue, iTunes (source par défaut) sert de
            // repli raisonnable.
            await customStatement(
              "UPDATE tracks SET enrichment_status = 'enrichedAutoItunes' WHERE enrichment_status = 'success'",
            );
            await customStatement(
              "UPDATE tracks SET enrichment_status = 'needsManualReview' WHERE enrichment_status = 'failedPermanently'",
            );
          }
          if (from < 11) {
            await m.addColumn(playlists, playlists.showCoverImage);
          }
          if (from < 12) {
            await m.createTable(playlistMissingTracks);
          }
          if (from < 13) {
            // "Cacher la cover" disponible sur toutes les Vibes (v1.2) :
            // jusqu'ici `show_cover_image` était ignoré (pochette toujours
            // affichée) pour les presets sans bouton. Une valeur `false`
            // héritée d'un ancien passage sur Retro/Neon/New OLED y
            // masquerait soudain la pochette à la mise à jour — remise à
            // `true` pour conserver exactement le rendu que l'utilisateur
            // voyait avant.
            await customStatement(
              "UPDATE playlists SET show_cover_image = 1 WHERE vibe_style IN ('minimal', 'glassmorphism', 'organic', 'oled')",
            );
          }
          if (from < 14) {
            // Recette QA v1.2 (choix 1-A) : un morceau placé à la main dans
            // "Renommé et enrichi" relève désormais de la sous-catégorie
            // "Enrichi totalement manuellement" (`enrichedManualEdit`) —
            // l'ancien statut dédié `markedEnrichedManually` (build de
            // recette 1.2.0+4) n'existe plus côté Dart.
            await customStatement(
              "UPDATE tracks SET enrichment_status = 'enrichedManualEdit' WHERE enrichment_status = 'markedEnrichedManually'",
            );
          }
          if (from < 15) {
            // v1.3 : la source YouTube est remplacée 1 pour 1 par MusicBrainz
            // (sous-catégories de provenance renommées en conséquence).
            await customStatement(
              "UPDATE tracks SET enrichment_status = 'enrichedAutoMusicBrainz' WHERE enrichment_status = 'enrichedAutoYoutube'",
            );
            await customStatement(
              "UPDATE tracks SET enrichment_status = 'enrichedManualMusicBrainz' WHERE enrichment_status = 'enrichedManualYoutube'",
            );
          }
          if (from < 16) {
            // Confidentialité (QA v1.3) : les miniatures YouTube héritées
            // (i.ytimg.com) faisaient encore appeler les serveurs de Google à
            // chaque affichage de pochette. Étape distincte de v15, déjà livrée
            // en 1.3.0+7 : un appareil déjà en v15 ne la rejouerait pas.
            // Pochette vidée ('' = absente : colonne NOT NULL, convention de
            // tous les lecteurs) et morceau remis à enrichir (iTunes puis
            // MusicBrainz), ou laissé "À renommer" s'il l'était. URL distantes
            // seulement : une pochette locale dont le chemin contient
            // "youtube" (nom de fichier du morceau) n'est jamais touchée.
            await customStatement(
              "UPDATE tracks SET cover_art_path = '', enrichment_attempts = 0, "
              "enrichment_status = CASE WHEN requires_user_review = 1 THEN 'requiresReview' ELSE 'pending' END "
              "WHERE cover_art_path LIKE 'http%' AND (cover_art_path LIKE '%ytimg.com%' OR cover_art_path LIKE '%youtube%')",
            );
          }
          if (from < 17) {
            // Liste noire (v1.3.6) : nouvelle table, aucune donnée existante
            // touchée.
            await m.createTable(blacklistedTracks);
          }
          if (from < 18) {
            // Clés des titres grisés (v1.3.6) : `buildSanitizedKey` et
            // `buildTrackMatchKey` gardent désormais les lettres de tout
            // alphabet. Recalculées depuis le titre, l'album et l'artiste
            // stockés — les anciennes clés vides des titres non latins
            // dégrisaient n'importe quel titre du même artiste. Données
            // seules, aucun changement de schéma.
            final List<QueryRow> rows =
                await customSelect('SELECT id, title, artist, album FROM playlist_missing_tracks').get();
            for (final QueryRow row in rows) {
              final String title = row.read<String>('title');
              final String artist = row.read<String>('artist');
              await customUpdate(
                'UPDATE playlist_missing_tracks SET sanitized_key = ?, match_key = ? WHERE id = ?',
                variables: [
                  Variable.withString(
                      buildSanitizedKey(title: title, album: row.read<String>('album'), primaryArtist: artist)),
                  Variable.withString(buildTrackMatchKey(title: title, artist: artist)),
                  Variable.withInt(row.read<int>('id')),
                ],
              );
            }
          }
          if (from < 19) {
            // Carrousel ordonné et ajouts non sauvegardés (v1.3.7) : deux
            // colonnes additives, les lignes existantes gardent null / false.
            // En SQL brut : la colonne n'existe plus côté Dart, mais l'étape 23
            // la lit avant de la supprimer.
            await customStatement('ALTER TABLE playlists ADD COLUMN carousel_position INTEGER');
            await m.addColumn(playlistTracks, playlistTracks.addedSinceSave);
          }
          if (from < 20) {
            // Positions dupliquées héritées (AN-12) : un bug antérieur à la
            // v1.3.7 a laissé des playlists (notamment "Tous les titres
            // importés") où plusieurs lignes partagent la même position. Seules
            // les playlists touchées sont renumérotées (base 0, comme
            // `MAX(position) + 1` à l'insertion), les autres restent
            // strictement intactes. Les deux tables partagent l'espace de
            // numérotation : le doublon se cherche sur leur réunion.
            final List<QueryRow> broken = await customSelect(
              'SELECT DISTINCT playlist_id FROM ('
              'SELECT playlist_id, position FROM playlist_tracks '
              'UNION ALL SELECT playlist_id, position FROM playlist_missing_tracks'
              ') GROUP BY playlist_id, position HAVING COUNT(*) > 1',
            ).get();
            for (final QueryRow row in broken) {
              final String playlistId = row.read<String>('playlist_id');
              // Ordre actuel (position), puis départage stable : la table
              // principale (morceaux jouables) avant les grisés, puis l'ordre
              // d'insertion (rowid) — déterministe, sans dépendre d'un tri SQLite
              // non défini sur les égalités.
              final List<QueryRow> ordered = await customSelect(
                'SELECT 0 AS src, track_id AS ref, position, rowid AS rid FROM playlist_tracks WHERE playlist_id = ?1 '
                'UNION ALL '
                'SELECT 1 AS src, CAST(id AS TEXT) AS ref, position, rowid AS rid FROM playlist_missing_tracks '
                'WHERE playlist_id = ?1 ORDER BY position, src, rid',
                variables: [Variable.withString(playlistId)],
              ).get();
              int next = 0;
              for (final QueryRow line in ordered) {
                final String ref = line.read<String>('ref');
                if (line.read<int>('src') == 0) {
                  await customUpdate(
                    'UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?',
                    variables: [Variable.withInt(next), Variable.withString(playlistId), Variable.withString(ref)],
                  );
                } else {
                  await customUpdate(
                    'UPDATE playlist_missing_tracks SET position = ? WHERE id = ?',
                    variables: [Variable.withInt(next), Variable.withInt(int.parse(ref))],
                  );
                }
                next++;
              }
            }
          }
          if (from < 21) {
            // Image "Behind the window" par playlist, BPM estimé hors ligne et
            // table des enveloppes de basses : colonnes additives (les lignes
            // existantes gardent '' / null) et une table neuve, vide.
            await m.addColumn(playlists, playlists.windowBackgroundImagePath);
            await m.addColumn(tracks, tracks.estimatedBpm);
            await m.createTable(trackBassEnvelopes);
          }
          if (from < 22) {
            // Renommage rapide et réenrichissement (v1.4) : deux colonnes
            // additives, les morceaux existants gardent false / false (ni
            // verrouillés, ni en attente d'écrasement).
            await m.addColumn(tracks, tracks.identityLocked);
            await m.addColumn(tracks, tracks.overwriteOnEnrich);
          }
          if (from < 23) {
            // Carrousels, playlists d'artiste, titres masqués et dates de
            // publication : une seule étape pour tout le lot.
            await m.createTable(carousels);
            await m.createTable(carouselItems);
            await m.addColumn(playlists, playlists.artistKey);
            await m.addColumn(playlists, playlists.manualOrder);
            await m.addColumn(playlists, playlists.windowAnimation);
            await m.addColumn(playlists, playlists.windowRain);
            await m.addColumn(playlistTracks, playlistTracks.hidden);
            await m.addColumn(tracks, tracks.releaseDate);
            await m.createIndex(idxPlaylistTracksTrackId);
            await m.createIndex(idxPlaylistMissingTracksPlaylistId);
            // Vibes Minimal et Glassmorphism retirées : leurs playlists passent
            // en OLED.
            await customStatement(
              "UPDATE playlists SET vibe_style = 'newOled' WHERE vibe_style IN ('minimal', 'glassmorphism')",
            );
            // La 1.6.1 écrivait la décennie dans les étiquettes : sans genre
            // connu, « Années 1990 » en prenait la place. Retirée quand elle
            // est la première, sauf si l'utilisateur a rempli la fiche.
            await customStatement(
              "UPDATE tracks SET tags = '[' || ltrim(substr(tags, 15), ',') "
              "WHERE tags LIKE '[\"Années ____\"%' AND enrichment_status NOT LIKE 'enrichedManual%'",
            );
            await _createMyPlaylistsCarousel();
            // « Mes playlists » reçoit tout, dans l'ordre que l'utilisateur
            // voyait : les deux playlists système, les créées puis les
            // importées, chaque famille dans son ordre de carrousel (jamais
            // ordonnées : en dernier, par création).
            await customStatement(
              'INSERT INTO carousel_items (carousel_id, playlist_id, position) '
              'SELECT ?1, id, ROW_NUMBER() OVER (ORDER BY '
              'CASE WHEN id IN (?2, ?3) THEN 0 '
              'WHEN source_manifest_id IS NULL AND original_creator IS NULL THEN 1 ELSE 2 END, '
              'carousel_position IS NULL, carousel_position, id <> ?2, rowid) - 1 '
              'FROM playlists',
              [kMyPlaylistsCarouselId, kLikedPlaylistId, kAllImportedPlaylistId],
            );
            // Son ordre vit désormais dans `carousel_items`.
            await customStatement('ALTER TABLE playlists DROP COLUMN carousel_position');
          }
        }),
      );

  /// Création ou mise à jour d'un seul bloc. Drift n'écrit `user_version`
  /// qu'après coup, hors transaction : une app tuée au milieu laissait les
  /// colonnes créées avec l'ancienne version, et la base ne se rouvrait plus
  /// ("duplicate column"). La tâche de purge (WorkManager) peut en outre migrer
  /// le même fichier en même temps : `BEGIN IMMEDIATE` la fait attendre, et
  /// [steps] reçoit la version relue une fois le verrou obtenu — rien à faire
  /// si l'autre connexion a déjà tout mis à jour.
  Future<void> _atomically(Future<void> Function(int from) steps) async {
    await customStatement('BEGIN IMMEDIATE');
    try {
      final int from = (await customSelect('PRAGMA user_version').getSingle()).read<int>('user_version');
      if (from < latestSchemaVersion) {
        await steps(from);
        await customStatement('PRAGMA user_version = $latestSchemaVersion');
      }
      await customStatement('COMMIT');
    } catch (error, stack) {
      recordError('Base de données', error, stack);
      // Certaines erreurs (disque plein) ont déjà annulé la transaction : le
      // ROLLBACK échoue alors, sans devoir masquer la vraie cause.
      try {
        await customStatement('ROLLBACK');
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _createMyPlaylistsCarousel() => into(carousels).insert(
        CarouselsCompanion.insert(
          id: kMyPlaylistsCarouselId,
          kind: CarouselKind.playlists,
          title: 'Mes playlists',
          position: 0,
        ),
        mode: InsertMode.insertOrIgnore,
      );

  /// Chaque connexion attend (jusqu'à 5 s) le verrou tenu par l'autre au
  /// lieu d'échouer aussitôt sur "database is locked" (délai SQLite par
  /// défaut : 0) — l'app et la tâche de purge d'arrière-plan (WorkManager,
  /// isolate séparé) ouvrent chacune la leur sur le même fichier.
  ///
  /// Journal WAL (Lot 1.1) : une lecture n'attend plus jamais une écriture de
  /// l'autre connexion (ni l'inverse) — seuls deux rédacteurs simultanés
  /// patientent encore, via le délai ci-dessus. Réglage du fichier, sans
  /// incidence sur le schéma (v16 inchangée) ; sans effet en mémoire (tests).
  ///
  /// Copie avant mise à jour ici : seul point par lequel passe TOUTE ouverture,
  /// avant que Drift ne migre quoi que ce soit.
  static void configureConnection(CommonDatabase database) {
    database.execute('PRAGMA busy_timeout = 5000');
    database.execute('PRAGMA journal_mode = WAL');
    backupBeforeUpgrade(database, targetVersion: latestSchemaVersion);
  }

  /// Android : emplacement par défaut de drift_flutter (inchangé).
  /// iOS : `Library/Application Support` plutôt que le dossier Documents
  /// (défaut de drift_flutter), exposé dans l'app Fichiers
  /// (`UIFileSharingEnabled`) — la base y serait visible, et supprimable ou
  /// écrasable par l'utilisateur. Application Support reste sauvegardé
  /// avec l'appareil et conservé lors des mises à jour.
  static QueryExecutor _openConnection() => driftDatabase(
        name: 'playlist_app',
        native: DriftNativeOptions(
          databaseDirectory: AppPlatform.isIOS ? getApplicationSupportDirectory : null,
          setup: configureConnection,
        ),
      );
}
