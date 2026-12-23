import 'dart:math' as math;

enum ConceptWorkspacePane { concepts, gallery, canvas, info }

/// Stable desktop reading order. Keep the two visual work surfaces adjacent
/// and put the inspector at the trailing edge, where desktop users expect
/// contextual properties and editing controls.
const conceptWorkspacePaneOrder = <ConceptWorkspacePane>[
  ConceptWorkspacePane.concepts,
  ConceptWorkspacePane.gallery,
  ConceptWorkspacePane.canvas,
  ConceptWorkspacePane.info,
];

extension ConceptWorkspacePaneX on ConceptWorkspacePane {
  double get minimumWidth => switch (this) {
        ConceptWorkspacePane.concepts => 220,
        ConceptWorkspacePane.gallery => 280,
        ConceptWorkspacePane.canvas => 320,
        ConceptWorkspacePane.info => 240,
      };

  double get defaultWeight => switch (this) {
        ConceptWorkspacePane.concepts => .16,
        ConceptWorkspacePane.gallery => .34,
        ConceptWorkspacePane.canvas => .32,
        ConceptWorkspacePane.info => .18,
      };
}

class ConceptWorkspaceLayoutState {
  const ConceptWorkspaceLayoutState({
    this.conceptsVisible = true,
    this.galleryVisible = true,
    this.canvasVisible = true,
    this.infoVisible = true,
    this.conceptsWeight = .16,
    this.galleryWeight = .34,
    this.canvasWeight = .32,
    this.infoWeight = .18,
  });

  final bool conceptsVisible;
  final bool galleryVisible;
  final bool canvasVisible;
  final bool infoVisible;
  final double conceptsWeight;
  final double galleryWeight;
  final double canvasWeight;
  final double infoWeight;

  List<ConceptWorkspacePane> get visiblePanes => [
        for (final pane in conceptWorkspacePaneOrder)
          if (isVisible(pane)) pane,
      ];

  bool isVisible(ConceptWorkspacePane pane) => switch (pane) {
        ConceptWorkspacePane.concepts => conceptsVisible,
        ConceptWorkspacePane.gallery => galleryVisible,
        ConceptWorkspacePane.canvas => canvasVisible,
        ConceptWorkspacePane.info => infoVisible,
      };

  double weightOf(ConceptWorkspacePane pane) => switch (pane) {
        ConceptWorkspacePane.concepts => conceptsWeight,
        ConceptWorkspacePane.gallery => galleryWeight,
        ConceptWorkspacePane.canvas => canvasWeight,
        ConceptWorkspacePane.info => infoWeight,
      };

  ConceptWorkspaceLayoutState toggle(ConceptWorkspacePane pane) {
    if (isVisible(pane) && visiblePanes.length == 1) return this;
    return copyWith(
      conceptsVisible: pane == ConceptWorkspacePane.concepts
          ? !conceptsVisible
          : conceptsVisible,
      galleryVisible: pane == ConceptWorkspacePane.gallery
          ? !galleryVisible
          : galleryVisible,
      canvasVisible:
          pane == ConceptWorkspacePane.canvas ? !canvasVisible : canvasVisible,
      infoVisible:
          pane == ConceptWorkspacePane.info ? !infoVisible : infoVisible,
    );
  }

  ConceptWorkspaceLayoutState showAll() => copyWith(
        conceptsVisible: true,
        galleryVisible: true,
        canvasVisible: true,
        infoVisible: true,
      );

  ConceptWorkspaceLayoutState restoreDefaults() => copyWith(
        conceptsWeight: .16,
        galleryWeight: .34,
        canvasWeight: .32,
        infoWeight: .18,
      );

  /// Effective panes for the current window. This never mutates persisted
  /// visibility; expanding the window therefore restores temporarily hidden
  /// panes automatically.
  List<ConceptWorkspacePane> effectivePanes(
    double availableWidth, {
    ConceptWorkspacePane foreground = ConceptWorkspacePane.gallery,
    double dividerExtent = 10,
  }) {
    final panes = visiblePanes.toList(growable: true);
    bool fits() =>
        panes.fold<double>(
          dividerExtent * math.max(0, panes.length - 1),
          (sum, pane) => sum + pane.minimumWidth,
        ) <=
        availableWidth;
    if (fits()) return panes;
    panes.remove(ConceptWorkspacePane.info);
    if (panes.isEmpty) panes.add(foreground);
    if (fits()) return panes;
    final removable = panes.where((pane) => pane != foreground).toList();
    for (final pane in removable) {
      panes.remove(pane);
      if (fits()) break;
    }
    return panes.isEmpty ? [foreground] : panes;
  }

