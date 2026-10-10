import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';

void main() {
  const initial = Rect.fromLTRB(0.2, 0.2, 0.8, 0.8);

  test('clamps top-left without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(-1000, -1000),
      true,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, 0.0);
    expect(result.top, 0.0);
    expect(result.right, initial.right);
    expect(result.bottom, initial.bottom);
  });

  test('clamps top-right without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(1000, -1000),
      false,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, initial.left);
    expect(result.top, 0.0);
    expect(result.right, 1.0);
    expect(result.bottom, initial.bottom);
  });

  test('clamps bottom-left without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(-1000, 1000),
      true,
      false,
      initial,
      100,
      100,
    );

    expect(result.left, 0.0);
    expect(result.top, initial.top);
    expect(result.right, initial.right);
    expect(result.bottom, 1.0);
  });

  test('clamps bottom-right without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(1000, 1000),
      false,
      false,
      initial,
      100,
      100,
    );

    expect(result.left, initial.left);
    expect(result.top, initial.top);
    expect(result.right, 1.0);
    expect(result.bottom, 1.0);
  });

  test('keeps a minimum crop size when a handle crosses its opposite edge', () {
    final result = calcCropRect(
      const Offset(1000, 1000),
      true,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, closeTo(initial.right - 0.01, 1e-10));
    expect(result.top, closeTo(initial.bottom - 0.01, 1e-10));
    expect(result.right, initial.right);
    expect(result.bottom, initial.bottom);
  });

  test('horizontal drags only move horizontal edges for every corner', () {
    const corners = [
      (isLeft: true, isTop: true),
      (isLeft: false, isTop: true),
      (isLeft: true, isTop: false),
      (isLeft: false, isTop: false),
    ];

    for (final corner in corners) {
      final result = calcCropRect(
        const Offset(10, 0),
        corner.isLeft,
        corner.isTop,
        initial,
        100,
        100,
      );

      expect(result.top, initial.top);
      expect(result.bottom, initial.bottom);
    }
  });

  test('vertical drags only move vertical edges for every corner', () {
    const corners = [
      (isLeft: true, isTop: true),
      (isLeft: false, isTop: true),
      (isLeft: true, isTop: false),
      (isLeft: false, isTop: false),
    ];

    for (final corner in corners) {
      final result = calcCropRect(
        const Offset(0, 10),
        corner.isLeft,
        corner.isTop,
        initial,
        100,
        100,
      );

      expect(result.left, initial.left);
      expect(result.right, initial.right);
    }
  });

  test('right side handle only changes the right edge', () {
    final result = calcCropRect(
      const Offset(20, 35),
      false,
      false,
      initial,
      100,
      100,
      adjustHorizontal: true,
      adjustVertical: false,
    );

    expect(result.left, initial.left);
    expect(result.right, closeTo(1.0, 1e-10));
    expect(result.top, initial.top);
    expect(result.bottom, initial.bottom);
  });

  testWidgets('screen-space handles keep 44px layout at every canvas zoom',
      (tester) async {
    for (final canvasScale in <double>[0.5, 1, 2, 60]) {
      final canvasTransform = Matrix4.identity()
        ..translateByDouble(100, 100, 0, 1)
        ..scaleByDouble(canvasScale, canvasScale, 1, 1);
      final centers = cropHandleViewportCenters(
        croppedSize: const Size(1, 1),
        photoCanvasOffset: Offset.zero,
        photoLocalTransform: Matrix4.identity(),
        canvasToViewport: canvasTransform,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                for (final position in CropHandlePosition.values)
                  Positioned(
                    left: centers[position]!.dx - cropHandleHitTargetSize / 2,
                    top: centers[position]!.dy - cropHandleHitTargetSize / 2,
                    child: ScreenSpaceCropHandle(
                      position: position,
                      rotation: 0,
                      flipX: false,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );

      for (final position in CropHandlePosition.values) {
        expect(
          tester.getSize(find.byKey(ValueKey('crop-handle-${position.name}'))),
          const Size.square(cropHandleHitTargetSize),
          reason: 'canvas scale $canvasScale, handle ${position.name}',
        );
      }
    }
  });

  testWidgets('crop handle accepts drags across its full fixed hit target',
      (tester) async {
    var updates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ScreenSpaceCropHandle(
            position: CropHandlePosition.topLeft,
            rotation: 0,
            flipX: false,
            onPanUpdate: (_) => updates++,
          ),
        ),
      ),
    );

    final finder = find.byKey(const ValueKey('crop-handle-topLeft'));
    final center = tester.getCenter(finder);
    await tester.dragFrom(center + const Offset(20, 20), const Offset(15, 0));
    await tester.pump();

    expect(updates, greaterThan(0));
  });
}
