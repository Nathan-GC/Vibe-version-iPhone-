import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../carousels/data/artist_playlist_providers.dart';
import '../../../discovery/presentation/artist_profile_screen.dart';

/// Page « Artiste » d'une playlist d'artiste. Construite seulement quand on
/// l'ouvre : c'est ce geste qui autorise à aller en ligne (D18).
class EditorArtistTab extends ConsumerStatefulWidget {
  const EditorArtistTab({super.key, required this.playlistId, required this.artistName});

  final String playlistId;
  final String artistName;

  @override
  ConsumerState<EditorArtistTab> createState() => _EditorArtistTabState();
}

class _EditorArtistTabState extends ConsumerState<EditorArtistTab> with AutomaticKeepAliveClientMixin {
  // Gardée en vie : filtre, tri et position survivent à un aller-retour.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(ref.read(artistPlaylistRepositoryProvider).loadReleaseDates(widget.playlistId, requested: true));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ArtistProfileView(artistName: widget.artistName);
  }
}
