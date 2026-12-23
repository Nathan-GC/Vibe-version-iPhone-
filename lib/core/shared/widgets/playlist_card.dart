import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/carousels/data/artist_playlist_providers.dart';
import '../../../features/playlists/data/playlist_providers.dart';
import '../../../features/playlists/domain/playlist_editor_entry.dart';
import '../../audio_engine/player_controller.dart';
import '../../navigation/open_player.dart';
import '../../storage/database/app_database.dart';
import '../../theme/design_system/app_spacing.dart';
import '../../theme/design_system/vibe_design_system.dart';
import 'playlist_cover_image.dart';

// Playlists dont le lancement est en cours : un double tap rapide (fréquent
// maintenant que l'appui simple lance directement la lecture) ne doit pas
// relancer deux fois la même playlist depuis le début.
final Set<String> _launchingPlaylistIds = {};

/// Lecture immédiate d'une playlist (appui simple sur une carte ou une ligne
/// de playlist, voir la convention de gestes de [PlaylistCard]) puis bascule
/// sur le Lecteur. Les titres grisés (import JSON sans morceau local) sont
/// exclus par `fetchOrderedTracks` : le lecteur les saute. Rien de lisible
/// (playlist vide ou entièrement grisée) : un message l'indique et
/// rappelle que l'appui long ouvre l'éditeur — plutôt qu'un tap sans aucun
/// effet visible, qui ressemblerait à un geste non pris en compte.
Future<void> playPlaylistAndNavigate(BuildContext context, WidgetRef ref, Playlist playlist) async {
  if (!_launchingPlaylistIds.add(playlist.id)) return;
  try {
    // Le contenu d'une playlist d'artiste suit la bibliothèque : à jour avant de jouer.
    if (playlist.artistKey != null) await ref.read(artistPlaylistRepositoryProvider).sync(playlist.id);
    final List<Track> tracks = await ref.read(playlistRepositoryProvider).fetchOrderedTracks(playlist.id);
    if (tracks.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          // Vide, ou uniquement des titres importés introuvables (grisés).
          SnackBar(content: Text('"${playlist.title}" n\'a aucun titre lisible — appui long pour l\'éditer.')),
        );
      }
      return;
    }
    await ref.read(playerControllerProvider.notifier).playPlaylist(playlist.id, tracks);
    if (context.mounted) openPlayer(context, ref);
  } finally {
    _launchingPlaylistIds.remove(playlist.id);
  }
}

/// Sous-titre d'une playlist : « 12 titres », « 12 titres · 3 introuvables ».
/// Les titres masqués ne comptent pas, ni l'auteur ni la version n'apparaissent.
String playlistCountLabel(List<PlaylistEditorEntry> entries) {
  final int missing = entries.where((e) => e.isMissing).length;
  final int count = entries.where((e) => !e.isMissing && !e.hidden).length;
  return '$count titre${count > 1 ? 's' : ''}'
      '${missing > 0 ? ' · $missing introuvable${missing > 1 ? 's' : ''}' : ''}';
}

const double _titleHeight = 1.25;
const double _subtitleHeight = 1.35;

double _lineHeight(TextScaler scaler, TextStyle style, double height) =>
    (scaler.scale(style.fontSize!) * height).ceilToDouble();

/// En grand texte, un titre ou « · 3 introuvables » ne tient plus sur une ligne.
int _lines(TextScaler scaler) => scaler.scale(10) > 13 ? 2 : 1;

/// Carte verticale d'une playlist (Design System, charte Spotify) : pochette
/// carrée en haut, titre en gras et sous-titre gris en dessous.
///
/// Gestes, les mêmes dans tous les carrousels :
///  - appui simple = LECTURE immédiate ([onTap], en pratique
///    [playPlaylistAndNavigate]) ;
///  - appui long = page d'édition ([onLongPress]).
/// Pendant la modification d'un carrousel, les deux sont nuls : l'appui ne
/// lance rien et maintenir une carte la déplace.
///
/// Une seule zone tactile (un seul InkWell).
class PlaylistCard extends StatelessWidget {
  const PlaylistCard({
    super.key,
    required this.playlist,
    required this.onTap,
    this.onLongPress,
    this.subtitle,
    this.width = defaultWidth,
  });

  static const double defaultWidth = 152;

  final Playlist playlist;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Remplace le nombre de titres (carrousels d'artistes).
  final String? subtitle;
  final double width;

  /// Hauteur d'une carte à l'échelle de texte courante, pour les listes
  /// horizontales : en dur, elle débordait en grand texte.
  static double heightOf(BuildContext context, {double width = defaultWidth}) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final TextTheme theme = Theme.of(context).textTheme;
    final double text = _lineHeight(scaler, theme.titleMedium!, _titleHeight) +
        _lineHeight(scaler, theme.bodySmall!, _subtitleHeight);
    return width + AppSpacing.s + 2 + text * _lines(scaler);
  }

  @override
  Widget build(BuildContext context) {
    final TextTheme theme = Theme.of(context).textTheme;
    final int lines = _lines(MediaQuery.textScalerOf(context));
    final TextStyle titleStyle = theme.titleMedium!.copyWith(height: _titleHeight);
    final TextStyle subtitleStyle = theme.bodySmall!.copyWith(height: _subtitleHeight);

    // Strut forcé : un emoji ou un caractère d'une police de repli ne doit pas
    // dépasser la hauteur annoncée par [heightOf].
    Widget text(String value, TextStyle style) => Text(
          value,
          maxLines: lines,
          overflow: TextOverflow.ellipsis,
          style: style,
          strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
        );

    return SizedBox(
      width: width,
      child: InkWell(
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.card)),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: PlaylistCoverImage(playlist: playlist),
            ),
            const SizedBox(height: AppSpacing.s),
            text(playlist.title, titleStyle),
            const SizedBox(height: 2),
            Consumer(
              builder: (context, ref, _) {
                // Flux pas encore chargé : rien, plutôt qu'un « 0 titre » un instant.
                final List<PlaylistEditorEntry>? entries =
                    subtitle == null ? ref.watch(playlistEditorEntriesProvider(playlist.id)).value : null;
                return text(subtitle ?? (entries == null ? '' : playlistCountLabel(entries)), subtitleStyle);
              },
            ),
          ],
        ),
      ),
    );
  }
}
