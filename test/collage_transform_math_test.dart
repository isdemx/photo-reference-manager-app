import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';

void main() {
  test('trackpad pinch does not change the canvas matrix', () {
    final current = TransformMath.matrixFromOffsetScale(
      const Offset(-240, 80),
      1.5,
    );
    final before = current.storage.toList();

    final result = TransformMath.trackpadCanvasPan(
      current: current,
      panDelta: const Offset(30, -12),
      gestureScale: 1.4,
      itemGestureActive: false,
    );

    expect(identical(result, current), isTrue);
    expect(result.storage, orderedEquals(before));
  });

  test('photo gesture prevents competing canvas pan', () {
    final current = TransformMath.matrixFromOffsetScale(
      const Offset(20, 35),
      2,
    );
    final before = current.storage.toList();

    final result = TransformMath.trackpadCanvasPan(
      current: current,
      panDelta: const Offset(16, 9),
      gestureScale: 1,
      itemGestureActive: true,
    );

    expect(identical(result, current), isTrue);
    expect(result.storage, orderedEquals(before));
  });

  test('pure two-finger pan keeps the existing canvas pan behavior', () {
    final current = TransformMath.matrixFromOffsetScale(
      const Offset(10, 15),
      1,
    );

    final result = TransformMath.trackpadCanvasPan(
      current: current,
      panDelta: const Offset(7, -4),
      gestureScale: 1,
      itemGestureActive: false,
    );

    expect(TransformMath.getScale(result), 1);
    expect(TransformMath.getTranslation(result), const Offset(17, 11));
  });

  test('off-center photo pinch keeps the bottom-right focal point fixed', () {
    const startScale = 1.5;
    const startOffset = Offset(120, 70);
    const startFocalPoint = Offset(410, 285);

    final unchanged = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: startFocalPoint,
      currentCanvasFocalPoint: startFocalPoint,
      gestureScale: 1,
      minScale: 0.05,
      maxScale: 12,
    );
    expect(unchanged.scale, startScale);
    expect(unchanged.offset, startOffset);

    final zoomed = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: startFocalPoint,
      currentCanvasFocalPoint: startFocalPoint,
      gestureScale: 2,
      minScale: 0.05,
      maxScale: 12,
    );
    final anchoredVector = startFocalPoint - startOffset;
    final mappedFocal =
        zoomed.offset + anchoredVector * (zoomed.scale / startScale);

    expect(mappedFocal.dx, closeTo(startFocalPoint.dx, 1e-9));
    expect(mappedFocal.dy, closeTo(startFocalPoint.dy, 1e-9));
  });

  test('photo scale clamp stays anchored without a jump', () {
    const startScale = 10.0;
    const startOffset = Offset(-40, 25);
    const focalPoint = Offset(360, 240);

    final atMax = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: focalPoint,
      currentCanvasFocalPoint: focalPoint,
      gestureScale: 2,
      minScale: 0.05,
      maxScale: 12,
    );
    final beyondMax = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: focalPoint,
      currentCanvasFocalPoint: focalPoint,
      gestureScale: 4,
      minScale: 0.05,
      maxScale: 12,
    );

    expect(atMax.scale, 12);
    expect(beyondMax.scale, 12);
    expect(beyondMax.offset, atMax.offset);
  });

  test('flip crop and rotation do not mirror photo pan or focal zoom', () {
    const startScale = 1.0;
    const startOffset = Offset(200, 140);
    const cropRect = Rect.fromLTRB(0.25, 0.1, 1, 0.9);
    final croppedLocalPoint = Offset(
      100 * cropRect.width - 4,
      80 * cropRect.height - 4,
    );
    final transformedPoint = MatrixUtils.transformPoint(
      photoVisualTransform(
        width: 100,
        height: 80,
        rotation: math.pi / 6,
        flipX: true,
      ),
      croppedLocalPoint,
    );
    final startFocalPoint = startOffset + transformedPoint;
    const screenPan = Offset(24, -11);
    final currentFocalPoint = startFocalPoint + screenPan;

    final panned = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: startFocalPoint,
      currentCanvasFocalPoint: currentFocalPoint,
      gestureScale: 1,
      minScale: 0.05,
      maxScale: 12,
    );
    expect(panned.offset - startOffset, screenPan);

    final zoomed = TransformMath.photoScaleAroundFocal(
      startScale: startScale,
      startOffset: startOffset,
      startCanvasFocalPoint: startFocalPoint,
      currentCanvasFocalPoint: currentFocalPoint,
      gestureScale: 1.75,
      minScale: 0.05,
      maxScale: 12,
    );
    final mappedFocal = zoomed.offset + transformedPoint * zoomed.scale;
    expect(mappedFocal.dx, closeTo(currentFocalPoint.dx, 1e-9));
    expect(mappedFocal.dy, closeTo(currentFocalPoint.dy, 1e-9));
  });
}
