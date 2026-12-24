import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../../identity/track_match_key.dart' show normalizeArtistName, normalizeTrackTitle;
import '../../shared/text/title_cleaner.dart';
import '../../storage/database/release_date.dart';
import '../../storage/metadata_extractor/artist_name_normalizer.dart';
import '../app_dio.dart';
import 'itunes_artwork.dart';
import 'label_cleaner.dart';
import 'online_album_result.dart';
import 'online_result_ranker.dart';
import 'online_track_result.dart';

// Ce qui sépare les noms d'un crédit à plusieurs (« A & B », « A, B feat. C »).
// Ni « / » (AC/DC) ni « and » (Florence and the Machine).
final RegExp _creditSeparators = RegExp(r'\s*[,&;]|\s+[\(\[]?(?:feat|ft|featuring|vs|x)\b', caseSensitive: false);

/// Artiste reconnu (P5) : [credit] est [artistName], ou commence par lui suivi
/// d'autres noms — jamais un simple préfixe (« Queen Naija » n'est pas Queen).
/// « Earth, Wind & Fire » passe aussi pour « Earth » : rien ne le distingue d'un
/// crédit à plusieurs, c'est le titre identique qui tranche.
bool isCreditedArtist(String credit, String artistName) {
  final String key = ArtistNameNormalizer.normalizeForGrouping(artistName);
  bool isArtist(String name) => ArtistNameNormalizer.normalizeForGrouping(name) == key;
  return isArtist(credit) || _creditSeparators.allMatches(credit).any((m) => isArtist(credit.substring(0, m.start)));
}

// « Titre - Remastered 2011 », « Titre - Live at Wembley » : l'écriture de
// Spotify, donc des fichiers spotdl. iTunes met la même mention entre parenthèses.
final RegExp _dashedEdition = RegExp(
  r'\s+-\s+(?=[^-]*\b(?:remaster(?:ed)?|remix|mix|live|mono|stereo|edit|version|acoustic|acoustique|instrumental|demo)\b).*$',
  caseSensitive: false,
);

/// Clé « même titre » : le titre normalisé sans mention d'édition ni de version
/// (à comparer à part), ou brut s'il est entièrement entre parenthèses (une clé
/// vide confondrait tous ces titres).
String songTitleKey(String title) {
  final String normalized = normalizeTrackTitle(title.replaceFirst(_dashedEdition, ''));
  return normalized.isEmpty ? title.trim().toLowerCase() : normalized;
}

/// Recherche publique de morceaux via l'API iTunes Search (`entity=song`,
/// sans clé requise) — utilisé par la recherche unifiée (Étape 4) quand
/// aucun résultat local n'existe, et par le moteur de suggestions globales.
///
/// Une seule instance dans l'app (`metadataApiClientProvider`) : c'est elle qui
/// tient le débit, tous appelants confondus.
///
/// Partout, `retryOnFailure: false` veut dire « quelqu'un attend devant
/// l'écran » : une seule tentative, qui passe devant les demandes de fond.
class MetadataApiClient {
  MetadataApiClient({Dio? dio, DateTime Function()? now, Future<void> Function(Duration duration)? wait})
      : _dio = dio ?? createAppDio(),
        _now = now ?? DateTime.now,
        _wait = wait ?? Future<void>.delayed;

  final Dio _dio;
  final DateTime Function() _now;
  final Future<void> Function(Duration duration) _wait;

