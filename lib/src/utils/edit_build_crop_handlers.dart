import 'package:flutter/material.dart';

const double _minimumCropSize = 0.01;
const double cropHandleHitTargetSize = 44.0;
const double cropCornerVisualSize = 9.0;

enum CropHandlePosition {
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  centerLeft,
  centerRight,
  topCenter,
  bottomCenter,
}

const List<CropHandlePosition> cropHandlePaintOrder = <CropHandlePosition>[
  CropHandlePosition.centerLeft,
  CropHandlePosition.centerRight,
  CropHandlePosition.topCenter,
  CropHandlePosition.bottomCenter,
  CropHandlePosition.topLeft,
  CropHandlePosition.topRight,
  CropHandlePosition.bottomLeft,
  CropHandlePosition.bottomRight,
];

extension CropHandlePositionGeometry on CropHandlePosition {
  bool get isLeft => switch (this) {
        CropHandlePosition.topLeft ||
        CropHandlePosition.bottomLeft ||
        CropHandlePosition.centerLeft =>
          true,
        _ => false,
      };

  bool get isTop => switch (this) {
        CropHandlePosition.topLeft ||
        CropHandlePosition.topRight ||
        CropHandlePosition.topCenter =>
          true,
        _ => false,
      };

  bool get adjustsHorizontal => switch (this) {
        CropHandlePosition.topCenter ||
        CropHandlePosition.bottomCenter =>
          false,
        _ => true,
      };

  bool get adjustsVertical => switch (this) {
        CropHandlePosition.centerLeft ||
        CropHandlePosition.centerRight =>
          false,
        _ => true,
      };

  bool get isCorner => adjustsHorizontal && adjustsVertical;

  Alignment get alignment => switch (this) {
        CropHandlePosition.topLeft => Alignment.topLeft,
        CropHandlePosition.topRight => Alignment.topRight,
        CropHandlePosition.bottomLeft => Alignment.bottomLeft,
        CropHandlePosition.bottomRight => Alignment.bottomRight,
        CropHandlePosition.centerLeft => Alignment.centerLeft,
        CropHandlePosition.centerRight => Alignment.centerRight,
        CropHandlePosition.topCenter => Alignment.topCenter,
        CropHandlePosition.bottomCenter => Alignment.bottomCenter,
      };
}

Matrix4 photoVisualTransform({
  required double width,
  required double height,
  required double rotation,
  required bool flipX,
}) {
  return Matrix4.identity()
    ..translateByDouble(width / 2, height / 2, 0, 1)
    ..rotateZ(rotation)
    ..scaleByDouble(flipX ? -1.0 : 1.0, 1.0, 1.0, 1.0)
    ..translateByDouble(-width / 2, -height / 2, 0, 1);
}

/// Converts a viewport/screen-space movement vector into the local coordinate
/// system described by [localToViewport]. Translation is intentionally
/// cancelled so this works for arbitrary combinations of scale, rotation, and
/// reflection.
Offset localDeltaFromViewportDelta({
  required Offset viewportDelta,
  required Matrix4 localToViewport,
}) {
  final inverse = Matrix4.tryInvert(Matrix4.copy(localToViewport));
  if (inverse == null) return Offset.zero;

  final origin = MatrixUtils.transformPoint(inverse, Offset.zero);
  final endpoint = MatrixUtils.transformPoint(inverse, viewportDelta);
  return endpoint - origin;
}

Map<CropHandlePosition, Offset> cropHandleViewportCenters({
  required Size croppedSize,
  required Offset photoCanvasOffset,
  required Matrix4 photoLocalTransform,
  required Matrix4 canvasToViewport,
  Offset viewportOffset = Offset.zero,
}) {
  return <CropHandlePosition, Offset>{
    for (final position in CropHandlePosition.values)
      position: MatrixUtils.transformPoint(
            canvasToViewport,
            photoCanvasOffset +
                MatrixUtils.transformPoint(
                  photoLocalTransform,
                  position.alignment.alongSize(croppedSize),
                ),
          ) +
          viewportOffset,
  };
}

Rect photoVisualBounds({
  required double width,
  required double height,
  required Rect cropRect,
  required double rotation,
  required bool flipX,
}) {
  final croppedSize = Size(
    width * cropRect.width.clamp(0.0, 1.0),
    height * cropRect.height.clamp(0.0, 1.0),
  );
  return MatrixUtils.transformRect(
    photoVisualTransform(
      width: width,
      height: height,
      rotation: rotation,
      flipX: flipX,
    ),
    Offset.zero & croppedSize,
  );
}

