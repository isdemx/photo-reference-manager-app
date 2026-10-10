import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/utils/concept_canvas_placement.dart';

void main() {
  test('new canvas placement skips occupied and transformed card bounds', () {
    final first = CanvasInstance(
      id: 'first',
      documentId: 'document',
      referenceId: 'reference',
      x: 120,
      y: 120,
      scale: 1.4,
      rotation: .35,
      zIndex: 0,
    );
    final position = ConceptCanvasPlacement.firstAvailable([first]);
    expect(position.x == 120 && position.y == 120, isFalse);
  });

  test('placement accounts for paint expanding left of a rotated scale pivot',
      () {
    final instance = CanvasInstance(
      id: 'pivoted',
      documentId: 'document',
      referenceId: 'reference',
      // The first scanner slot is 120. With the old `x + width` bounds this
      // card started at 314 and the first slot looked free, even though the
      // actual scale-then-centre-rotation paint reaches back over it.
      x: 314,
      y: 120,
      scale: 3,
      rotation: 1.57079632679,
      zIndex: 0,
    );

    final position = ConceptCanvasPlacement.firstAvailable([instance]);
    expect(position.x, isNot(120));
  });
}
