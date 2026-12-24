import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/playlists/data/playlist_providers.dart';
import '../../../features/playlists/domain/playlist_summary.dart';
import '../../identity/track_search.dart';
import '../../storage/database/app_database.dart';
import '../../theme/design_system/app_spacing.dart';
import 'fast_scrollbar.dart';
import 'list_search_field.dart';
import 'playlist_card.dart';
import 'playlist_cover_image.dart';
import 'state_message.dart';

/// Contenu d'une feuille qui liste des playlists : titre, recherche dès que la
/// liste est longue, barre de défilement à saisir.
class PlaylistListSheet extends StatefulWidget {
  const PlaylistListSheet({
    super.key,
    required this.title,
    required this.playlists,
    required this.itemBuilder,
    this.header,
  });

  final String title;

  /// Nul pendant le chargement.
  final List<Playlist>? playlists;
  final Widget Function(Playlist playlist) itemBuilder;

  /// Ligne avant les playlists, que la recherche ne cache pas.
  final Widget? header;

  @override
  State<PlaylistListSheet> createState() => _PlaylistListSheetState();
}

class _PlaylistListSheetState extends State<PlaylistListSheet> {
  final TextEditingController _search = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<Playlist> all = widget.playlists ?? const [];
    final bool searchable = all.length >= kSearchFieldMinTracks;
    final matches = trackSearchMatcher(_search.text);
    final List<Playlist> shown = !searchable ? all : all.where((p) => matches(p.title, const [])).toList();
    final Widget? header = widget.header;
    final int before = header == null ? 0 : 1;
    // Avec un en-tête, une liste vide se comprend sans message.
    final bool nothing = shown.isEmpty && (all.isNotEmpty || (header == null && widget.playlists != null));

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      // Avec la recherche, hauteur fixe : la feuille ne rétrécit pas à chaque lettre.
      child: FractionallySizedBox(
        heightFactor: searchable ? 0.9 : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.m, 0, AppSpacing.m, AppSpacing.s),
              child: Semantics(
                header: true,
                child: Text(
                  widget.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
            ),
            if (searchable)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpacing.m, AppSpacing.xs, AppSpacing.m, AppSpacing.s),
                child: ListSearchField(
                  controller: _search,
                  results: _scrollController,
                  hintText: 'Rechercher une playlist',
                  onChanged: (_) => setState(() {}),
                ),
              ),
            Flexible(
              child: FastScrollbar(
                controller: _scrollController,
                child: ListView.builder(
                  controller: _scrollController,
                  shrinkWrap: !searchable,
                  // Une marge donnée remplace celle de la barre système.
                  padding: EdgeInsets.only(bottom: AppSpacing.m + MediaQuery.paddingOf(context).bottom),
                  itemCount: before + shown.length + (nothing ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (header != null && index == 0) return header;
                    if (nothing) {
                      return all.isEmpty
                          ? const StateMessage(icon: Icons.queue_music, message: 'Tu n\'as pas encore de playlist.')
                          : const StateMessage(icon: Icons.search_off, message: 'Aucune playlist ne correspond.');
                    }
                    return widget.itemBuilder(shown[index - before]);
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Une playlist dans une liste : pochette, titre, nombre de titres. Avec une case
/// à cocher si [checked] est donné, sinon un simple appui.
class PlaylistRow extends ConsumerWidget {
  const PlaylistRow({super.key, required this.playlist, this.note, this.checked, this.onChanged, this.onTap});

  final Playlist playlist;

  /// Ajouté au nombre de titres.
  final String? note;
  final bool? checked;
  final ValueChanged<bool>? onChanged;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlaylistSummary? summary = ref.watch(playlistSummary(playlist.id));
    const EdgeInsets padding = EdgeInsets.only(left: AppSpacing.m, right: FastScrollbar.gutter);
    final Widget cover = ExcludeSemantics(
      child: SizedBox.square(
        dimension: 48,
        child: PlaylistCoverImage(playlist: playlist, borderRadius: const BorderRadius.all(Radius.circular(4))),
      ),
    );
    final Widget title = Text(playlist.title, maxLines: 2, overflow: TextOverflow.ellipsis);
    final Widget subtitle = Text(
      [if (summary != null) playlistSummaryLabel(summary), if (note != null) note!].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    if (checked == null) {
      return ListTile(contentPadding: padding, leading: cover, title: title, subtitle: subtitle, onTap: onTap);
    }
    final ValueChanged<bool>? onChanged = this.onChanged;
    return CheckboxListTile(
      value: checked,
      onChanged: onChanged == null ? null : (value) => onChanged(value ?? false),
      contentPadding: padding,
      secondary: cover,
      title: title,
      subtitle: subtitle,
    );
  }
}
