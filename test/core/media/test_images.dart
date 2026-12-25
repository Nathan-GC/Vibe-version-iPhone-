import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Rouge, vert, bleu, jaune : en haut à gauche, à droite, en bas à gauche, à droite.
const List<ui.Color> kQuarters = [
  ui.Color(0xFFFF0000),
  ui.Color(0xFF00FF00),
  ui.Color(0xFF0000FF),
  ui.Color(0xFFFFFF00),
];

/// PNG [width] × [height], une couleur par quart ; [fill] null : tout transparent.
Future<Uint8List> pngBytes(int width, int height, {List<ui.Color>? fill = kQuarters}) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder);
  final double w = width / 2, h = height / 2;
  if (fill != null) {
    for (int i = 0; i < 4; i++) {
      canvas.drawRect(ui.Rect.fromLTWH((i % 2) * w, (i ~/ 2) * h, w, h), ui.Paint()..color = fill[i]);
    }
  }
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(width, height);
  final ByteData data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
  image.dispose();
  picture.dispose();
  return data.buffer.asUint8List();
}

Future<File> writePng(Directory folder, String name, int width, int height, {List<ui.Color>? fill = kQuarters}) async =>
    File('${folder.path}/$name')..writeAsBytesSync(await pngBytes(width, height, fill: fill));

/// JPEG de 32 × 16 (rouge à gauche, bleu à droite) marqué « à tourner d'un quart
/// de tour » (EXIF orientation 6) : affiché, 16 × 32, rouge en haut. `dart:ui`
/// n'écrit pas de JPEG, d'où les octets en dur.
final Uint8List kRotatedJpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/2wBDAAMCAgMCAgMDAwMEAwMEBQgFBQQEBQoH'
  'BwYIDAoMDAsKCwsNDhIQDQ4RDgsLEBYQERMUFRUVDA8XGBYUGBIUFRT/2wBDAQMEBAUEBQkFBQkUDQsNFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQU'
  'FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBT/wAARCAAQACADASIAAhEBAxEB/8QAFgABAQEAAAAAAAAAAAAAAAAAAAcI/8QAFBABAAAAAAAAAAAA'
  'AAAAAAAAAP/EABUBAQEAAAAAAAAAAAAAAAAAAAkH/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AzoAhhU0CAOMHR//Z',
);
