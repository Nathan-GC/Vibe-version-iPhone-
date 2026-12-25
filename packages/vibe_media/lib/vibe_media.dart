import 'package:flutter/services.dart';

/// Vidéo de fond de Vibe Player, côté Android : choix dans la galerie, puis conversion par la puce du téléphone (Media3
/// Transformer).
class VibeMedia {
  const VibeMedia._();

  static const MethodChannel _channel = MethodChannel('vibe_media');

  /// Adresse `content://` de la vidéo choisie, lisible tant que l'app vit. Aucune copie : une vidéo 4K de quelques
  /// minutes pèse plusieurs Go. `null` : rien n'a été choisi.
  static Future<String?> pickVideo() => _channel.invokeMethod<String>('pickVideo');

  /// Écrit dans [output] un MP4 H.264 muet : l'extrait de [source] entre [start] et [end], réduit à la zone [crop] (de 0
  /// à 1, sens d'affichage) puis à [width] × [height], [frameRate] images par seconde au plus, HDR ramené en SDR.
  ///
  /// `false` : arrêtée par [cancelExport]. Lève une [PlatformException] si le téléphone ne sait pas lire ou convertir
  /// cette vidéo. Une seule conversion à la fois. [output], incomplet dans ces deux cas, reste à supprimer.
  static Future<bool> exportVideo({
    required String source,
    required String output,
    required Rect crop,
    required int width,
    required int height,
    required Duration start,
    required Duration end,
    required int bitrate,
    int frameRate = 30,
    void Function(double progress)? onProgress,
  }) async {
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'progress') onProgress?.call((call.arguments as int) / 100);
    });
    try {
      return await _channel.invokeMethod<bool>('exportVideo', <String, Object>{
            'source': source,
            'output': output,
            'left': crop.left,
            'top': crop.top,
            'right': crop.right,
            'bottom': crop.bottom,
            'width': width,
            'height': height,
            'startMs': start.inMilliseconds,
            'endMs': end.inMilliseconds,
            'bitrate': bitrate,
            'frameRate': frameRate,
          }) ??
          false;
    } finally {
      _channel.setMethodCallHandler(null);
    }
  }

  static Future<void> cancelExport() => _channel.invokeMethod<void>('cancelExport');
}
