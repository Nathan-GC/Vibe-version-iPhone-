import 'package:material_ui/material_ui.dart';

import '../../../core/storage/database/app_database.dart';
import '../../../core/storage/database/track_repository.dart' show kAllImportedPlaylistId;
import '../../../core/theme/vibe_engine/vibe_engine.dart';
import '../domain/playlist_editor_entry.dart';
import '../domain/playlist_summary.dart';

/// Id fixe de la playlist "Titres likés" (Étape 3) : une playlist ordinaire
/// comme les autres (Vibe personnalisable, export JSON...), juste toujours
/// recréée avec ce même id plutôt que d'introduire un concept de "favori"
/// séparé du modèle playlist existant.
const String kLikedPlaylistId = 'liked-tracks';

/// Playlists gérées par l'app : ni renommables ni supprimables.
bool isSystemPlaylist(Playlist playlist) => playlist.id == kLikedPlaylistId || playlist.id == kAllImportedPlaylistId;

/// `Playlist` est l'entité générée par Drift à partir de la table `playlists`
/// (voir core/storage/database/app_database.dart), réutilisée directement
/// comme entité de domaine plutôt que dupliquée.
abstract class PlaylistRepository {
  Stream<List<Playlist>> watchAll();

  Stream<Playlist?> watchPlaylist(String playlistId);

  /// Playlist locale à mettre à jour quand un manifeste d'id `manifestId` est
  /// importé — `null` : nouvel import. Permet de distinguer une mise à jour
  /// (diff) d'un tout nouvel import, dans les deux cas réels :
  ///  1. le manifeste est l'export d'une playlist de cet appareil (créée ici
  ///     `local-<ts>`, ou elle-même un fork `<source>-fork-<ts>`), puis
  ///     enrichi hors de l'app : son `id` est celui de la playlist locale ;
  ///  2. le manifeste vient de l'auteur d'origine : son `id` est la
  ///     `sourceManifestId` du fork local (dont l'id est suffixé
  ///     `-fork-<timestamp>` et ne correspond jamais au `manifest.id`).
  /// Le cas 1 prime. Les playlists automatiques ("Titres likés", "Tous les
  /// titres importés") ne sont jamais écrasées par un import : leur export
  /// réimporté reste une copie. Si la source a été forkée plusieurs fois, le
  /// fork le plus récent est retenu.
  Future<Playlist?> findImportTarget(String manifestId);

  /// Toutes les lignes de la playlist dans l'ordre d'affichage : morceaux de
  /// la bibliothèque ET titres importés introuvables (grisés, voir
  /// [PlaylistEditorEntry.isMissing]). Réagit aux changements des deux tables.
  Stream<List<PlaylistEditorEntry>> watchEditorEntries(String playlistId);

  /// Le résumé de chaque playlist qui a au moins une ligne, par id : une seule
  /// lecture pour toutes les cartes (D51). Réagit aux mêmes tables que
  /// [watchEditorEntries].
  Stream<Map<String, PlaylistSummary>> watchSummaries();

  /// Morceaux LISIBLES uniquement, dans l'ordre — les titres grisés et masqués
  /// sont exclus : c'est ce qui les fait sauter par le lecteur (file d'attente
  /// construite à partir de cette liste).
  Future<List<Track>> fetchOrderedTracks(String playlistId);

  /// Crée une playlist locale vide (Tab 3 — pas de fork/import), prête à être
  /// éditée. `sourceManifestId` reste null : elle n'est pas issue d'un JSON.
  Future<Playlist> createEmpty({required String title, required VibePreset vibeStyle});

  /// Crée la playlist "Titres likés" (`kLikedPlaylistId`) si elle n'existe pas
  /// encore — appelé paresseusement au premier "J'aime" plutôt qu'au démarrage.
  Future<Playlist> ensureLikedPlaylist();

  /// Persiste l'ordre après édition : purge `is_pending_placement`, écrit les
  /// `position` (morceaux ET titres grisés, dans une numérotation commune),
  /// remet `added_since_save` à faux, incrémente `version` (Étape 5 — "Commit
  /// Edits").
  ///
  /// Une ligne en base absente de [orderedEntries] (morceau ajouté pendant
  /// l'édition) n'est jamais supprimée : elle est replacée après les entrées
  /// listées, drapeaux intacts. Avec [keepPending] (enregistrement partiel),
  /// les morceaux listés gardent leur `is_pending_placement` actuel en base
  /// (contour ambre conservé).
  Future<void> commitOrder(String playlistId, List<PlaylistEditorEntry> orderedEntries, {bool keepPending = false});

