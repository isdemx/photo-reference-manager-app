import 'dart:async';
import 'dart:collection';
import 'dart:ui';

import 'package:photographers_reference_app/src/domain/entities/concept.dart';

/// References carried by one uninterrupted drag from a Concept gallery into
/// tabs or the free-form Canvas workspace.
class ConceptReferenceDragPayload {
  ConceptReferenceDragPayload(
    Iterable<ConceptReference> references, {
    Iterable<Size> sourceDisplaySizes = const <Size>[],
  })  : sourceDisplaySizes = UnmodifiableListView<Size>(
          List<Size>.of(sourceDisplaySizes),
        ),
        references = UnmodifiableListView<ConceptReference>(
          List<ConceptReference>.of(references),
        );

  final UnmodifiableListView<ConceptReference> references;
  UnmodifiableListView<Size> sourceDisplaySizes;
  Offset? sourceDragAnchor;

  /// Captures the actual on-screen gallery card sizes when the drag begins.
  /// The payload object is already owned by [Draggable] at that point, so it
  /// is intentionally updated in place before any [DragTarget] sees it.
  void captureSourceDisplaySizes(Iterable<Size> sizes) {
    sourceDisplaySizes = UnmodifiableListView<Size>(List<Size>.of(sizes));
  }

  void captureSourceDragAnchor(Offset anchor) {
    sourceDragAnchor = anchor;
  }
}

/// Keeps one pointer drag alive while the app animates from Concept detail to
/// Canvas. Flutter's [DragTarget] discovery is tied to the route where a drag
/// started, so the destination route receives the eventual global drop point
/// through this small shared session instead.
class ConceptReferenceDragSession {
  ConceptReferenceDragSession(
      Iterable<ConceptReference> references, Offset initialGlobalPosition,
      {Iterable<Size> sourceDisplaySizes = const <Size>[],
      this.sourceDragAnchor})
      : references = UnmodifiableListView<ConceptReference>(
          List<ConceptReference>.of(references),
        ),
        sourceDisplaySizes = UnmodifiableListView<Size>(
          List<Size>.of(sourceDisplaySizes),
        ),
        _lastGlobalPosition = initialGlobalPosition;

  final UnmodifiableListView<ConceptReference> references;
  final UnmodifiableListView<Size> sourceDisplaySizes;
  final Offset? sourceDragAnchor;
  final Completer<Offset?> _completion = Completer<Offset?>();
  Offset _lastGlobalPosition;

  Future<Offset?> get completed => _completion.future;

  void update(Offset globalPosition) {
    if (!_completion.isCompleted) _lastGlobalPosition = globalPosition;
  }

  void finish() {
    if (!_completion.isCompleted) _completion.complete(_lastGlobalPosition);
  }

  void cancel() {
    if (!_completion.isCompleted) _completion.complete(null);
  }
}
