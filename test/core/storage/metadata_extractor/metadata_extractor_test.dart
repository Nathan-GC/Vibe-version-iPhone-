import 'package:flutter_test/flutter_test.dart';
import 'package:playlist_app/core/storage/metadata_extractor/metadata_extractor.dart';

void main() {
  group('splitArtistTag (tag ID3 Artist combiné)', () {
    test('keeps "Tyler, The Creator" as one artist', () {
      expect(MetadataExtractor.splitArtistTag('Tyler, The Creator'), ['Tyler, The Creator']);
    });

    test('splits a featuring after a protected name', () {
      expect(MetadataExtractor.splitArtistTag('Kool & The Gang feat. X'), ['Kool & The Gang', 'X']);
    });

    test('does not cut "Feather Wilson" on "feat"', () {
      expect(MetadataExtractor.splitArtistTag('Feather Wilson'), ['Feather Wilson']);
    });

    test('does not cut "X Ambassadors" on the leading "X"', () {
      expect(MetadataExtractor.splitArtistTag('X Ambassadors'), ['X Ambassadors']);
    });

    test('still splits "Daft Punk feat. Pharrell Williams"', () {
      expect(MetadataExtractor.splitArtistTag('Daft Punk feat. Pharrell Williams'), ['Daft Punk', 'Pharrell Williams']);
    });

    test('splits " x " and "ft." with strict boundaries', () {
      expect(MetadataExtractor.splitArtistTag('Calvin Harris x Rihanna'), ['Calvin Harris', 'Rihanna']);
      expect(MetadataExtractor.splitArtistTag('Beyoncé ft. Jay-Z'), ['Beyoncé', 'Jay-Z']);
      expect(MetadataExtractor.splitArtistTag('Ftx Band'), ['Ftx Band']);
    });
  });

  group('splitArtistTag, séparateurs de spotDL', () {
    test('splits "A/B" and "A/B/C"', () {
      expect(MetadataExtractor.splitArtistTag('Daft Punk/Pharrell Williams'), ['Daft Punk', 'Pharrell Williams']);
      expect(
        MetadataExtractor.splitArtistTag('Daft Punk/Pharrell Williams/Nile Rodgers'),
        ['Daft Punk', 'Pharrell Williams', 'Nile Rodgers'],
      );
    });

    test('splits on ";" and "featuring"', () {
      expect(MetadataExtractor.splitArtistTag('Stromae; Orelsan'), ['Stromae', 'Orelsan']);
      expect(MetadataExtractor.splitArtistTag('Gorillaz featuring De La Soul'), ['Gorillaz', 'De La Soul']);
    });

    test('keeps "AC/DC" whole, alone or among others', () {
      expect(MetadataExtractor.splitArtistTag('AC/DC'), ['AC/DC']);
      expect(MetadataExtractor.splitArtistTag('ac/dc/Axl Rose'), ['AC/DC', 'Axl Rose']);
    });

    test('does not glue two names around a "/" into "AC/DC"', () {
      expect(MetadataExtractor.splitArtistTag('Isaac/DCappella'), ['Isaac', 'DCappella']);
    });

    test('keeps the protected names whole between "/"', () {
      expect(
        MetadataExtractor.splitArtistTag("Tyler, The Creator/Earth, Wind & Fire/Guns N' Roses"),
        ['Tyler, The Creator', 'Earth, Wind & Fire', "Guns N' Roses"],
      );
    });
  });

  group('tagsOf (étiquettes du conteneur, sinon du flux audio)', () {
    const audio = {
      'codec_type': 'audio',
      'tags': {'TITLE': 'Du flux'},
    };
    const video = {
      'codec_type': 'video',
      'tags': {'title': 'Pochette'},
    };

    test('takes the first audio stream tags when the container has none (.ogg, .opus)', () {
      expect(MetadataExtractor.tagsOf(null, [video, audio]), {'TITLE': 'Du flux'});
      expect(MetadataExtractor.tagsOf(const {}, [null, audio]), {'TITLE': 'Du flux'});
    });

    test('keeps the container tags when there are some', () {
      expect(MetadataExtractor.tagsOf(const {'title': 'Du fichier'}, [audio]), {'title': 'Du fichier'});
    });

    test('is empty without any tag', () {
      expect(
          MetadataExtractor.tagsOf(null, [
            video,
            const {'codec_type': 'audio'}
          ]),
          isEmpty);
    });
  });

  group('placeOf (date, piste et disque écrits dans le fichier)', () {
    test('reads the tags of spotDL, whatever their case', () {
      expect(
        MetadataExtractor.placeOf(const {'date': '1973', 'track': '6/10', 'disc': '1/1'}),
        (releaseDate: '1973', trackNumber: 6, discNumber: 1),
      );
      expect(
        MetadataExtractor.placeOf(const {'DATE': '1973-03-01T00:00:00Z', 'track': '06'}),
        (releaseDate: '1973-03-01', trackNumber: 6, discNumber: null),
      );
    });

    test('prefers the original release to the date of a reissue', () {
      expect(MetadataExtractor.placeOf(const {'TDOR': '1973-03-01', 'date': '2011'}).releaseDate, '1973-03-01');
      expect(MetadataExtractor.placeOf(const {'ORIGINALDATE': '1973', 'DATE': '2011'}).releaseDate, '1973');
    });

    test('ignores what is empty or makes no sense', () {
      const nothing = (releaseDate: null, trackNumber: null, discNumber: null);
      expect(MetadataExtractor.placeOf(const {}), nothing);
      expect(MetadataExtractor.placeOf(const {'date': '0000', 'track': '0/0', 'disc': ''}), nothing);
      expect(MetadataExtractor.placeOf(const {'date': 'inconnue', 'track': 'A1'}), nothing);
    });
  });

  group('embeddedCoverCodecOf (pochette intégrée, propriétés ffprobe)', () {
    const audio = {'codec_type': 'audio', 'codec_name': 'mp3'};

    test('detects an MP3 cover (mjpeg attached_pic)', () {
      const cover = {
        'codec_type': 'video',
        'codec_name': 'mjpeg',
        'disposition': {'attached_pic': 1},
      };
      expect(MetadataExtractor.embeddedCoverCodecOf([audio, cover]), 'mjpeg');
    });

    test('detects an M4A cover (png attached_pic)', () {
      const cover = {
        'codec_type': 'video',
        'codec_name': 'png',
        'disposition': {'attached_pic': 1},
      };
      expect(MetadataExtractor.embeddedCoverCodecOf([audio, cover]), 'png');
    });

    test('returns null for an audio-only file', () {
      expect(MetadataExtractor.embeddedCoverCodecOf([audio]), isNull);
      expect(MetadataExtractor.embeddedCoverCodecOf([null, audio]), isNull);
    });

    test('ignores a real video stream and a video stream with attached_pic 0', () {
      const clip = {
        'codec_type': 'video',
        'codec_name': 'h264',
        'disposition': {'attached_pic': 0},
      };
      const noDisposition = {'codec_type': 'video', 'codec_name': 'h264'};
      expect(MetadataExtractor.embeddedCoverCodecOf([audio, clip, noDisposition]), isNull);
    });
  });
}
