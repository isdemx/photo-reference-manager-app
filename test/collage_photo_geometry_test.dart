import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';

void main() {
  test('horizontal flip moves cropped visual bounds to the visible side', () {
    final bounds = photoVisualBounds(
      width: 100,
      height: 80,
      cropRect: const Rect.fromLTRB(0.25, 0, 1, 1),
      rotation: 0,
      flipX: true,
    );

    expect(bounds, const Rect.fromLTRB(25, 0, 100, 80));
  });

  test('crop bounds stay unchanged without a flip', () {
    final bounds = photoVisualBounds(
      width: 100,
      height: 80,
      cropRect: const Rect.fromLTRB(0.25, 0, 1, 1),
      rotation: 0,
      flipX: false,
    );

    expect(bounds, const Rect.fromLTRB(0, 0, 75, 80));
  });

  test('rotation bounds are calculated from the visible crop only', () {
    final bounds = photoVisualBounds(
      width: 100,
      height: 80,
      cropRect: const Rect.fromLTRB(0, 0, 0.5, 1),
      rotation: math.pi / 2,
      flipX: false,
    );

    expect(bounds.left, closeTo(10, 1e-9));
    expect(bounds.top, closeTo(-10, 1e-9));
    expect(bounds.width, closeTo(80, 1e-9));
    expect(bounds.height, closeTo(50, 1e-9));
  });

  testWidgets('flipped crop only receives taps on its painted area',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 120,
          height: 100,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: Transform(
                  transform: photoVisualTransform(
                    width: 100,
                    height: 80,
                    rotation: 0,
                    flipX: true,
                  ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                    child: const SizedBox(width: 75, height: 80),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tapAt(const Offset(90, 40));
    await tester.pump();
    expect(taps, 1);

    await tester.tapAt(const Offset(10, 40));
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets(
      'horizontal flip and crop preserve screen drag direction in canvas',
      (tester) async {
    var canvasPosition = const Offset(10, 20);
    Offset? previousGlobalFocalPoint;
    final canvasTransform = Matrix4.identity();

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 160,
          height: 100,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                child: Transform(
                  transform: photoVisualTransform(
                    width: 100,
                    height: 80,
                    rotation: 0,
                    flipX: true,
                  ),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (details) {
                      previousGlobalFocalPoint = details.focalPoint;
                    },
                    onScaleUpdate: (details) {
                      canvasPosition += localDeltaFromViewportDelta(
                        viewportDelta:
                            details.focalPoint - previousGlobalFocalPoint!,
                        localToViewport: canvasTransform,
                      );
                      previousGlobalFocalPoint = details.focalPoint;
                    },
                    child: const SizedBox(width: 75, height: 80),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.dragFrom(const Offset(90, 40), const Offset(30, -10));
    await tester.pump();

    expect(canvasPosition.dx, greaterThan(10));
    expect(canvasPosition.dy, lessThan(20));
  });
}
