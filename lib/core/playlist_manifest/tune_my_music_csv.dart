import 'manifest_track_ref.dart';

/// Limite d'un envoi gratuit sur Tune My Music.
const int kTuneMyMusicMaxTracks = 500;

final RegExp _needsQuotes = RegExp('[,"\r\n]');

String _cell(String value) => _needsQuotes.hasMatch(value) ? '"${value.replaceAll('"', '""')}"' : value;

/// Contenu d'un fichier CSV par tranche de [kTuneMyMusicMaxTracks] titres.
/// Le site reconnaît ces colonnes à leur nom ; sans « Playlist name », écrit exactement ainsi, la playlist
/// s'y appellerait « My playlist ». Le BOM garde les accents dans Excel, et le site l'accepte.
List<String> tuneMyMusicCsvFiles({required String playlistTitle, required List<ManifestTrackRef> tracks}) {
  const String header = '\uFEFFTitle,Artist,Album,Playlist name\r\n';
  String line(ManifestTrackRef t) => '${[t.title, t.artist, t.album ?? '', playlistTitle].map(_cell).join(',')}\r\n';
  return [
    // `i == 0` : une playlist vide donne quand même un fichier, avec l'en-tête seul.
    for (int i = 0; i == 0 || i < tracks.length; i += kTuneMyMusicMaxTracks)
      header + tracks.skip(i).take(kTuneMyMusicMaxTracks).map(line).join(),
  ];
}
