/// Date de publication d'un titre (`tracks.releaseDate`, texte ISO parfois
/// partiel) : quelle date garder, et l'ordre chronologique qui en découle. Sert
/// à l'enrichissement comme aux playlists d'artiste.
library;

import '../../identity/track_match_key.dart' show foldDiacritics;
import 'app_database.dart';

final RegExp _yearFirst = RegExp(r'^\d{4}');

/// Date d'une réponse en ligne, coupée au jour ; null si elle ne commence pas
/// par une année.
String? parseReleaseDate(Object? raw) {
  if (raw is! String || !_yearFirst.hasMatch(raw)) return null;
  return raw.length > 10 ? raw.substring(0, 10) : raw;
}

/// Date à garder entre [current] (vide si inconnue) et [found] (P4) : la plus
/// précise d'une même période, sinon la plus ancienne (une réédition ou une
/// compilation est toujours plus récente que la parution). [onlyYear] : année
/// saisie à la main, seule une date de cette année-là est acceptée.
String mergeReleaseDate(String current, String? found, {int? onlyYear}) {
  final String? date = parseReleaseDate(found);
  if (date == null || (onlyYear != null && !date.startsWith('$onlyYear'))) return current;
  if (current.isEmpty || date.startsWith(current) || (onlyYear != null && !current.startsWith('$onlyYear'))) {
    return date;
  }
  if (current.startsWith(date)) return current;
  return date.compareTo(current) < 0 ? date : current;
}

/// Année que l'utilisateur a corrigée à la main, ou null.
int? lockedReleaseYear(Track track) =>
    track.enrichmentStatus == EnrichmentStatus.enrichedManualEdit && track.releaseYear > 0 ? track.releaseYear : null;

/// Du plus ancien au plus récent (P3). Sans date : celle d'un autre titre du
/// même album, sinon l'année, sinon à la fin. L'ordre est total : le résultat ne
/// dépend pas de l'ordre reçu.
List<Track> sortChronologically(Iterable<Track> tracks) {
  final List<Track> sorted = [...tracks];
  String albumOf(Track t) => foldDiacritics(t.album.trim());

  final Map<String, String> albumDates = {};
  for (final Track t in sorted) {
    final String album = albumOf(t);
    if (album.isEmpty || t.releaseDate.isEmpty) continue;
    final String? known = albumDates[album];
    if (known == null || t.releaseDate.compareTo(known) < 0) albumDates[album] = t.releaseDate;
  }
  String dateOf(Track t) {
    if (t.releaseDate.isNotEmpty) return t.releaseDate;
    return albumDates[albumOf(t)] ?? (t.releaseYear > 0 ? '${t.releaseYear}' : '');
  }

  // Place dans l'album : un disque non précisé est le premier, un titre sans
  // numéro vient après les autres.
  int placeOf(Track t) => t.trackNumber == 0 ? 1 << 30 : t.discNumber.clamp(1, 1000) * 10000 + t.trackNumber;

  int compare(Track a, Track b) {
    final String dateA = dateOf(a);
    final String dateB = dateOf(b);
    if (dateA.isEmpty != dateB.isEmpty) return dateA.isEmpty ? 1 : -1;
    int result = dateA.compareTo(dateB);
    if (result == 0) result = albumOf(a).compareTo(albumOf(b));
    if (result == 0) result = placeOf(a).compareTo(placeOf(b));
    if (result == 0) result = foldDiacritics(a.title).compareTo(foldDiacritics(b.title));
    return result == 0 ? a.id.compareTo(b.id) : result;
  }

  return sorted..sort(compare);
}
