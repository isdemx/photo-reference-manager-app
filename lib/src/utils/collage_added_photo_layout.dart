import 'dart:math' as math;

import 'package:flutter/widgets.dart';

class AddedPhotoLayout {
  final double scale;
  final Offset screenOffset;

  const AddedPhotoLayout({
    required this.scale,
    required this.screenOffset,
  });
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
