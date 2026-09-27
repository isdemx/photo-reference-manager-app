import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/utils/collage_added_photo_layout.dart';

void main() {
  test('single photo fills 80 percent and is centered in visible viewport', () {
    final layout = calculateAddedPhotoLayout(
      itemSizes: const <Size>[Size(400, 200)],
      visibleViewport: const Rect.fromLTWH(0, 20, 1000, 600),
      canvasScale: 2,
    );

    expect(layout, hasLength(1));
    expect(layout.single.scale, closeTo(1, 0.0001));
    expect(layout.single.screenOffset, const Offset(100, 120));
  });

  test('multiple photos use 50 percent and center the whole cascade', () {
    final layout = calculateAddedPhotoLayout(
      itemSizes: const <Size>[Size(200, 100), Size(100, 200)],
      visibleViewport: const Rect.fromLTWH(0, 0, 1000, 600),
      canvasScale: 1,
    );

    expect(layout, hasLength(2));
    expect(layout[0].scale, closeTo(2.5, 0.0001));
    expect(layout[1].scale, closeTo(1.5, 0.0001));
    expect(
      layout[1].screenOffset - layout[0].screenOffset,
      const Offset(50, 50),
    );

    final bounds = (layout[0].screenOffset & const Size(500, 250))
        .expandToInclude(layout[1].screenOffset & const Size(150, 300));
    expect(bounds.center, const Offset(500, 300));
  });

  test('large batches keep their centered cascade inside the viewport', () {
    final layout = calculateAddedPhotoLayout(
      itemSizes: List<Size>.filled(11, const Size(100, 100)),
      visibleViewport: const Rect.fromLTWH(0, 0, 500, 500),
      canvasScale: 1,
    );

    final firstRect = layout.first.screenOffset & const Size(250, 250);
    final lastRect = layout.last.screenOffset & const Size(250, 250);
    final bounds = firstRect.expandToInclude(lastRect);
    expect(bounds.center, const Offset(250, 250));
    expect(bounds.left, greaterThanOrEqualTo(0));
    expect(bounds.right, lessThanOrEqualTo(500));
  });
}
