import 'dart:math' as math;

import 'package:photographers_reference_app/src/domain/entities/concept.dart';

/// Finds a stable free slot for an explicitly added canvas instance. Existing
/// cards are never rearranged; this only chooses the new card's first position.
class ConceptCanvasPlacement {
  static const double cardWidth = 170;
  static const double cardHeight = 210;
  static const double _origin = 120;
  static const double _step = 24;

  static CanvasPoint firstAvailable(Iterable<CanvasInstance> instances) {
    final occupied = instances.map(_bounds).toList(growable: false);
    for (var row = 0; row < 80; row++) {
      for (var column = 0; column < 80; column++) {
        final candidate = _Rect(
          _origin + column * (cardWidth + _step),
          _origin + row * (cardHeight + _step),
          cardWidth,
          cardHeight,
        );
        if (occupied.every((other) => !candidate.overlaps(other))) {
          return CanvasPoint(candidate.left, candidate.top);
        }
      }
    }
    // The deterministic scan always has a next row, even for an unusually
    // large board. It avoids a surprise overlap rather than compacting work.
    return CanvasPoint(_origin, _origin + 80 * (cardHeight + _step));
  }

  static _Rect _bounds(CanvasInstance instance) {
    // This mirrors the render tree exactly: the inner scale is anchored at
    // top-left, then the outer rotation uses Flutter's default centre pivot
    // of the *unscaled* layout box. A simple x/y plus transformed width would
    // miss the paint that grows left/up from that pivot.
    const pivotX = cardWidth / 2;
    const pivotY = cardHeight / 2;
    final cosine = math.cos(instance.rotation);
    final sine = math.sin(instance.rotation);
    final points = <CanvasPoint>[];
    for (final x in [0.0, cardWidth]) {
      for (final y in [0.0, cardHeight]) {
        final scaledX = x * instance.scale;
        final scaledY = y * instance.scale;
        points.add(CanvasPoint(
          instance.x +
              pivotX +
              cosine * (scaledX - pivotX) -
              sine * (scaledY - pivotY),
          instance.y +
              pivotY +
              sine * (scaledX - pivotX) +
              cosine * (scaledY - pivotY),
        ));
      }
    }
    final left = points.map((point) => point.x).reduce(math.min);
    final right = points.map((point) => point.x).reduce(math.max);
    final top = points.map((point) => point.y).reduce(math.min);
    final bottom = points.map((point) => point.y).reduce(math.max);
    return _Rect(left, top, right - left, bottom - top);
  }
}

class _Rect {
  const _Rect(this.left, this.top, this.width, this.height);
  final double left;
  final double top;
  final double width;
  final double height;
  bool overlaps(_Rect other) =>
      left < other.left + other.width &&
      left + width > other.left &&
      top < other.top + other.height &&
      top + height > other.top;
}
