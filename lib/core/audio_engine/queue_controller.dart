import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../storage/database/app_database.dart';
import '../storage/database/coalesced_watch.dart';
import '../storage/database/database_provider.dart';
import '../storage/database/track_repository.dart';

final NotifierProvider<QueueController, List<Track>> queueControllerProvider =
    NotifierProvider<QueueController, List<Track>>(QueueController.new);

/// File de lecture, en mémoire. Elle garde les titres, pas seulement leurs
/// identifiants : elle s'affiche sans attendre la base, et un titre qui en sort
/// pendant l'écoute ne décale pas les autres.
class QueueController extends Notifier<List<Track>> {
  /// Ordre à retrouver en quittant le mode Aléatoire ; null hors de ce mode.
  List<Track>? get ordered => _ordered;
  List<Track>? _ordered;

  @override
  List<Track> build() => const [];

  /// Remplace toute la file (playlist lancée, session retrouvée).
  void restore(List<Track> tracks, {List<Track>? ordered}) {
    _ordered = ordered;
    state = [...tracks];
  }

  /// Titres sortis de la bibliothèque : retirés de la file ET de l'ordre
  /// d'origine, que [unshuffle] ne les ramène pas.
  void removeIds(Set<String> trackIds) {
    List<Track> without(List<Track> tracks) => [
          for (final Track track in tracks)
            if (!trackIds.contains(track.id)) track,
        ];
    if (_ordered case final List<Track> ordered) _ordered = without(ordered);
    state = without(state);
  }

  /// Mélange la file. [keepFirst] (le titre en cours) passe en tête.
  void shuffle({String? keepFirst}) {
    final List<Track> before = _ordered = state;
    state = [
      for (final Track track in before)
        if (track.id == keepFirst) track,
      ...[
        for (final Track track in before)
          if (track.id != keepFirst) track,
      ]..shuffle(),
    ];
  }

  void unshuffle() {
    if (_ordered case final List<Track> ordered) state = ordered;
    _ordered = null;
  }
}

/// Titres de la file tels que la base les connaît maintenant.
final _queueRowsProvider = StreamProvider.autoDispose<Map<String, Track>>((ref) {
  final List<String> ids = [for (final Track track in ref.watch(queueControllerProvider)) track.id];
  final AppDatabase db = ref.watch(appDatabaseProvider);
  final TrackRepository repository = ref.watch(trackRepositoryProvider);
  return watchCoalesced(db.tableUpdates(TableUpdateQuery.onTable(db.tracks)), () => repository.findByIds(ids));
});

/// La file à afficher, dans l'ordre joué : un titre corrigé depuis le lancement
/// y porte son nouveau nom.
final queueTracksProvider = Provider.autoDispose<List<Track>>((ref) {
  final Map<String, Track> now = ref.watch(_queueRowsProvider).value ?? const {};
  return [for (final Track track in ref.watch(queueControllerProvider)) now[track.id] ?? track];
});
