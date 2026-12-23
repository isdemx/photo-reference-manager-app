import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';

void main() {
  test('embedded Canvas autosave stays closed until hydration completes', () {
    final gate = EmbeddedCollageAutosaveGate();

    expect(gate.canSave, isFalse,
        reason: 'initial rebuilds must not overwrite saved zoom and pan');
    gate.markHydrated();
    expect(gate.canSave, isTrue);
  });

  test('new Concept Canvas starts at three quarters of logarithmic zoom', () {
    final scale = CollageZoomMath.scaleForSlider(
      position: .75,
      minScale: .9,
      maxScale: 60,
    );

    expect(
      CollageZoomMath.sliderForScale(
        scale: scale,
        minScale: .9,
        maxScale: 60,
      ),
      closeTo(.75, 1e-9),
    );
    expect(scale, greaterThan(20));
    expect(scale, lessThan(22));
  });

  test('trackpad canvas helper only pans and never changes canvas zoom', () {
    final current = TransformMath.matrixFromOffsetScale(
      const Offset(-240, 80),
      1.5,
    );
    const canvasPoint = Offset(40, 70);
    final screenPointBefore = MatrixUtils.transformPoint(current, canvasPoint);

    final result = TransformMath.trackpadCanvasPan(
      current: current,
      panDelta: const Offset(30, -12),
      itemGestureActive: false,
    );

    final screenPointAfter = MatrixUtils.transformPoint(result, canvasPoint);
    expect(screenPointAfter - screenPointBefore, const Offset(30, -12));
    expect(TransformMath.getScale(result), 1.5);
  });

  test('trackpad canvas helper does nothing without pan', () {
    final current = TransformMath.matrixFromOffsetScale(
      const Offset(-240, 80),
      1.5,
    );
    final before = current.storage.toList();

    final result = TransformMath.trackpadCanvasPan(
      current: current,
      panDelta: Offset.zero,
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
      itemGestureActive: true,
    );

    expect(identical(result, current), isTrue);
    expect(result.storage, orderedEquals(before));
  });

  test('two-finger canvas pan is screen-space invariant at every zoom', () {
    const panDelta = Offset(7, -4);
    const canvasPoint = Offset(120, 85);

    for (final canvasScale in <double>[0.5, 1, 2, 60]) {
      final current = TransformMath.matrixFromOffsetScale(
        const Offset(10, 15),
        canvasScale,
      );
      final screenPointBefore = MatrixUtils.transformPoint(
        current,
        canvasPoint,
      );

      final result = TransformMath.trackpadCanvasPan(
        current: current,
        panDelta: panDelta,
        itemGestureActive: false,
      );
      final screenPointAfter = MatrixUtils.transformPoint(result, canvasPoint);

      expect(
        screenPointAfter - screenPointBefore,
        panDelta,
        reason: 'canvasScale=$canvasScale',
      );
      expect(
        TransformMath.getScale(result),
        closeTo(canvasScale, 1e-9),
        reason: 'canvasScale=$canvasScale',
      );
      expect(
        TransformMath.getTranslation(result),
        const Offset(17, 11),
        reason: 'pan direction must remain unchanged at scale=$canvasScale',
      );
    }
  });

  testWidgets('trackpad pan over photo is routed only to canvas', (
    tester,
  ) async {
    const panDelta = Offset(26, -14);
    var canvasPan = Offset.zero;
    var photoGestureStarts = 0;
    var photoGestureUpdates = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: Listener(
            onPointerPanZoomUpdate: (event) {
              canvasPan += event.panDelta;
            },
            child: PhotoTransformGestureDetector(
              key: const ValueKey('photo'),
              behavior: HitTestBehavior.opaque,
              onScaleStart: (_) => photoGestureStarts += 1,
              onScaleUpdate: (_) => photoGestureUpdates += 1,
              child: const SizedBox(width: 200, height: 160),
            ),
          ),
        ),
      ),
    );

    final trackpad = TestPointer(1, PointerDeviceKind.trackpad);
    final photoCenter = tester.getCenter(find.byKey(const ValueKey('photo')));
    await tester.sendEventToBinding(trackpad.panZoomStart(photoCenter));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(photoCenter, pan: panDelta, scale: 1.25),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump();

    expect(canvasPan, panDelta);
    expect(photoGestureStarts, 0);
    expect(photoGestureUpdates, 0);
  });

  testWidgets('embedded canvas routes two-finger trackpad gestures to canvas', (
    tester,
  ) async {
    var canvasPan = Offset.zero;
    var photoGestureStarts = 0;
    var photoGestureUpdates = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: Listener(
            onPointerPanZoomUpdate: (event) {
              canvasPan += event.panDelta;
            },
            child: PhotoTransformGestureDetector(
              key: const ValueKey('embedded-photo'),
              behavior: HitTestBehavior.opaque,
              onScaleStart: (_) => photoGestureStarts += 1,
              onScaleUpdate: (_) => photoGestureUpdates += 1,
              child: const SizedBox(width: 200, height: 160),
            ),
          ),
        ),
      ),
    );

    final trackpad = TestPointer(1, PointerDeviceKind.trackpad);
    final center = tester.getCenter(
      find.byKey(const ValueKey('embedded-photo')),
    );
    await tester.sendEventToBinding(trackpad.panZoomStart(center));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(
        center,
        pan: const Offset(24, -10),
        scale: 1.25,
      ),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump();

    expect(canvasPan, const Offset(24, -10));
    expect(photoGestureStarts, 0);
    expect(photoGestureUpdates, 0);
  });

  testWidgets('photo transform recognizer keeps mouse drag and touch pinch', (
    tester,
  ) async {
    var mousePan = Offset.zero;
    var maxTouchScale = 1.0;

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: PhotoTransformGestureDetector(
            key: const ValueKey('photo'),
            behavior: HitTestBehavior.opaque,
            onScaleUpdate: (details) {
              mousePan += details.focalPointDelta;
              maxTouchScale = math.max(maxTouchScale, details.scale);
            },
            child: const SizedBox(width: 240, height: 200),
          ),
        ),
      ),
    );

    final photo = find.byKey(const ValueKey('photo'));
    await tester.drag(
      photo,
      const Offset(18, -9),
      kind: PointerDeviceKind.mouse,
    );
    expect(mousePan.dx, closeTo(18, 1e-9));
    expect(mousePan.dy, closeTo(-9, 1e-9));

    final center = tester.getCenter(photo);
    final first = await tester.startGesture(
      center - const Offset(20, 0),
      pointer: 2,
      kind: PointerDeviceKind.touch,
    );
    final second = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 3,
      kind: PointerDeviceKind.touch,
    );
    await first.moveTo(center - const Offset(45, 0));
    await second.moveTo(center + const Offset(45, 0));
    await first.up();
    await second.up();
    await tester.pump();

    expect(maxTouchScale, greaterThan(1));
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

  test('photo drag has constant screen displacement at every canvas zoom', () {
    const screenDelta = Offset(36, -18);

    for (final canvasScale in <double>[0.5, 1, 2, 60]) {
      final canvasTransform = TransformMath.matrixFromOffsetScale(
        const Offset(-240, 75),
        canvasScale,
      );
      final canvasDelta = localDeltaFromViewportDelta(
        viewportDelta: screenDelta,
        localToViewport: canvasTransform,
      );
      final projectedOrigin = MatrixUtils.transformPoint(
        canvasTransform,
        Offset.zero,
      );
      final projectedDelta = MatrixUtils.transformPoint(
            canvasTransform,
            canvasDelta,
          ) -
          projectedOrigin;

      expect(projectedDelta.dx, closeTo(screenDelta.dx, 1e-9));
      expect(projectedDelta.dy, closeTo(screenDelta.dy, 1e-9));
      expect(canvasDelta.dx, closeTo(screenDelta.dx / canvasScale, 1e-9));
      expect(canvasDelta.dy, closeTo(screenDelta.dy / canvasScale, 1e-9));
    }
  });

  test('editing drag remains screen invariant through crop flip and rotation',
      () {
    const screenDelta = Offset(27, -13);
    const cropRect = Rect.fromLTRB(0.2, 0.1, 0.85, 0.9);

    for (final canvasScale in <double>[0.5, 1, 2, 60]) {
      final canvasTransform = TransformMath.matrixFromOffsetScale(
        const Offset(90, -35),
        canvasScale,
      );
      final photoTransform = photoVisualTransform(
        width: 180 * cropRect.width,
        height: 120 * cropRect.height,
        rotation: math.pi / 5,
        flipX: true,
      );
      final localToViewport = canvasTransform.clone()..multiply(photoTransform);
      final localDelta = localDeltaFromViewportDelta(
        viewportDelta: screenDelta,
        localToViewport: localToViewport,
      );
      final projectedOrigin = MatrixUtils.transformPoint(
        localToViewport,
        Offset.zero,
      );
      final projectedDelta = MatrixUtils.transformPoint(
            localToViewport,
            localDelta,
          ) -
          projectedOrigin;

      expect(projectedDelta.dx, closeTo(screenDelta.dx, 1e-8));
      expect(projectedDelta.dy, closeTo(screenDelta.dy, 1e-8));
    }
  });

  test('flipped crop handle drag updates the visually matching local edge', () {
    const canvasScale = 2.0;
    const initialCrop = Rect.fromLTRB(0.2, 0.1, 0.8, 0.9);
    final canvasTransform = TransformMath.matrixFromOffsetScale(
      const Offset(20, 30),
      canvasScale,
    );
    final photoTransform = photoVisualTransform(
      width: 100,
      height: 80,
      rotation: math.pi / 6,
      flipX: true,
    );
    final localToViewport = canvasTransform.clone()..multiply(photoTransform);

    const localHandleDelta = Offset(-10, 0);
    final origin = MatrixUtils.transformPoint(localToViewport, Offset.zero);
    final endpoint = MatrixUtils.transformPoint(
      localToViewport,
      localHandleDelta,
    );
    final recoveredLocalDelta = localDeltaFromViewportDelta(
      viewportDelta: endpoint - origin,
      localToViewport: localToViewport,
    );
    final updated = calcCropRect(
      recoveredLocalDelta,
      true,
      false,
      initialCrop,
      100,
      80,
      adjustVertical: false,
    );

    expect(updated.left, closeTo(0.1, 1e-9));
    expect(updated.right, initialCrop.right);
    expect(updated.top, initialCrop.top);
    expect(updated.bottom, initialCrop.bottom);
  });
}
