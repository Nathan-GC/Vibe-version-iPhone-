import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'crop_geometry.dart';

const double _maxZoom = 5;

/// Un appui sur « − » ou « + ».
const double _zoomStep = 0.25;

/// Cadre fixe sous lequel on déplace et zoome une image ou une vidéo, avec un
/// curseur de zoom pour qui ne peut pas pincer. Prend toute la place donnée, qui
/// doit être bornée.
///
/// La vérité est la zone gardée ([crop], de 0 à 1) : l'affichage s'en déduit, si
/// bien qu'elle ne bouge pas quand la place change (rotation, écran partagé).
class CropFrame extends StatefulWidget {
  const CropFrame({
    super.key,
    required this.mediaSize,
    required this.aspectRatio,
    required this.crop,
    required this.onChanged,
    required this.child,
  });

  /// Taille de l'image d'origine : seules ses proportions comptent ici.
  final Size mediaSize;

  /// Largeur / hauteur du cadre ; [crop] doit avoir ces proportions en pixels.
  final double aspectRatio;

  final Rect crop;
  final ValueChanged<Rect> onChanged;

  /// L'image ou la vidéo entière, étirée sur sa taille d'affichage.
  final Widget child;

  @override
  State<CropFrame> createState() => _CropFrameState();
}

class _CropFrameState extends State<CropFrame> {
  // Gardée ici aussi : plusieurs mouvements du doigt arrivent entre deux images,
  // avant que le parent n'ait rendu la nouvelle zone.
  late Rect _crop = widget.crop;

  Offset _focal = Offset.zero;
  double _pinch = 1;

  @override
  void didUpdateWidget(CropFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.crop != oldWidget.crop) _crop = widget.crop;
  }

  /// La zone au zoom 1 : l'image couvre juste le cadre.
  Rect get _whole => centeredCrop(widget.mediaSize, widget.aspectRatio);

  double get _zoom => _whole.width / _crop.width;

  /// Change la zone, en la gardant dans l'image : celle-ci couvre toujours le cadre.
  void _move({required double zoom, required Offset center}) {
    final Rect whole = _whole;
    final double scale = zoom.clamp(1, _maxZoom).toDouble();
    final double width = whole.width / scale;
    final double height = whole.height / scale;
    final Rect next = Rect.fromLTWH(
      math.max(0, math.min(center.dx - width / 2, 1 - width)),
      math.max(0, math.min(center.dy - height / 2, 1 - height)),
      width,
      height,
    );
    if (next == _crop) return;
    setState(() => _crop = next);
    widget.onChanged(next);
  }

  /// L'image suit les doigts : le point qui était sous [_focal] va sous le
  /// nouveau point, et l'écartement des doigts change le zoom.
  void _onScaleUpdate(ScaleUpdateDetails details, Rect frame) {
    final Size shown = Size(frame.width / _crop.width, frame.height / _crop.height);
    Offset fromCenter(Offset point, Size image) =>
        Offset((point.dx - frame.center.dx) / image.width, (point.dy - frame.center.dy) / image.height);
    final double zoom = (_zoom * details.scale / _pinch).clamp(1, _maxZoom).toDouble();
    final Offset held = _crop.center + fromCenter(_focal, shown);
    final Offset center = held - fromCenter(details.localFocalPoint, shown * (zoom / _zoom));
    _focal = details.localFocalPoint;
    _pinch = details.scale;
    _move(zoom: zoom, center: center);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final Size room = constraints.biggest;
              final double width = math.min(room.width, room.height * widget.aspectRatio);
              final Rect frame = Rect.fromCenter(
                center: room.center(Offset.zero),
                width: width,
                height: width / widget.aspectRatio,
              );
              final double shownWidth = frame.width / _crop.width;
              final double shownHeight = shownWidth / widget.mediaSize.aspectRatio;
              // Toute la place répond aux doigts, pas seulement le cadre.
              return GestureDetector(
                key: const Key('crop-area'),
                behavior: HitTestBehavior.opaque,
                onScaleStart: (details) {
                  _focal = details.localFocalPoint;
                  _pinch = 1;
                },
                onScaleUpdate: (details) => _onScaleUpdate(details, frame),
                child: ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned(
                        left: frame.center.dx - _crop.center.dx * shownWidth,
                        top: frame.center.dy - _crop.center.dy * shownHeight,
                        width: shownWidth,
                        height: shownHeight,
                        child: widget.child,
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _Veil(frame, colors.surface.withValues(alpha: 0.75), colors.onSurface),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        Row(
          children: [
            IconButton(
              tooltip: 'Dézoomer',
              icon: const Icon(Icons.remove),
              onPressed: () => _move(zoom: _zoom - _zoomStep, center: _crop.center),
            ),
            Expanded(
              // Le curseur a son propre nœud : sans fusion, le nom lui échappe.
              child: MergeSemantics(
                child: Semantics(
                  label: 'Zoom',
                  child: Slider(
                    min: 1,
                    max: _maxZoom,
                    value: _zoom.clamp(1, _maxZoom).toDouble(),
                    semanticFormatterCallback: (value) => '${(value * 100).round()} %',
                    onChanged: (value) => _move(zoom: value, center: _crop.center),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Zoomer',
              icon: const Icon(Icons.add),
              onPressed: () => _move(zoom: _zoom + _zoomStep, center: _crop.center),
            ),
          ],
        ),
      ],
    );
  }
}

/// Voile autour du cadre, et son bord.
class _Veil extends CustomPainter {
  const _Veil(this.frame, this.veil, this.edge);

  final Rect frame;
  final Color veil;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRect(frame),
      Paint()..color = veil,
    );
    // Dans le cadre : au bord de la place, un trait à cheval serait coupé en deux.
    canvas.drawRect(
      frame.deflate(0.75),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = edge,
    );
  }

  @override
  bool shouldRepaint(_Veil old) => old.frame != frame || old.veil != veil || old.edge != edge;
}
