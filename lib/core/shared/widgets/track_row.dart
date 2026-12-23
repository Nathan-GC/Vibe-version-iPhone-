import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../storage/database/app_database.dart';
import 'fast_scrollbar.dart';
import 'track_cover.dart';

/// Sous-titre d'une ligne de titre : « Artiste, Artiste · Album ».
String trackSubtitle(List<String> artists, String album) =>
    [artists.join(', '), album].where((part) => part.isNotEmpty).join(' · ');

const double _titleSize = 16;
const double _titleHeight = 1.25;
const double _subtitleSize = 13;
const double _subtitleHeight = 1.35;
const double _trailingMaxWidth = 128;

double _lineHeight(TextScaler scaler, double size, double height) => (scaler.scale(size) * height).ceilToDouble();

/// LA ligne de titre de toute l'app : pochette, titre, « Artiste · Album ».
///
/// Sa hauteur est toujours [extentOf] : les listes de milliers de titres la
/// donnent à `itemExtent`. Avec un [trailing], la marge de droite vaut
/// [FastScrollbar.gutter] pour que la poignée de défilement ne le recouvre pas.
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.cover,
    this.onTap,
    this.onLongPress,
    this.leading,
    this.trailing,
    this.coverOverlay,
    this.isCurrent = false,
    this.dimmed = false,
    this.note,
    this.color,
  });

  /// Ligne d'un morceau de la bibliothèque.
  TrackRow.track(
    Track track, {
    super.key,
    this.onTap,
    this.onLongPress,
    this.leading,
    this.trailing,
    this.coverOverlay,
    this.isCurrent = false,
    this.dimmed = false,
    this.note,
    this.color,
  })  : title = track.title,
        subtitle = trackSubtitle(track.artists, track.album),
        cover = TrackCover(path: track.coverArtPath);

  final String title;
  final String subtitle;
  final Widget cover;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Avant la pochette : case à cocher, numéro.
  final Widget? leading;

  /// Après le texte : durée, bouton, poignée.
  final Widget? trailing;

  /// Par-dessus la pochette, sur un voile sombre : égaliseur du titre en cours.
  final Widget? coverOverlay;

  final bool isCurrent;

  /// Titre introuvable ou masqué : atténué, mais toujours cliquable.
  final bool dimmed;

  /// Mention ajoutée au sous-titre (« introuvable », « masqué »).
  final String? note;

  /// Couleur de tout le texte, sur un fond où celles du thème sont illisibles.
  final Color? color;

  /// Hauteur exacte d'une ligne pour l'échelle de texte courante : les deux
  /// lignes de texte plus 8 dp au-dessus et en dessous, 64 dp au minimum.
  static double extentOf(BuildContext context) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    return math.max(
      64,
      _lineHeight(scaler, _titleSize, _titleHeight) + _lineHeight(scaler, _subtitleSize, _subtitleHeight) + 16,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final TextScaler scaler = MediaQuery.textScalerOf(context);

    Color titleColor = color ?? (isCurrent ? scheme.primary : scheme.onSurface);
    Color subtitleColor = color?.withValues(alpha: 0.75) ?? scheme.onSurfaceVariant;
    if (dimmed) {
      titleColor = titleColor.withValues(alpha: 0.5);
      subtitleColor = subtitleColor.withValues(alpha: 0.5);
    }

    // titleMedium porte la police semi-grasse : changer le seul poids de
    // bodyLarge donnerait un faux gras (un fichier de police par graisse).
    final TextStyle titleStyle = ((isCurrent ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge)!).copyWith(
      fontSize: _titleSize,
      height: _titleHeight,
      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
      color: titleColor,
    );
    final TextStyle subtitleStyle = theme.textTheme.bodyMedium!.copyWith(
      fontSize: _subtitleSize,
      height: _subtitleHeight,
      color: subtitleColor,
    );

    final String? note = this.note;
    final String noteText = note == null ? '' : (subtitle.isEmpty ? note : ' · $note');

    // Strut forcé : un emoji ou un caractère d'une police de repli ne doit pas
    // changer la hauteur de la ligne.
    Widget line(String text, TextStyle style) => Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
          strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
        );

    Widget picture = cover;
    if (coverOverlay != null) {
      picture = Stack(
        alignment: Alignment.center,
        children: [
          picture,
          Positioned.fill(
            child: ClipRRect(
              borderRadius: const BorderRadius.all(Radius.circular(4)),
              child: ColoredBox(
                // Assez dense pour que la note d'une pochette absente ne brouille pas
                // l'égaliseur.
                color: Colors.black.withValues(alpha: 0.7),
                child: Center(
                    child: IconTheme.merge(data: const IconThemeData(color: Colors.white), child: coverOverlay!)),
              ),
            ),
          ),
        ],
      );
    }
    if (dimmed) picture = Opacity(opacity: 0.45, child: picture);

    final bool actionable = onTap != null || onLongPress != null;

    final Widget body = Semantics(
      container: true,
      excludeSemantics: true,
      label: [title, '$subtitle$noteText', if (isCurrent) 'en cours de lecture']
          .where((part) => part.isNotEmpty)
          .join(', '),
      button: actionable,
      enabled: actionable ? true : (dimmed ? false : null),
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        height: double.infinity,
        child: Row(
          children: [
            picture,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(height: _lineHeight(scaler, _titleSize, _titleHeight), child: line(title, titleStyle)),
                  SizedBox(
                    height: _lineHeight(scaler, _subtitleSize, _subtitleHeight),
                    child: note == null
                        ? line(subtitle, subtitleStyle)
                        // La mention garde sa place : c'est le sous-titre qui
                        // se raccourcit.
                        : LayoutBuilder(
                            builder: (context, constraints) => Row(
                              children: [
                                Flexible(child: line(subtitle, subtitleStyle)),
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                                  child: line(noteText, subtitleStyle.copyWith(fontStyle: FontStyle.italic)),
                                ),
                              ],
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        // La sémantique est portée par le bloc pochette + texte, pour que les
        // contrôles de part et d'autre restent des nœuds à part.
        excludeFromSemantics: true,
        child: SizedBox(
          height: extentOf(context),
          child: Padding(
            padding: EdgeInsets.only(
              left: leading == null ? 16 : 4,
              right: trailing == null ? 16 : FastScrollbar.gutter,
            ),
            child: Row(
              children: [
                if (leading != null) ...[
                  // Même largeur pour un numéro que pour une case : les
                  // pochettes restent alignées d'un écran à l'autre.
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 48),
                    child: Center(widthFactor: 1, child: Semantics(container: true, child: leading)),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(child: body),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  Semantics(
                    container: true,
                    // Borné : une durée en texte géant rétrécit au lieu de
                    // faire déborder la ligne.
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: _trailingMaxWidth),
                      child: FittedBox(fit: BoxFit.scaleDown, child: trailing),
                    ),
                  )
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
