import 'package:dio/dio.dart';

import '../../diagnostics/error_journal.dart';
import '../../shared/constants/app_constants.dart';
import '../../storage/database/release_date.dart';
import '../app_dio.dart';
import '../metadata_api_client/match_text_normalizer.dart';
import '../metadata_api_client/online_track_result.dart';

/// Recherche MusicBrainz + pochettes Cover Art Archive — API officielle,
/// sans clé, alternative légale à iTunes pour les morceaux absents du
/// catalogue Apple (remixes, bootlegs, sets DJ...).
///
/// Règles d'usage (https://musicbrainz.org/doc/MusicBrainz_API/Rate_Limiting) :
/// en moyenne 1 requête/seconde par IP (au-delà : HTTP 503), et un
/// User-Agent `Application/version ( contact )` obligatoire.
class MusicBrainzClient {
  MusicBrainzClient({Dio? dio}) : _dio = dio ?? createAppDio() {
    _dio.options.headers['User-Agent'] = userAgent;
  }

  final Dio _dio;

  static const String userAgent = 'Vibe/1.7.0 ( ${AppConstants.contactEmail} )';
  static const Duration minInterval = Duration(milliseconds: 1100);

  /// Résultats montrés à l'écran.
  static const int resultLimit = 5;

  /// Résultats demandés : les plus célèbres titres ont des dizaines d'enregistrements.
  static const int _searchLimit = 25;

  /// Surchargée, la recherche refuse au hasard une demande sur deux (503, « Retry-After: 1 »), ou
  /// ne répond pas à temps à son propre serveur (502, 504).
  static const Set<int> _refusals = {502, 503, 504};
  static const int _maxAttempts = 5;

  // ponytail: horloge partagée par instance (une seule via son provider),
  // suffisant pour un client mono-appareil — aucune file d'attente nécessaire.
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  /// Enregistrements correspondant à [artist]/[title] (Lucene, champs
  /// `recording:`/`artist:` — https://musicbrainz.org/doc/MusicBrainz_API/Search), la
  /// version d'origine d'abord : les [resultLimit] premiers, pochette vérifiée sur le
  /// Cover Art Archive, ou tous avec [verifyCovers] `false`, à vérifier ensuite par
  /// [verifyCover]. Relance toute erreur réseau (refus répétés compris) : c'est à
  /// l'appelant de distinguer "erreur" et "aucun résultat", comme pour
  /// MetadataApiClient.
  Future<List<OnlineTrackResult>> searchRecordings({
    required String artist,
    required String title,
    bool verifyCovers = true,
  }) async {
    final String query = [
      if (title.trim().isNotEmpty) '+recording:"${_escape(title)}"',
      if (artist.trim().isNotEmpty && artist != 'Unknown') '+artist:"${_escape(artist)}"',
    ].join(' ');
    if (query.isEmpty) return const [];

    final List<Map<String, dynamic>> recordings = await _search(query);
    // Le titre demandé, sur la parution la plus proche de l'originale, puis le plus ancien :
    // « Creep » rendait d'abord des concerts, sa version studio au 60e rang. À égalité, l'ordre reçu.
    final String asked = MatchTextNormalizer.normalize(title);
    final List<String> ranks = [
      for (final Map<String, dynamic> recording in recordings)
        '${MatchTextNormalizer.normalize(recording['title'] as String? ?? '') == asked ? 0 : 1}'
            '${_original(recording).rank} ${_dateRank(recording['first-release-date'])}',
    ];
    final List<int> order = [for (int i = 0; i < recordings.length; i++) i]..sort((a, b) {
        final int byRank = ranks[a].compareTo(ranks[b]);
        return byRank == 0 ? a - b : byRank;
      });
    final List<OnlineTrackResult> results = [for (final int i in order) parseRecording(recordings[i])];
    // Pochettes vérifiées en parallèle : le Cover Art Archive n'est pas
    // limité en débit, et une URL non vérifiée (404) laisserait une pochette
    // vide marquée comme "enrichie".
    return verifyCovers ? Future.wait(results.take(resultLimit).map(verifyCover)) : results;
  }

