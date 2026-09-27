import 'package:flutter/material.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';

const double _minimumCropSize = 0.01;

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

Offset canvasDragDeltaFromGlobalFocalPoints({
  required Offset previousGlobalFocalPoint,
  required Offset globalFocalPoint,
  required double canvasScale,
}) {
  if (!canvasScale.isFinite || canvasScale.abs() < 1e-9) {
    return Offset.zero;
  }
  return (globalFocalPoint - previousGlobalFocalPoint) / canvasScale;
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

bool isCropHandleHit(
  Offset position,
  Rect cropRect, {
  double hitSlop = 18.0,
}) {
  if (cropRect.isEmpty) return false;

  final expanded = cropRect.inflate(hitSlop);
  final withinVerticalSpan =
      position.dy >= expanded.top && position.dy <= expanded.bottom;
  final withinHorizontalSpan =
      position.dx >= expanded.left && position.dx <= expanded.right;
  final nearVerticalEdge = (position.dx - cropRect.left).abs() <= hitSlop ||
      (position.dx - cropRect.right).abs() <= hitSlop;
  final nearHorizontalEdge = (position.dy - cropRect.top).abs() <= hitSlop ||
      (position.dy - cropRect.bottom).abs() <= hitSlop;

  return (nearVerticalEdge && withinVerticalSpan) ||
      (nearHorizontalEdge && withinHorizontalSpan);
}

bool shouldStartPhotoScaleGesture({
  required bool isEditing,
  required Offset localPosition,
  required Rect cropRect,
}) {
  return !isEditing || !isCropHandleHit(localPosition, cropRect);
}

List<Widget> buildCropHandles(
  CollagePhotoState item,
  double w,
  double h,
  void Function(Rect) onUpdateCropRect, {
  VoidCallback? onDragStart,
  VoidCallback? onDragEnd,
  VoidCallback? onDragCancel,
}) {
  final handles = <Widget>[];

  Widget cornerHandlePaint({
    required bool isLeft,
    required bool isTop,
  }) {
    return SizedBox(
      width: 9,
      height: 9,
      child: CustomPaint(
        painter: _CornerHandlePainter(
          isLeft: isLeft,
          isTop: isTop,
        ),
      ),
    );
  }

  Widget cornerWidget({
    required Alignment alignment,
    required bool isLeft,
    required bool isTop,
  }) {
    return Positioned.fill(
      child: Align(
        alignment: alignment,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onPanStart: (_) => onDragStart?.call(),
          onPanUpdate: (details) {
            final newRect = calcCropRect(
              details.delta,
              isLeft,
              isTop,
              item.cropRect,
              w,
              h,
            );
            onUpdateCropRect(newRect);
          },
          onPanEnd: (_) => onDragEnd?.call(),
          onPanCancel: onDragCancel,
          child: SizedBox(
            width: 12,
            height: 12,
            child: cornerHandlePaint(isLeft: isLeft, isTop: isTop),
          ),
        ),
      ),
    );
  }

  Widget edgeWidget({
    required Alignment alignment,
    required bool isLeft,
    required bool isTop,
    required bool horizontal,
  }) {
    return Positioned.fill(
      child: Align(
        alignment: alignment,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => onDragStart?.call(),
          onPanUpdate: (details) {
            final newRect = calcCropRect(
              details.delta,
              isLeft,
              isTop,
              item.cropRect,
              w,
              h,
              adjustHorizontal: horizontal,
              adjustVertical: !horizontal,
            );
            onUpdateCropRect(newRect);
          },
          onPanEnd: (_) => onDragEnd?.call(),
          onPanCancel: onDragCancel,
          child: SizedBox(
            width: horizontal ? 28 : 18,
            height: horizontal ? 18 : 28,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.transparent,
                border: Border.all(color: Colors.white, width: 1.0),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // четыре угла
  handles.add(
      cornerWidget(alignment: Alignment.topLeft, isLeft: true, isTop: true));
  handles.add(
      cornerWidget(alignment: Alignment.topRight, isLeft: false, isTop: true));
  handles.add(cornerWidget(
      alignment: Alignment.bottomLeft, isLeft: true, isTop: false));
  handles.add(cornerWidget(
      alignment: Alignment.bottomRight, isLeft: false, isTop: false));

  handles.add(edgeWidget(
    alignment: Alignment.centerLeft,
    isLeft: true,
    isTop: false,
    horizontal: true,
  ));
  handles.add(edgeWidget(
    alignment: Alignment.centerRight,
    isLeft: false,
    isTop: false,
    horizontal: true,
  ));
  handles.add(edgeWidget(
    alignment: Alignment.topCenter,
    isLeft: false,
    isTop: true,
    horizontal: false,
  ));
  handles.add(edgeWidget(
    alignment: Alignment.bottomCenter,
    isLeft: false,
    isTop: false,
    horizontal: false,
  ));

  return handles;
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
