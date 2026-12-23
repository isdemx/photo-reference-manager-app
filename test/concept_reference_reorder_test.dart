import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_reorder.dart';

void main() {
  group('reorderConceptReferenceIds', () {
    const order = <String>['a', 'b', 'c', 'd', 'e'];

    test('moves one reference to the first insertion gap', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['d'],
          beforeReferenceId: 'a',
        ),
        const <String>['d', 'a', 'b', 'c', 'e'],
      );
    });

    test('null anchor moves one reference to the final insertion gap', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['b'],
          beforeReferenceId: null,
        ),
        const <String>['a', 'c', 'd', 'e', 'b'],
      );
    });

    test('forward batch move uses the list after removing dragged ids', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['b', 'c'],
          beforeReferenceId: 'e',
        ),
        const <String>['a', 'd', 'b', 'c', 'e'],
      );
    });

    test('backward batch move preserves current-scope relative order', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          // Payload order must not override the visual order of this scope.
          draggedIds: const <String>['e', 'c'],
          beforeReferenceId: 'b',
        ),
        const <String>['a', 'c', 'e', 'b', 'd'],
      );
    });

    test('drop inside the dragged selection is a no-op', () {
      final result = reorderConceptReferenceIds(
        currentOrder: order,
        draggedIds: const <String>['b', 'c'],
        beforeReferenceId: 'c',
      );

      expect(result, order);
      expect(identical(result, order), isFalse);
    });

    test('unknown dragged ids do not alter the scope', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['missing'],
          beforeReferenceId: 'c',
        ),
        order,
      );
    });

    test('duplicate payload ids insert each reference only once', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['b', 'b', 'd'],
          beforeReferenceId: 'a',
        ),
        const <String>['b', 'd', 'a', 'c', 'e'],
      );
    });

    test('missing insertion anchor degrades to the final gap', () {
      expect(
        reorderConceptReferenceIds(
          currentOrder: order,
          draggedIds: const <String>['b'],
          beforeReferenceId: 'removed-reference',
        ),
        const <String>['a', 'c', 'd', 'e', 'b'],
      );
    });
  });

  group('sameConceptReferenceOrder', () {
    test('compares both ids and positions', () {
      expect(
        sameConceptReferenceOrder(
          const <String>['a', 'b'],
          const <String>['a', 'b'],
        ),
        isTrue,
      );
      expect(
        sameConceptReferenceOrder(
          const <String>['a', 'b'],
          const <String>['b', 'a'],
        ),
        isFalse,
      );
      expect(
        sameConceptReferenceOrder(
          const <String>['a'],
          const <String>['a', 'b'],
        ),
        isFalse,
      );
    });
  });
}