  Map<ConceptWorkspacePane, double> resolveWidths(
    double availableWidth, {
    List<ConceptWorkspacePane>? panes,
  }) {
    final active = panes ?? visiblePanes;
    if (active.isEmpty) return const {};
    final minimumTotal = active.fold<double>(
      0,
      (sum, pane) => sum + pane.minimumWidth,
    );
    if (active.length == 1 && availableWidth < minimumTotal) {
      return {active.single: math.max(0, availableWidth)};
    }
    final usable = math.max(availableWidth, minimumTotal);
    final result = <ConceptWorkspacePane, double>{};
    final unsettled = active.toSet();
    double effectiveWeight(ConceptWorkspacePane pane) {
      final ownsGalleryAndCanvas = pane == ConceptWorkspacePane.gallery &&
          !active.contains(ConceptWorkspacePane.canvas);
      final ownsCanvasAndGallery = pane == ConceptWorkspacePane.canvas &&
          !active.contains(ConceptWorkspacePane.gallery);
      if (ownsGalleryAndCanvas) return galleryWeight + canvasWeight;
      if (ownsCanvasAndGallery) return canvasWeight + galleryWeight;
      return weightOf(pane);
    }

    var remaining = usable;
    while (unsettled.isNotEmpty) {
      final weightTotal = unsettled.fold<double>(
        0,
        (sum, pane) => sum + math.max(.0001, effectiveWeight(pane)),
      );
      final clamped = unsettled.where((pane) {
        final proposal = remaining * effectiveWeight(pane) / weightTotal;
        return proposal < pane.minimumWidth;
      }).toList(growable: false);
      if (clamped.isEmpty) {
        for (final pane in unsettled) {
          result[pane] = remaining * effectiveWeight(pane) / weightTotal;
        }
        break;
      }
      for (final pane in clamped) {
        result[pane] = pane.minimumWidth;
        remaining -= pane.minimumWidth;
        unsettled.remove(pane);
      }
    }
    return result;
  }

  ConceptWorkspaceLayoutState resizeAdjacent({
    required ConceptWorkspacePane leading,
    required ConceptWorkspacePane trailing,
    required double delta,
    required double availableWidth,
    List<ConceptWorkspacePane>? panes,
  }) {
    final active = panes ?? visiblePanes;
    final widths = resolveWidths(availableWidth, panes: active);
    final left = widths[leading];
    final right = widths[trailing];
    if (left == null || right == null) return this;
    final applied = delta.clamp(
      leading.minimumWidth - left,
      right - trailing.minimumWidth,
    );
    widths[leading] = left + applied;
    widths[trailing] = right - applied;
    final total = widths.values.fold<double>(0, (sum, value) => sum + value);
    return copyWith(
      conceptsWeight: widths[ConceptWorkspacePane.concepts] == null
          ? conceptsWeight
          : widths[ConceptWorkspacePane.concepts]! / total,
      galleryWeight: widths[ConceptWorkspacePane.gallery] == null
          ? galleryWeight
          : widths[ConceptWorkspacePane.gallery]! / total,
      canvasWeight: widths[ConceptWorkspacePane.canvas] == null
          ? canvasWeight
          : widths[ConceptWorkspacePane.canvas]! / total,
      infoWeight: widths[ConceptWorkspacePane.info] == null
          ? infoWeight
          : widths[ConceptWorkspacePane.info]! / total,
    );
  }

  ConceptWorkspaceLayoutState copyWith({
    bool? conceptsVisible,
    bool? galleryVisible,
    bool? canvasVisible,
    bool? infoVisible,
    double? conceptsWeight,
    double? galleryWeight,
    double? canvasWeight,
    double? infoWeight,
  }) {
    return ConceptWorkspaceLayoutState(
      conceptsVisible: conceptsVisible ?? this.conceptsVisible,
      galleryVisible: galleryVisible ?? this.galleryVisible,
      canvasVisible: canvasVisible ?? this.canvasVisible,
      infoVisible: infoVisible ?? this.infoVisible,
      conceptsWeight: conceptsWeight ?? this.conceptsWeight,
      galleryWeight: galleryWeight ?? this.galleryWeight,
      canvasWeight: canvasWeight ?? this.canvasWeight,
      infoWeight: infoWeight ?? this.infoWeight,
    );
  }
}