  /// Masque ou réaffiche un titre dans CETTE playlist seulement : sa position
  /// ne change pas, il revient donc à sa place d'origine.
  Future<void> setHidden(String playlistId, String trackId, {required bool hidden});

  /// Retire de la playlist les morceaux ajoutés depuis le dernier
  /// enregistrement (`added_since_save`) et renvoie leur nombre. Sans effet
  /// (0) pour [kAllImportedPlaylistId], qui contient toujours toute la
  /// bibliothèque.
  Future<int> discardAdditionsSinceSave(String playlistId);

  /// Associe manuellement un titre grisé à un morceau de la bibliothèque :
  /// il devient une entrée lisible à la même position. Sans effet sur la
  /// position si le morceau est déjà dans la playlist (le titre grisé est
  /// alors simplement retiré, une playlist ne contenant jamais deux fois le
  /// même morceau).
  Future<void> linkMissingEntry(int missingId, String trackId);

  /// Retire un titre grisé de la playlist.
  Future<void> removeMissingEntry(int missingId);

  Future<void> updateVibeStyle(String playlistId, VibePreset vibeStyle);

  /// Bascule la playlist sur `VibePreset.custom` et enregistre les couleurs
  /// de dégradé (2 minimum), la couleur d'accentuation explicite des boutons/
  /// éléments interactifs, l'effet de fond ([VibeCustomEffect]) et/ou l'image
  /// et la vidéo de fond choisies dans le Vibe Creator. `backgroundImagePath`/
  /// `backgroundVideoPath` vides retirent l'image/la vidéo (voir
  /// MasterPlayerScreen pour l'exclusivité mutuelle vidéo vs effet/image).
  Future<void> updateCustomVibe(
    String playlistId, {
    required List<Color> colors,
    required Color accentColor,
    required String backgroundImagePath,
    required VibeCustomEffect effect,
    required String backgroundVideoPath,
  });

  /// Renomme une playlist locale (menu "..." de Mon espace). Bloqué en amont
  /// dans l'UI pour les playlists système ([kAllImportedPlaylistId],
  /// [kLikedPlaylistId]) plutôt qu'ici, pour garder ce repository agnostique
  /// de la politique d'affichage.
  Future<void> renamePlaylist(String playlistId, String title);

  /// Supprime une playlist locale ainsi que ses liaisons `playlist_tracks`, ses
  /// titres grisés et sa place dans les carrousels —
  /// les morceaux eux-mêmes ne sont jamais supprimés (ils restent rattachés
  /// à [kAllImportedPlaylistId] et à leurs autres playlists). Même remarque
  /// que [renamePlaylist] sur les playlists système : à bloquer côté UI.
  Future<void> deletePlaylist(String playlistId);

  /// Pochette personnalisée (Design System — PlaylistCard) choisie depuis
  /// l'éditeur de playlist. [path] vide retire la pochette personnalisée et
  /// revient au visuel composite auto-généré (voir PlaylistCoverImage).
  Future<void> updateCoverImagePath(String playlistId, String path);

  /// Visibilité de la pochette dans le Player — exposé dans
  /// VibeCustomizerScreen pour toutes les Vibes.
  Future<void> updateShowCoverImage(String playlistId, bool showCoverImage);

  /// Image de la Vibe "Behind the window" (preset `neon`). [path] vide la
  /// retire. N'écrit QUE cette colonne : la Vibe personnalisée garde la sienne
  /// (`customBackgroundImagePath`) et le style de la playlist ne change pas.
  Future<void> updateWindowBackgroundImagePath(String playlistId, String path);

  /// Animation des néons de "Behind the window". N'écrit que cette colonne :
  /// le réglage survit à un changement de Vibe.
  Future<void> updateWindowAnimation(String playlistId, WindowAnimation animation);

  /// Pluie sur la vitre de "Behind the window". N'écrit que cette colonne.
  Future<void> updateWindowRain(String playlistId, bool rain);
}
