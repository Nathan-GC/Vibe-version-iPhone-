import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:playlist_app/core/audio_engine/player_controller.dart';
import 'package:playlist_app/core/storage/database/app_database.dart';
import 'package:playlist_app/core/theme/vibe_engine/active_vibe_provider.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_engine.dart';
import 'package:playlist_app/core/theme/vibe_engine/vibe_readability.dart';
import 'package:playlist_app/features/playlists/data/playlist_providers.dart';

import '../../shared/widgets/track_fixture.dart';

class _Player extends PlayerController {
  @override
  PlayerSnapshot build() => const PlayerSnapshot(status: PlaybackStatus.idle);

  void playlist(String? id) => state = PlayerSnapshot(status: PlaybackStatus.idle, currentPlaylistId: id);
}

void main() {
  late StreamController<Playlist?> own;
  late ProviderContainer container;

  setUp(() {
    own = StreamController<Playlist?>();
    container = ProviderContainer(overrides: [
      playerControllerProvider.overrideWith(_Player.new),
      playlistByIdProvider.overrideWith((ref, id) => own.stream),
      allPlaylistsProvider.overrideWith((ref) => Stream.value([fakePlaylist('p1', VibePreset.retro)])),
    ]);
    // Sans attendre : fermé sans jamais avoir été écouté, il ne répondrait pas.
    addTearDown(() => unawaited(own.close()));
    addTearDown(container.dispose);
    container.listen(activeVibeProvider, (_, __) {});
  });

  Future<VibeVisual?> vibe() async {
    await Future<void>.delayed(Duration.zero);
    return container.read(activeVibeProvider);
  }

  void play(String? id) => (container.read(playerControllerProvider.notifier) as _Player).playlist(id);

  test('no playlist, no vibe', () async {
    expect(await vibe(), isNull);
    play('inconnue');
    expect(await vibe(), isNull);
  });

  test('the list, already loaded, answers before the stream of the playlist, which then wins', () async {
    play('p1');
    expect((await vibe())?.preset, VibePreset.retro);
    own.add(fakePlaylist('p1', VibePreset.organic));
    expect((await vibe())?.preset, VibePreset.organic);
  });

  test('without a playlist the player wears the colours of the app, light or dark, with no veil', () {
    for (final Brightness brightness in Brightness.values) {
      for (final Color accent in [Colors.green, Colors.yellow, Colors.purple]) {
        final ColorScheme scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
        final VibeVisual neutral = neutralVibe(scheme);
        expect(neutral.gradientColors.map(ThemeData.estimateBrightnessForColor), everyElement(brightness));
        final colors = playerColors(neutral, scheme.surface);
        expect(colors.text, scheme.primary, reason: '$accent $brightness');
        expect(colors.veil.a, 0, reason: '$accent $brightness');
      }
    }
  });
}