  // Nombre de tentatives et délais entre elles pour les échecs réseau
  // transitoires (timeout, coupure Wi-Fi/passage en 4G) — sans clé API,
  // aucune garantie de quota ni de SLA, et sur un vrai réseau mobile un aléa
  // isolé est courant. Sans retry, une seule requête malchanceuse se
  // traduisait par un morceau jamais enrichi (ou un "Connexion impossible"
  // dans l'éditeur manuel) alors qu'un simple nouvel essai aurait suffi. La
  // vitesse n'est pas la priorité ici : mieux vaut attendre que rater un
  // enrichissement possible.
  static const int _maxAttempts = 4;
  static const List<Duration> _retryDelays = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  // Délais bien plus longs, dédiés au blocage de débit iTunes (403 ou 429) —
  // vérifié empiriquement : ce blocage dure largement plus de 3 minutes une
  // fois déclenché (contrairement à un simple aléa réseau, retombé en
  // quelques secondes), et surtout il touche TOUTES les requêtes suivantes
  // tant qu'il n'est pas retombé, y compris des tentatives manuelles sans
  // rapport dans l'éditeur de métadonnées. D'où aussi
  // [_minIntervalBetweenRequests] ci-dessous, bien plus prudent qu'un simple
  // évitement réactif : mieux vaut espacer les requêtes en amont que risquer
  // de multiplier les 403 en aval.
  static const List<Duration> _rateLimitRetryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(minutes: 2),
    Duration(minutes: 4),
  ];

  // Espacement minimal entre deux requêtes iTunes, tous appelants confondus
  // (recherche unifiée, autocomplétion, enrichissement...) — l'API publique
  // sans clé n'a pas de quota documenté, mais une rafale (observée
  // empiriquement pendant les tests de cette fonctionnalité : quelques
  // dizaines de requêtes rapprochées suffisent) déclenche un blocage 403 qui
  // persiste ensuite plusieurs minutes et invalide le reste du lot en cours.
  // Volontairement prudent (3s, ~20 req/min) plutôt que rapide : la vitesse
  // n'est pas la priorité, éviter le blocage en cascade l'est.
  static const Duration _minIntervalBetweenRequests = Duration(seconds: 3);

  // Rafale tolérée : la recherche d'enrichissement interroge les catalogues
  // US et FR EN MÊME TEMPS (TrackAutoEnricher) — au plus [_burst] requêtes par
  // fenêtre de `_burst × 3 s`, soit le même débit moyen (~20 req/min).
  static const int _burst = 2;

  /// Instants des [_burst] derniers envois.
  final List<DateTime> _recentSends = [];

  /// Demandes en attente d'envoi : l'écran d'abord, le fond ensuite.
  final List<Completer<void>> _screenQueue = [];
  final List<Completer<void>> _backgroundQueue = [];
  bool _dispatching = false;

  /// `cancelToken` : annule la requête HTTP précédente encore en vol quand
  /// l'utilisateur retape avant qu'elle n'ait répondu (autocomplétion —
  /// évite d'afficher une réponse obsolète après une réponse plus récente).
  ///
  /// `retryOnFailure` (défaut `true`) : reprises patientes en cas d'échec, pour
  /// le travail de fond (jusqu'à plusieurs minutes sur un blocage de débit).
  ///
  /// `country` (code de store à deux lettres, ex. `US`/`FR`) : envoyé tel quel
  /// en paramètre `country` quand il est renseigné. iTunes interroge par
  /// défaut le catalogue `US` ; un morceau absent de ce store (ou présent
  /// avec une pochette/métadonnée différente) peut exister dans un autre,
  /// d'où la possibilité d'en choisir un (voir `TrackAutoEnricher`). `null` :
  /// paramètre omis, comportement inchangé pour les autres appelants.
  Future<List<OnlineTrackResult>> search(
    String query, {
    int limit = 15,
    CancelToken? cancelToken,
    bool retryOnFailure = true,
    String? country,
  }) async {
    if (query.trim().isEmpty) return const [];

    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/search',
      queryParameters: {'term': query, 'entity': 'song', 'limit': limit, if (country != null) 'country': country},
      cancelToken: cancelToken,
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    return results.map((raw) => _mapResult(raw as Map<String, dynamic>)).toList();
  }

  /// Recherche combinant artiste et titre saisis séparément (Éditeur de
  /// métadonnées, recherche iTunes) — construit le terme selon ce qui est
  /// réellement renseigné plutôt que d'exiger une chaîne déjà combinée par
  /// l'appelant, puis reclasse les résultats pour remonter en tête les
  /// correspondances artiste+titre les plus plausibles (voir
  /// [OnlineResultRanker] : la recherche `term` reste un texte libre côté
  /// iTunes, sa pertinence interne ne priorise pas forcément les deux à la
  /// fois).
  ///
  /// `media=music` explicite en plus de `entity=song` : sans lui, une requête
  /// ambiguë (un titre qui ressemble à un nom de film/podcast, par exemple)
  /// peut faire dériver la recherche hors du catalogue musical.
  ///
  /// `term` n'est volontairement PAS ré-encodé ici (pas de
  /// `Uri.encodeComponent`) : `queryParameters` fait déjà cet encodage côté
  /// Dio en construisant l'URL — l'appliquer une seconde fois encoderait le
  /// "%" lui-même et casserait la requête (double encodage : un espace
  /// deviendrait "%2520" au lieu de "%20").
  Future<List<OnlineTrackResult>> searchByArtistAndTitle({
    String? artist,
    String? title,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    final String trimmedArtist = (artist ?? '').trim();
    final String trimmedTitle = (title ?? '').trim();
    final String term = [trimmedArtist, trimmedTitle].where((part) => part.isNotEmpty).join(' ');
    if (term.isEmpty) return const [];

    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/search',
      queryParameters: {'term': term, 'media': 'music', 'entity': 'song', 'limit': limit},
      cancelToken: cancelToken,
      // L'éditeur seul l'appelle, sous les yeux de quelqu'un.
      retryOnFailure: false,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    final List<OnlineTrackResult> mapped = results.map((raw) => _mapResult(raw as Map<String, dynamic>)).toList();

    return OnlineResultRanker.rankByRelevance(mapped, artist: trimmedArtist, title: trimmedTitle);
  }

  /// Morceaux les plus pertinents d'un artiste ("Morceaux populaires", Profil
  /// Artiste) — `attribute=artistTerm` biaise la recherche vers le champ
  /// artiste, mais reste un texte libre côté iTunes : un titre d'album/morceau
  /// qui contient juste le nom de l'artiste peut matcher chez un artiste
  /// homonyme différent (vérifié empiriquement, ex. "Queen" en single de
  /// Loren Gray) — d'où le filtre exact ci-dessous plutôt qu'une confiance
  /// aveugle dans la réponse de l'API.
  Future<List<OnlineTrackResult>> searchByArtist(
    String artistName, {
    int limit = 10,
    bool retryOnFailure = true,
  }) async {
    if (artistName.trim().isEmpty) return const [];

    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/search',
      queryParameters: {'term': artistName, 'entity': 'song', 'attribute': 'artistTerm', 'limit': limit},
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    return results
        .cast<Map<String, dynamic>>()
        .map(_mapResult)
        .where((result) => isCreditedArtist(result.artist, artistName))
        .toList();
  }

  /// Titres rattachés à l'artiste [artistId] (200 au plus, dans le désordre) :
  /// ceux où il n'est qu'invité sont compris, à l'appelant de trier.
  Future<List<OnlineTrackResult>> lookupArtistSongs(
    int artistId, {
    bool retryOnFailure = true,
  }) async {
    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/lookup',
      queryParameters: {'id': artistId, 'entity': 'song', 'limit': 200},
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    return results
        .cast<Map<String, dynamic>>()
        .where((json) => json['wrapperType'] == 'track')
        .map(_mapResult)
        .toList();
  }

  /// Fiche `musicArtist` au nom exact [artistName] (accents et ponctuation à
  /// part), pour son genre — `null` quand iTunes n'a qu'un homonyme approchant.
  Future<({String? genre})?> searchArtist(String artistName, {bool retryOnFailure = true}) async {
    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/search',
      queryParameters: {'term': artistName, 'entity': 'musicArtist', 'limit': 5},
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    for (final Map<String, dynamic> json in results.cast<Map<String, dynamic>>()) {
      if (_isExactArtist(json, artistName)) return (genre: json['primaryGenreName'] as String?);
    }
    return null;
  }

  /// Discographie complète d'un artiste ("Discographie & Albums", Profil
  /// Artiste) — mêmes réserves sur `attribute=artistTerm` que [searchByArtist].
  Future<List<OnlineAlbumResult>> searchAlbumsByArtist(
    String artistName, {
    int limit = 20,
    bool retryOnFailure = true,
  }) async {
    if (artistName.trim().isEmpty) return const [];

    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/search',
      queryParameters: {'term': artistName, 'entity': 'album', 'attribute': 'artistTerm', 'limit': limit},
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    return results
        .cast<Map<String, dynamic>>()
        // Sans identifiant, l'album ne s'ouvre pas : il ne doit pas vider la liste.
        .where((json) => json['collectionId'] is int && _isExactArtist(json, artistName))
        .map(_mapAlbum)
        .toList();
  }

  /// Morceaux d'un album via `/lookup` (id de collection connu, voir
  /// [OnlineAlbumResult.collectionId]) — `results[0]` est la collection
  /// elle-même, les morceaux suivent, dans le même format que `entity=song`.
  Future<List<OnlineTrackResult>> fetchCollectionTracks(
    int collectionId, {
    bool retryOnFailure = true,
  }) async {
    final Response<String> response = await _getWithRetry(
      'https://itunes.apple.com/lookup',
      queryParameters: {'id': collectionId, 'entity': 'song'},
      retryOnFailure: retryOnFailure,
    );

    final Map<String, dynamic> body = jsonDecode(response.data ?? '{}') as Map<String, dynamic>;
    final List<dynamic> results = body['results'] as List<dynamic>? ?? const [];
    return results
        .cast<Map<String, dynamic>>()
        .where((json) => json['wrapperType'] == 'track')
        .map(_mapResult)
        .toList();
  }

  /// `GET` avec reprise automatique sur échec réseau transitoire — voir
  /// [_maxAttempts]. Centralise aussi le décodage manuel de la réponse :
  /// l'API iTunes Search renvoie du JSON avec `Content-Type: text/javascript`,
  /// que Dio ne reconnaît pas comme JSON et laisse donc en String brute
  /// plutôt que de la parser en Map — d'où `get<String>` puis `jsonDecode`
  /// explicite chez chaque appelant.
  ///
  /// `retryOnFailure: false` court-circuite toute la logique de reprise
  /// ci-dessous : la toute première erreur (transitoire ou blocage de débit)
  /// est immédiatement relancée à l'appelant plutôt que d'attendre un délai
  /// de reprise — voir [search].
  Future<Response<String>> _getWithRetry(
    String path, {
    required Map<String, dynamic> queryParameters,
    CancelToken? cancelToken,
    bool retryOnFailure = true,
  }) async {
    int genericAttempt = 0;
    int rateLimitAttempt = 0;

    while (true) {
      await _turn(urgent: !retryOnFailure, cancelToken: cancelToken);
      try {
        return await _dio.get<String>(path, queryParameters: queryParameters, cancelToken: cancelToken);
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || !retryOnFailure) rethrow;

        if (_isRateLimited(e)) {
          if (rateLimitAttempt >= _rateLimitRetryDelays.length) rethrow;
          await _wait(_rateLimitRetryDelays[rateLimitAttempt]);
          rateLimitAttempt++;
          continue;
        }

        if (!_isTransient(e) || genericAttempt >= _maxAttempts - 1) rethrow;
        await _wait(_retryDelays[genericAttempt]);
        genericAttempt++;
      }
    }
  }

  /// Rend la main quand la requête peut partir. Le créneau n'est pris qu'à
  /// l'envoi : une demande annulée en attendant quitte la file sans rien coûter.
  Future<void> _turn({required bool urgent, CancelToken? cancelToken}) {
    if (cancelToken != null && cancelToken.isCancelled) return Future.error(cancelToken.cancelError!);
    final Completer<void> turn = Completer<void>();
    final List<Completer<void>> queue = urgent ? _screenQueue : _backgroundQueue;
    queue.add(turn);
    cancelToken?.whenCancel.then((DioException error) {
      if (queue.remove(turn)) turn.completeError(error);
    });
    _dispatch();
    return turn.future;
  }

  /// Débit moyen d'une requête toutes les [_minIntervalBetweenRequests], tous
  /// appelants confondus, avec des rafales de [_burst] (catalogues US + FR
  /// simultanés).
  Future<void> _dispatch() async {
    if (_dispatching) return;
    _dispatching = true;
    while (_screenQueue.isNotEmpty || _backgroundQueue.isNotEmpty) {
      if (_recentSends.length >= _burst) {
        final Duration window = _minIntervalBetweenRequests * _burst;
        final Duration delay = window - _now().difference(_recentSends.first);
        // Une fenêtre au plus : l'heure du téléphone a pu reculer entre-temps.
        if (delay > Duration.zero) await _wait(delay > window ? window : delay);
      }
      // Choisie après l'attente : une demande d'écran arrivée entre-temps passe devant.
      final List<Completer<void>> queue = _screenQueue.isNotEmpty ? _screenQueue : _backgroundQueue;
      if (queue.isEmpty) break; // tout a été annulé pendant l'attente
      _recentSends.add(_now());
      if (_recentSends.length > _burst) _recentSends.removeAt(0);
      queue.removeAt(0).complete();
    }
    _dispatching = false;
  }

  /// iTunes signale son blocage de débit par un 403 (pas le 429 standard,
  /// vérifié empiriquement) — les deux sont traités pareil au cas où.
  bool _isRateLimited(DioException e) {
    final int? status = e.response?.statusCode;
    return e.type == DioExceptionType.badResponse && (status == 403 || status == 429);
  }

  /// Échecs valant la peine d'être retentés (hors blocage de débit, voir
  /// [_isRateLimited]) : timeouts et coupures réseau (réseau mobile
  /// capricieux, Wi-Fi qui bascule), et 5xx (incident ponctuel côté
  /// serveur). Une autre erreur HTTP (400/404...) est une vraie erreur de
  /// requête : la retenter ne changerait rien.
  bool _isTransient(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.connectionError:
        return true;
      case DioExceptionType.badResponse:
        final int? status = e.response?.statusCode;
        return status != null && status >= 500;
      default:
        return false;
    }
  }

  bool _isExactArtist(Map<String, dynamic> json, String artistName) {
    final String? resultArtist = json['artistName'] as String?;
    if (resultArtist == null) return false;
    final String key = normalizeArtistName(artistName);
    // Un nom tout en ponctuation (« !!! ») se compare tel quel.
    if (key.isEmpty) return resultArtist.trim().toLowerCase() == artistName.trim().toLowerCase();
    return normalizeArtistName(resultArtist) == key;
  }

  OnlineAlbumResult _mapAlbum(Map<String, dynamic> json) {
    final String? releaseDate = json['releaseDate'] as String?;
    final String? artworkUrl100 = json['artworkUrl100'] as String?;

    return OnlineAlbumResult(
      collectionId: json['collectionId'] as int,
      title: json['collectionName'] as String? ?? '',
      releaseYear: (releaseDate != null && releaseDate.length >= 4) ? int.tryParse(releaseDate.substring(0, 4)) : null,
      artworkUrl: artworkUrl100 == null ? null : ItunesArtwork.upgrade(artworkUrl100),
      label: LabelCleaner.clean(json['copyright'] as String?),
    );
  }

  OnlineTrackResult _mapResult(Map<String, dynamic> json) {
    final String? releaseDate = json['releaseDate'] as String?;
    final String? artworkUrl100 = json['artworkUrl100'] as String?;

    return OnlineTrackResult(
      trackId: json['trackId'] as int?,
      title: TitleCleaner.clean(json['trackName'] as String? ?? ''),
      artist: json['artistName'] as String? ?? '',
      album: json['collectionName'] as String?,
      releaseYear: (releaseDate != null && releaseDate.length >= 4) ? int.tryParse(releaseDate.substring(0, 4)) : null,
      releaseDate: parseReleaseDate(releaseDate),
      artistId: json['artistId'] as int?,
      previewUrl: json['previewUrl'] as String?,
      coverArtUrl: artworkUrl100 == null ? null : ItunesArtwork.upgrade(artworkUrl100),
      genre: json['primaryGenreName'] as String?,
      isExplicit: json['trackExplicitness'] == 'explicit',
      trackNumber: json['trackNumber'] as int?,
      discNumber: json['discNumber'] as int?,
      trackCount: json['trackCount'] as int?,
      durationMs: (json['trackTimeMillis'] as num?)?.toInt(),
    );
  }
}
