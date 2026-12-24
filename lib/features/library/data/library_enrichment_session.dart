import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/diagnostics/error_journal.dart';
import '../../../core/storage/database/track_enricher.dart';
import '../../../core/storage/database/track_repository.dart';
import '../../settings/data/auto_enrich_preference.dart';
import 'library_enrichment_runner.dart';
import 'library_providers.dart' show trackAutoEnricherProvider;

/// Avancement de la passe d'enrichissement en cours, ou de la dernière.
class LibraryEnrichmentState {
  const LibraryEnrichmentState({
    this.running = false,
    this.stopRequested = false,
    this.stoppedForNetwork = false,
    this.pass = 1,
    this.maxPasses = 1,
    this.done = 0,
    this.total = 0,
  });

  final bool running;

  /// « Arrêter » demandé : la passe finit le titre en cours.
  final bool stopRequested;
  final bool stoppedForNetwork;
  final int pass;
  final int maxPasses;

  /// Titres traités sur [total], dans la passe [pass].
  final int done;
  final int total;

  LibraryEnrichmentState copyWith({
    bool? running,
    bool? stopRequested,
    bool? stoppedForNetwork,
    int? pass,
    int? done,
    int? total,
  }) {
    return LibraryEnrichmentState(
      running: running ?? this.running,
      stopRequested: stopRequested ?? this.stopRequested,
      stoppedForNetwork: stoppedForNetwork ?? this.stoppedForNetwork,
      pass: pass ?? this.pass,
      maxPasses: maxPasses,
      done: done ?? this.done,
      total: total ?? this.total,
    );
  }
}

/// La seule passe d'enrichissement de l'app : elle vit hors des écrans, qui la
/// suivent, la lancent et l'arrêtent.
class LibraryEnrichmentSession extends Notifier<LibraryEnrichmentState> {
  /// Se termine avec la passe en cours.
  late Completer<void> _idle;

  /// Nombre de « Arrêter » : une passe en file n'y survit pas.
  int _stops = 0;

  @override
  LibraryEnrichmentState build() => const LibraryEnrichmentState();

  /// Enrichit les titres « À enrichir » de la base ([only] : parmi ceux-là
  /// seulement) avec [enricher] (par défaut iTunes puis MusicBrainz).
  /// [automatic] : passe que personne n'a demandée — un seul essai par titre, et
  /// le réglage « Enrichissement automatique » est relu avant chacun.
  ///
  /// Une seule passe à la fois : [queue] fait attendre celle en cours plutôt que
  /// d'abandonner.
  ///
  /// `null` : une passe tourne déjà (sans [queue]), « Arrêter » a vidé la file,
  /// le réglage l'interdit, ou la base a échoué. Ne lève jamais.
  Future<LibraryEnrichmentResult?> start({
    TrackEnricher? enricher,
    bool automatic = false,
    Set<String>? only,
    bool queue = false,
  }) async {
    final int stops = _stops;
    while (state.running) {
      if (!queue) return null;
      await _idle.future;
      if (!ref.mounted || stops != _stops) return null;
    }
    final Completer<void> idle = _idle = Completer<void>();
    final int maxPasses = automatic ? 1 : 3;
    state = LibraryEnrichmentState(running: true, maxPasses: maxPasses);
    try {
      if (automatic && !await AutoEnrichPreference.isEnabled()) return null;
      final LibraryEnrichmentRunner runner = LibraryEnrichmentRunner(
        repository: ref.read(trackRepositoryProvider),
        enricher: enricher ?? ref.read(trackAutoEnricherProvider),
        maxPasses: maxPasses,
        only: only,
      );
      int index = 0;
      final LibraryEnrichmentResult result = await runner.run(
        onProgress: (pass, i, passSize) {
          index = i;
          if (ref.mounted) state = state.copyWith(pass: pass, done: i - 1, total: passSize);
        },
        keepGoing: () async =>
            ref.mounted && !state.stopRequested && (!automatic || await AutoEnrichPreference.isEnabled()),
      );
      if (ref.mounted) state = state.copyWith(done: index, stoppedForNetwork: result.stoppedForNetwork);
      return result;
    } catch (error, stack) {
      recordError('Enrichissement', error, stack);
      return null;
    } finally {
      if (ref.mounted) state = state.copyWith(running: false, stopRequested: false);
      idle.complete();
    }
  }

  void stop() {
    if (!state.running) return;
    _stops++;
    state = state.copyWith(stopRequested: true);
  }
}

final NotifierProvider<LibraryEnrichmentSession, LibraryEnrichmentState> libraryEnrichmentSessionProvider =
    NotifierProvider<LibraryEnrichmentSession, LibraryEnrichmentState>(LibraryEnrichmentSession.new);
