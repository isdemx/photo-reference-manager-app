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

  test('new photo has the same centered screen size at extreme canvas zoom',
      () {
    const viewport = Rect.fromLTWH(0, 0, 1000, 600);
    const source = Size(400, 200);

    for (final zoom in <double>[0.5, 1, 8, 60]) {
      final layout = calculateAddedPhotoLayout(
        itemSizes: const <Size>[source],
        visibleViewport: viewport,
        canvasScale: zoom,
      ).single;
      final screenSize = Size(
        source.width * layout.scale * zoom,
        source.height * layout.scale * zoom,
      );
      final screenBounds = layout.screenOffset & screenSize;

      expect(screenSize, const Size(800, 400), reason: 'zoom=$zoom');
      expect(screenBounds.center, viewport.center, reason: 'zoom=$zoom');
      expect(screenBounds.left, greaterThanOrEqualTo(viewport.left));
      expect(screenBounds.right, lessThanOrEqualTo(viewport.right));
    }
  });

  test('context-menu import centers new photos on the requested point', () {
    const requestedCenter = Offset(760, 180);
    const baseViewport = Rect.fromLTWH(0, 0, 1000, 600);
    final placementViewport = baseViewport.shift(
      requestedCenter - baseViewport.center,
    );
    final layout = calculateAddedPhotoLayout(
      itemSizes: const <Size>[Size(400, 200)],
      visibleViewport: placementViewport,
      canvasScale: 2,
    ).single;
    final screenSize = Size(
      400 * layout.scale * 2,
      200 * layout.scale * 2,
    );

    expect((layout.screenOffset & screenSize).center, requestedCenter);
  });

  test('gallery drop keeps the card screen size and centers it on pointer', () {
    for (final zoom in <double>[.5, 1, 4, 20]) {
      final layout = calculateDroppedPhotoLayout(
        itemSizes: const <Size>[Size(300, 200)],
        sourceDisplaySizes: const <Size>[Size(180, 120)],
        dropPoint: const Offset(640, 360),
        canvasScale: zoom,
      ).single;
      final screenSize = Size(
        300 * layout.scale * zoom,
        200 * layout.scale * zoom,
      );
      expect(screenSize, const Size(180, 120), reason: 'zoom=$zoom');
      expect(
        (layout.screenOffset & screenSize).center,
        const Offset(640, 360),
        reason: 'zoom=$zoom',
      );
      expect(layout.rotation, 0);
    }
  });

  test('single gallery drop preserves the pointer anchor within the card', () {
    final layout = calculateDroppedPhotoLayout(
      itemSizes: const <Size>[Size(300, 200)],
      sourceDisplaySizes: const <Size>[Size(180, 120)],
      dropPoint: const Offset(640, 360),
      canvasScale: 3,
      sourceDragAnchor: const Offset(30, 24),
    ).single;

    expect(layout.screenOffset, const Offset(610, 336));
  });

  test('batch drop forms a wider upright circular deck around the pointer', () {
    final layout = calculateDroppedPhotoLayout(
      itemSizes: List<Size>.filled(4, const Size(200, 100)),
      sourceDisplaySizes: List<Size>.filled(4, const Size(160, 80)),
      dropPoint: const Offset(500, 300),
      canvasScale: 2,
    );

    expect(layout, hasLength(4));
    for (var i = 0; i < layout.length; i++) {
      final screenSize = Size(
        200 * layout[i].scale * 2,
        100 * layout[i].scale * 2,
      );
      expect(screenSize, const Size(160, 80));
      expect(layout[i].rotation, 0);
    }
    final centers = <Offset>[
      for (final item in layout)
        (item.screenOffset & const Size(160, 80)).center,
    ];
    expect(centers[0].dx, closeTo(500, .0001));
    expect(centers[0].dy, closeTo(252, .0001));
    expect(centers[1].dx, closeTo(548, .0001));
    expect(centers[1].dy, closeTo(300, .0001));
    expect(centers[2].dy, greaterThan(300));
    expect(centers[3].dx, lessThan(500));
  });
}
