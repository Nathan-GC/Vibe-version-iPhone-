import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio_engine/player_controller.dart';
import '../../storage/database/app_database.dart';
import '../../../features/playlists/data/playlist_providers.dart';
import 'playlist_vibe_resolver.dart';
import 'vibe_engine.dart';

/// Playlist en cours de lecture, `null` s'il n'y en a pas. En changer démarre un
/// flux vide : la liste complète, déjà chargée, répond en attendant. Sans elle, le
/// Lecteur passait une image sans Vibe ni pochette de playlist.
final Provider<Playlist?> playingPlaylistProvider = Provider<Playlist?>((ref) {
  final String? id = ref.watch(playerControllerProvider.select((p) => p.currentPlaylistId));
  if (id == null) return null;
  final Playlist? listed =
      ref.watch(allPlaylistsProvider.select((all) => all.value?.where((p) => p.id == id).firstOrNull));
  return ref.watch(playlistByIdProvider(id)).value ?? listed;
});

/// Vibe de la playlist en cours de lecture. Elle n'habille que le Lecteur, sa
/// liste de lecture et la barre d'onglets posée dessus : le reste de l'app garde
/// l'identité choisie dans les Paramètres (voir `PlaylistApp`).
final Provider<VibeVisual?> activeVibeProvider =
    Provider<VibeVisual?>((ref) => ref.watch(playingPlaylistProvider)?.resolvedVibe);

/// Lecteur sans playlist (rien de lancé, ou base pas encore lue au démarrage) :
/// les couleurs de l'app, claires ou sombres comme elle.
VibeVisual neutralVibe(ColorScheme scheme) => VibeVisual(
      gradientColors: [scheme.surface, scheme.primaryContainer],
      accentColor: scheme.primary,
    );
