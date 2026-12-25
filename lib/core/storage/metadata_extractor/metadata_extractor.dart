import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/media_information.dart';
import 'package:ffmpeg_kit_flutter_new_min/media_information_session.dart';
import 'package:flutter/foundation.dart';

import '../../audio_analysis/execute_ffmpeg.dart';
import '../../audio_analysis/ffmpeg_statistics.dart';
import '../../shared/awake_timeout.dart';
import '../../shared/text/title_cleaner.dart';
import '../database/release_date.dart';
import '../protected_artist_names.dart';
import 'artist_name_normalizer.dart';
import 'raw_track_metadata.dart';

/// Lit les tags (Title, Artist, Album, Genre, date, Durée) via `ffprobe` — réutilise
/// ffmpeg_kit_flutter_new_min, déjà intégré pour le découpage de silence (Étape 2),
/// plutôt que flutter_media_metadata (abandonné : son android/build.gradle
/// cible AGP 3.5.0 et `jcenter()`, retiré des versions récentes de Gradle).
/// Un tag Artist combiné ("Daft Punk feat. Justice") est éclaté en artists[],
/// jamais conservé aplati (voir core/identity/track_key.dart).
class MetadataExtractor {
  MetadataExtractor({this.limit = ffmpegLimit});

  /// Au-delà, le fichier compte comme illisible : [extract] lève une exception.
  final Duration limit;

  // \b avant feat/ft : sans frontière de mot, "ft" matchait aussi à
  // l'intérieur de "Daft" et coupait "Daft Punk" en ["Da", "Punk"] même sans
  // featuring — bug réel découvert en testant avec de vrais morceaux Daft Punk.
  // Frontière aussi APRÈS (`(?:\.|\b)`, même technique que le parseur de noms
  // de fichiers) : sans elle "Feather Wilson" était coupé sur "feat". Le "x"
  // exige des espaces des deux côtés pour ne pas couper "X Ambassadors".
  // "/" est le séparateur de spotDL ; « AC/DC » reste entier, voir
  // [ProtectedArtistNames].
  static final RegExp _artistSplitPattern = RegExp(
    r'\s*(\bfeaturing\b|\bfeat(?:\.|\b)|\bft(?:\.|\b)|,|&|/|;|\s+x\s+)\s*',
    caseSensitive: false,
  );

  /// Éclate un tag Artist combiné en artistes distincts, en protégeant d'abord
  /// les noms connus contenant un séparateur ("Tyler, The Creator").
  @visibleForTesting
  static List<String> splitArtistTag(String rawArtist) {
    final protection = ProtectedArtistNames.protect(rawArtist);
    return ArtistNameNormalizer.splitAndNormalize(protection.text, _artistSplitPattern)
        .map(protection.restore)
        .toList();
  }

  /// Codec de la pochette intégrée, d'après les propriétés ffprobe de chaque
  /// flux : une pochette est un flux vidéo dont la disposition `attached_pic`
  /// vaut 1 (ID3 APIC en MP3, `covr` en M4A, PICTURE en FLAC). Un vrai flux
  /// vidéo (clip) n'est pas marqué ainsi et reste ignoré. `null` sans pochette.
  @visibleForTesting
  static String? embeddedCoverCodecOf(Iterable<Map<dynamic, dynamic>?> streams) {
    for (final stream in streams) {
      if (stream == null || stream['codec_type'] != 'video') continue;
      final Object? disposition = stream['disposition'];
      final Object? attachedPic = disposition is Map ? disposition['attached_pic'] : null;
      if (attachedPic.toString() != '1') continue;
      final Object? codec = stream['codec_name'];
      return codec is String && codec.isNotEmpty ? codec : 'mjpeg';
    }
    return null;
  }

  /// Étiquettes du conteneur ; s'il n'en a aucune (.ogg, .opus : elles sont
  /// dans le flux), celles du premier flux audio.
  @visibleForTesting
  static Map<dynamic, dynamic> tagsOf(
    Map<dynamic, dynamic>? containerTags,
    Iterable<Map<dynamic, dynamic>?> streams,
  ) {
    if (containerTags != null && containerTags.isNotEmpty) return containerTags;
    for (final stream in streams) {
      if (stream == null || stream['codec_type'] != 'audio') continue;
      final Object? tags = stream['tags'];
      return tags is Map ? tags : const {};
    }
    return const {};
  }

  /// Date de parution (celle d'origine si le fichier la donne : une réédition
  /// est toujours plus récente), numéros de piste et de disque (« 6/10 » → 6).
  @visibleForTesting
  static ({String? releaseDate, int? trackNumber, int? discNumber}) placeOf(Map<dynamic, dynamic> tags) {
    final String? date = parseReleaseDate(
      _tag(tags, 'TDOR') ?? _tag(tags, 'originaldate') ?? _tag(tags, 'date') ?? _tag(tags, 'year'),
    );
    int? number(String key) {
      final int value = int.tryParse(_tag(tags, key)?.split('/').first.trim() ?? '') ?? 0;
      return value > 0 ? value : null;
    }

    return (
      releaseDate: date == null || date.startsWith('0000') ? null : date,
      trackNumber: number('track'),
      discNumber: number('disc'),
    );
  }

  static String? _tag(Map<dynamic, dynamic> tags, String key) => (tags[key] ?? tags[key.toUpperCase()]) as String?;

  Future<RawTrackMetadata> extract(File file) async {
    await ensureFfmpegStatisticsDisabled();
    final MediaInformationSession session = await FFprobeKit.getMediaInformation(file.path).timeoutAwake(limit);
    final MediaInformation? info = session.getMediaInformation();
    if (info == null) return const RawTrackMetadata();

    final List<Map<dynamic, dynamic>?> streams = [for (final s in info.getStreams()) s.getAllProperties()];
    final Map<dynamic, dynamic> tags = tagsOf(info.getTags(), streams);
    String? tag(String key) => _tag(tags, key);
    final place = placeOf(tags);

    final String? rawArtist = tag('artist');
    final List<String> artists = rawArtist == null ? const [] : splitArtistTag(rawArtist);

    final double? durationSeconds = double.tryParse(info.getDuration() ?? '');
    // TBPM (ID3v2) : ffprobe l'expose tel quel, parfois en décimal
    // ("128.00") — on tronque au BPM entier le plus proche.
    final double? rawBpm = double.tryParse(tag('TBPM') ?? tag('bpm') ?? '');

    final String? rawTitle = tag('title');

    return RawTrackMetadata(
      // Fichiers mal tagués (souvent issus de convertisseurs en ligne) : le
      // tag "title" lui-même peut contenir "(Official Video)"/"(Lyrics)"...
      title: rawTitle == null ? null : TitleCleaner.clean(rawTitle),
      artists: artists,
      album: tag('album'),
      genre: tag('genre'),
      durationMs: durationSeconds == null ? null : (durationSeconds * 1000).round(),
      bpm: rawBpm?.round(),
      embeddedCoverCodec: embeddedCoverCodecOf(streams),
      releaseDate: place.releaseDate,
      trackNumber: place.trackNumber,
      discNumber: place.discNumber,
    );
  }
}