Rect calcCropRect(
  Offset delta,
  bool isLeft,
  bool isTop,
  Rect cropRect,
  double w,
  double h, {
  bool adjustHorizontal = true,
  bool adjustVertical = true,
}) {
  if (w <= 0 || h <= 0) return cropRect;

  final dxNorm = delta.dx / w;
  final dyNorm = delta.dy / h;

  // Keep the opposite edge fixed while clamping the edge being dragged. The
  // old implementation swapped edges when a handle crossed its opposite
  // edge, which made an out-of-bounds drag move or collapse the other side.
  final currentLeft = cropRect.left.clamp(0.0, 1.0).toDouble();
  final currentTop = cropRect.top.clamp(0.0, 1.0).toDouble();
  final currentRight = cropRect.right.clamp(0.0, 1.0).toDouble();
  final currentBottom = cropRect.bottom.clamp(0.0, 1.0).toDouble();

  double left = currentLeft;
  double top = currentTop;
  double right = currentRight;
  double bottom = currentBottom;

  if (adjustHorizontal && isLeft) {
    left = (currentLeft + dxNorm)
        .clamp(0.0, (currentRight - _minimumCropSize).clamp(0.0, 1.0))
        .toDouble();
  } else if (adjustHorizontal) {
    right = (currentRight + dxNorm)
        .clamp((currentLeft + _minimumCropSize).clamp(0.0, 1.0), 1.0)
        .toDouble();
  }

  if (adjustVertical && isTop) {
    top = (currentTop + dyNorm)
        .clamp(0.0, (currentBottom - _minimumCropSize).clamp(0.0, 1.0))
        .toDouble();
  } else if (adjustVertical) {
    bottom = (currentBottom + dyNorm)
        .clamp((currentTop + _minimumCropSize).clamp(0.0, 1.0), 1.0)
        .toDouble();
  }

  return Rect.fromLTRB(left, top, right, bottom);
}

class ScreenSpaceCropHandle extends StatelessWidget {
  final CropHandlePosition position;
  final double rotation;
  final bool flipX;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final VoidCallback? onPanCancel;

  const ScreenSpaceCropHandle({
    super.key,
    required this.position,
    required this.rotation,
    required this.flipX,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.onPanCancel,
  });

  @override
  Widget build(BuildContext context) {
    final visual = position.isCorner
        ? SizedBox.square(
            dimension: cropCornerVisualSize,
            child: CustomPaint(
              painter: _CornerHandlePainter(
                isLeft: position.isLeft,
                isTop: position.isTop,
              ),
            ),
          )
        : SizedBox(
            width: position.adjustsHorizontal ? 28 : 18,
            height: position.adjustsHorizontal ? 18 : 28,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.transparent,
                border: Border.all(color: Colors.white, width: 1.0),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          );

    return MouseRegion(
      cursor: position.adjustsHorizontal && !position.adjustsVertical
          ? SystemMouseCursors.resizeLeftRight
          : !position.adjustsHorizontal && position.adjustsVertical
              ? SystemMouseCursors.resizeUpDown
              : SystemMouseCursors.precise,
      child: GestureDetector(
        key: ValueKey('crop-handle-${position.name}'),
        behavior: HitTestBehavior.opaque,
        onPanStart: onPanStart,
        onPanUpdate: onPanUpdate,
        onPanEnd: onPanEnd,
        onPanCancel: onPanCancel,
        child: SizedBox.square(
          dimension: cropHandleHitTargetSize,
          child: Center(
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..rotateZ(rotation)
                ..scaleByDouble(flipX ? -1.0 : 1.0, 1.0, 1.0, 1.0),
              child: visual,
            ),
          ),
        ),
      ),
    );
  }
}

class _CornerHandlePainter extends CustomPainter {
  final bool isLeft;
  final bool isTop;

  const _CornerHandlePainter({
    required this.isLeft,
    required this.isTop,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final corner = Offset(isLeft ? 0.0 : size.width, isTop ? 0.0 : size.height);
    const double len = 5.0;
    const double stroke = 1.2;

    final white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.square;

    final red = Paint()
      ..color = const Color(0xFFE53935)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..strokeCap = StrokeCap.square;

    final horizontalEnd = Offset(
      corner.dx + (isLeft ? len : -len),
      corner.dy,
    );
    final verticalEnd = Offset(
      corner.dx,
      corner.dy + (isTop ? len : -len),
    );

    canvas.drawLine(corner, horizontalEnd, white);
    canvas.drawLine(corner, verticalEnd, white);

    final redLen = 3.0;
    final redHorizontalEnd = Offset(
      corner.dx + (isLeft ? redLen : -redLen),
      corner.dy,
    );
    final redVerticalEnd = Offset(
      corner.dx,
      corner.dy + (isTop ? redLen : -redLen),
    );

    canvas.drawLine(corner, redHorizontalEnd, red);
    canvas.drawLine(corner, redVerticalEnd, red);
  }

  @override
  bool shouldRepaint(covariant _CornerHandlePainter oldDelegate) {
    return oldDelegate.isLeft != isLeft || oldDelegate.isTop != isTop;
  }
}
