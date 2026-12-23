/// Returns a new reference-id order after moving [draggedIds] immediately
/// before [beforeReferenceId]. A null anchor means the end of the scope.
///
/// Dragged ids are first removed from the current order, which makes batch
/// moves stable when the destination was originally between dragged items.
List<String> reorderConceptReferenceIds({
  required List<String> currentOrder,
  required Iterable<String> draggedIds,
  required String? beforeReferenceId,
}) {
  final dragged = draggedIds.toSet();
  if (dragged.isEmpty) return List<String>.of(currentOrder);
  if (beforeReferenceId != null && dragged.contains(beforeReferenceId)) {
    return List<String>.of(currentOrder);
  }
  final moved = currentOrder.where(dragged.contains).toList(growable: false);
  if (moved.isEmpty) return List<String>.of(currentOrder);
  final remaining = currentOrder
      .where((referenceId) => !dragged.contains(referenceId))
      .toList(growable: true);
  final anchorIndex = beforeReferenceId == null
      ? remaining.length
      : remaining.indexOf(beforeReferenceId);
  remaining.insertAll(anchorIndex < 0 ? remaining.length : anchorIndex, moved);
  return remaining;
}

bool sameConceptReferenceOrder(List<String> first, List<String> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}