  Future<List<Map<String, dynamic>>> _search(String query) async {
    for (int attempt = 1;; attempt++) {
      await _throttle();
      try {
        final Response<Map<String, dynamic>> response = await _dio.get<Map<String, dynamic>>(
          'https://musicbrainz.org/ws/2/recording',
          queryParameters: {
            // `isrc:*`, sans « + », n'écarte personne : il fait passer devant les enregistrements
            // du commerce, qui ont ce code, et non les disques pirates.
            'query': '$query isrc:*',
            'fmt': 'json',
            'limit': _searchLimit,
          },
        );
        return (response.data?['recordings'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      } on DioException catch (error) {
        if (!_refusals.contains(error.response?.statusCode) || attempt == _maxAttempts) rethrow;
      }
    }
  }

  /// Champs exploités d'un enregistrement de la réponse de recherche ; la
  /// pochette est l'URL Cover Art Archive du groupe de parutions, encore
  /// NON vérifiée à ce stade (voir [searchRecordings]).
  static OnlineTrackResult parseRecording(Map<String, dynamic> json) {
    final List<dynamic> credits = json['artist-credit'] as List<dynamic>? ?? const [];
    final String artist =
        credits.map((c) => '${(c as Map<String, dynamic>)['name'] ?? ''}${c['joinphrase'] ?? ''}').join().trim();
    final Map<String, dynamic>? release = _original(json).release;
    final String? releaseGroupId = (release?['release-group'] as Map<String, dynamic>?)?['id'] as String?;
    final String? date = json['first-release-date'] as String?;
    // Tags votés par la communauté : le plus voté sert de genre.
    final List<Map<String, dynamic>> tags = [...?(json['tags'] as List<dynamic>?)?.cast<Map<String, dynamic>>()]
      ..sort((a, b) => ((b['count'] as int?) ?? 0).compareTo((a['count'] as int?) ?? 0));

    return OnlineTrackResult(
      title: json['title'] as String? ?? '',
      artist: artist,
      album: release?['title'] as String?,
      releaseYear: (date != null && date.length >= 4) ? int.tryParse(date.substring(0, 4)) : null,
      releaseDate: parseReleaseDate(date),
      genre: tags.isEmpty ? null : tags.first['name'] as String?,
      coverArtUrl:
          releaseGroupId == null ? null : 'https://coverartarchive.org/release-group/$releaseGroupId/front-500',
    );
  }

  /// La parution d'origine de [recording], et non la première citée : « Creep »
  /// prenait le nom et la pochette d'un disque pirate. Dans l'ordre : officielle, ni
  /// compilation ni concert, un album avant un single, la plus ancienne. À égalité ou
  /// sans ces informations, l'ordre de MusicBrainz est gardé. `rank` : ces critères
  /// en un texte, le plus petit étant le meilleur.
  static ({Map<String, dynamic>? release, String rank}) _original(Map<String, dynamic> recording) {
    Map<String, dynamic>? best;
    // Sans aucune parution : après toutes les autres.
    String bestKey = '9';
    for (final Map<String, dynamic> release
        in (recording['releases'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>()) {
      final Map<String, dynamic> group = release['release-group'] as Map<String, dynamic>? ?? const {};
      final int status = switch (release['status']) { 'Official' => 0, null => 1, _ => 2 };
      final int derived = (group['secondary-types'] as List<dynamic>? ?? const []).isEmpty ? 0 : 1;
      final int type = switch (group['primary-type']) { 'Album' => 0, 'EP' => 1, 'Single' => 2, _ => 3 };
      final String key = '$status$derived$type${_dateRank(release['date'])}';
      if (key.compareTo(bestKey) < 0) (best, bestKey) = (release, key);
    }
    return (release: best, rank: bestKey);
  }

  /// Une date absente passe après toutes les autres.
  static String _dateRank(Object? date) => date is String && date.isNotEmpty ? date : '9999';

  /// HEAD sur l'URL de pochette (https://musicbrainz.org/doc/Cover_Art_Archive/API) :
  /// 307 = image choisie, 404 = aucune — dans ce dernier cas, résultat
  /// conservé sans pochette.
  Future<OnlineTrackResult> verifyCover(OnlineTrackResult result) async {
    final String? url = result.coverArtUrl;
    if (url == null) return result;
    try {
      final Response<void> head = await _dio.head<void>(
        url,
        options: Options(followRedirects: false, validateStatus: (status) => status != null && status < 500),
      );
      final int status = head.statusCode ?? 404;
      if (status == 200 || (status >= 300 && status < 400)) return result;
    } on DioException catch (error, stack) {
      // Archive injoignable : pas de pochette plutôt qu'un lien cassé.
      recordError('Catalogue', error, stack);
    }
    return OnlineTrackResult(
      title: result.title,
      artist: result.artist,
      album: result.album,
      releaseYear: result.releaseYear,
      releaseDate: result.releaseDate,
      genre: result.genre,
    );
  }

  Future<void> _throttle() async {
    final Duration wait = minInterval - DateTime.now().difference(_lastRequest);
    // Un intervalle au plus : l'heure du téléphone a pu reculer entre-temps.
    if (wait > Duration.zero) await Future<void>.delayed(wait > minInterval ? minInterval : wait);
    _lastRequest = DateTime.now();
  }

  /// Échappe les caractères spéciaux Lucene d'une valeur placée entre
  /// guillemets.
  static String _escape(String value) => value.trim().replaceAllMapped(RegExp(r'[\\"]'), (m) => '\\${m[0]}');
}
