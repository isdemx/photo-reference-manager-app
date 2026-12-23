import 'dart:math' as math;

import 'package:flutter/widgets.dart';

class AddedPhotoLayout {
  final double scale;
  final Offset screenOffset;
  final double rotation;

  const AddedPhotoLayout({
    required this.scale,
    required this.screenOffset,
    this.rotation = 0,
  });
}

/// Places gallery cards at the pointer drop point while preserving their
/// current on-screen size. A batch is spread as an overlapping circular deck
/// around that point. Cards stay upright so a multi-selection never mutates
/// their visual rotation just because it was dragged as a group.
List<AddedPhotoLayout> calculateDroppedPhotoLayout({
  required List<Size> itemSizes,
  required List<Size> sourceDisplaySizes,
  required Offset dropPoint,
  required double canvasScale,
  Offset? sourceDragAnchor,
}) {
  if (itemSizes.isEmpty || canvasScale <= 0) {
    return const <AddedPhotoLayout>[];
  }

  final targetSizes = <Size>[
    for (var i = 0; i < itemSizes.length; i++)
      i < sourceDisplaySizes.length &&
              sourceDisplaySizes[i].width > 0 &&
              sourceDisplaySizes[i].height > 0
          ? sourceDisplaySizes[i]
          : itemSizes[i],
  ];
  final largestShortSide = targetSizes.fold<double>(
    0,
    (largest, size) => math.max(largest, math.min(size.width, size.height)),
  );
  final radius = itemSizes.length == 1
      ? 0.0
      : (largestShortSide * .48).clamp(48.0, 168.0).toDouble();

  return <AddedPhotoLayout>[
    for (var i = 0; i < itemSizes.length; i++)
      (() {
        final natural = itemSizes[i];
        final target = targetSizes[i];
        final scale = natural.width <= 0 || natural.height <= 0
            ? 1.0
            : math.min(
                target.width / (natural.width * canvasScale),
                target.height / (natural.height * canvasScale),
              );
        final screenSize = Size(
          natural.width * scale * canvasScale,
          natural.height * scale * canvasScale,
        );
        final angle =
            itemSizes.length == 1 ? 0.0 : (math.pi * 2 * i / itemSizes.length);
        final center = itemSizes.length == 1 && sourceDragAnchor != null
            ? dropPoint +
                Offset(
                  screenSize.width / 2 - sourceDragAnchor.dx,
                  screenSize.height / 2 - sourceDragAnchor.dy,
                )
            : dropPoint +
                Offset(
                  math.sin(angle) * radius,
                  -math.cos(angle) * radius,
                );
        return AddedPhotoLayout(
          scale: scale,
          screenOffset:
              center - Offset(screenSize.width / 2, screenSize.height / 2),
          rotation: 0,
        );
      })(),
  ];
}

/// Lays out one import operation in viewport coordinates.
///
/// A single item occupies up to 80% of the visible viewport. A batch uses 50%
/// items and centers the bounding box of their diagonal cascade.
List<AddedPhotoLayout> calculateAddedPhotoLayout({
  required List<Size> itemSizes,
  required Rect visibleViewport,
  required double canvasScale,
}) {
  if (itemSizes.isEmpty ||
      visibleViewport.width <= 0 ||
      visibleViewport.height <= 0 ||
      canvasScale <= 0) {
    return const <AddedPhotoLayout>[];
  }

  final coverage = itemSizes.length == 1 ? 0.8 : 0.5;
  final scales = <double>[];
  final screenSizes = <Size>[];
  for (final size in itemSizes) {
    if (size.width <= 0 || size.height <= 0) {
      scales.add(1.0);
      screenSizes.add(size);
      continue;
    }
    final scale = math.min(
      visibleViewport.width * coverage / (size.width * canvasScale),
      visibleViewport.height * coverage / (size.height * canvasScale),
    );
    scales.add(scale);
    screenSizes.add(Size(
      size.width * scale * canvasScale,
      size.height * scale * canvasScale,
    ));
  }

  var cascadeStep = Offset.zero;
  if (itemSizes.length > 1) {
    final gaps = itemSizes.length - 1;
    cascadeStep = Offset(
      math.min(50.0, visibleViewport.width * 0.4 / gaps),
      math.min(50.0, visibleViewport.height * 0.4 / gaps),
    );
  }

  Rect? bounds;
  final relativeOffsets = <Offset>[];
  for (var i = 0; i < itemSizes.length; i++) {
    final offset = Offset(cascadeStep.dx * i, cascadeStep.dy * i);
    relativeOffsets.add(offset);
    final itemBounds = offset & screenSizes[i];
    bounds = bounds == null ? itemBounds : bounds.expandToInclude(itemBounds);
  }

  final origin = visibleViewport.center - bounds!.center;
  return <AddedPhotoLayout>[
    for (var i = 0; i < itemSizes.length; i++)
      AddedPhotoLayout(
        scale: scales[i],
        screenOffset: origin + relativeOffsets[i],
      ),
  ];
}
