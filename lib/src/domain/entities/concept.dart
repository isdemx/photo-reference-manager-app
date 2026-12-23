import 'dart:collection';

import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// A shoot-planning document. It deliberately has no relationship to
/// [Photo.folderIds]: a Concept is not a Folder, Category, or Collage.
class Concept {
  Concept({
    required this.id,
    required this.title,
    this.shortBrief = '',
    this.shootNotes = '',
    ConceptCover? cover,
    DateTime? shootDate,
    this.location,
    required this.createdAt,
    required this.updatedAt,
    this.lastActiveTabKey = ConceptTabKey.all,
    Map<String, Collage> canvasCollages = const <String, Collage>{},
    Map<String, String> canvasSourceByTabKey = const <String, String>{},
  })  : cover = cover ?? const ConceptCover.auto(),
        canvasCollages = Map<String, Collage>.unmodifiable(canvasCollages),
        canvasSourceByTabKey =
            Map<String, String>.unmodifiable(canvasSourceByTabKey),
        shootDate = shootDate == null
            ? null
            : DateTime(shootDate.year, shootDate.month, shootDate.day) {
    _requireId(id, 'id');
    _requireText(title, 'title');
    _requireTabKey(lastActiveTabKey);
  }

  final String id;
  final String title;
  final String shortBrief;
  final String shootNotes;
  final ConceptCover cover;

  /// A local calendar date. Time and timezone are intentionally discarded.
  final DateTime? shootDate;
  final String? location;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String lastActiveTabKey;

  /// Full per-tab Canvas snapshots owned by this Concept. They are embedded
  /// documents and never appear in the standalone Collages library.
  final Map<String, Collage> canvasCollages;

  /// A tab can reuse another tab's Canvas instead of owning a separate one.
  /// Absent values preserve the original behaviour: named tabs own a Canvas,
  /// while the Shot list uses the All Canvas.
  final Map<String, String> canvasSourceByTabKey;

  String canvasSourceFor(String tabKey) {
    return canvasSourceByTabKey[tabKey] ??
        (tabKey == ConceptTabKey.todo ? ConceptTabKey.all : tabKey);
  }

  Concept copyWith({
    String? title,
    String? shortBrief,
    String? shootNotes,
    ConceptCover? cover,
    DateTime? shootDate,
    bool clearShootDate = false,
    String? location,
    bool clearLocation = false,
    DateTime? updatedAt,
    String? lastActiveTabKey,
    Map<String, Collage>? canvasCollages,
    Map<String, String>? canvasSourceByTabKey,
  }) {
    return Concept(
      id: id,
      title: title ?? this.title,
      shortBrief: shortBrief ?? this.shortBrief,
      shootNotes: shootNotes ?? this.shootNotes,
      cover: cover ?? this.cover,
      shootDate: clearShootDate ? null : (shootDate ?? this.shootDate),
      location: clearLocation ? null : (location ?? this.location),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastActiveTabKey: lastActiveTabKey ?? this.lastActiveTabKey,
      canvasCollages: canvasCollages ?? this.canvasCollages,
      canvasSourceByTabKey: canvasSourceByTabKey ?? this.canvasSourceByTabKey,
    );
  }
}

enum ConceptCoverMode { auto, manual }

enum ConceptCoverSource { conceptReference, photo, managedMedia }

class ConceptCover {
  const ConceptCover.auto()
      : mode = ConceptCoverMode.auto,
        source = null,
        sourceId = null;

  factory ConceptCover.manual({
    required ConceptCoverSource source,
    required String sourceId,
  }) {
    _requireId(sourceId, 'sourceId');
    return ConceptCover._manual(source: source, sourceId: sourceId);
  }

  const ConceptCover._manual({required this.source, required this.sourceId})
      : mode = ConceptCoverMode.manual;

  final ConceptCoverMode mode;
  final ConceptCoverSource? source;
  final String? sourceId;
}

/// The current usable cover after applying manual-cover availability and the
/// automatic first-reference fallback. `none` represents the neutral artwork.
class ResolvedConceptCover {
  const ResolvedConceptCover({required this.source, required this.sourceId})
      : usesNeutralPlaceholder = false;

  const ResolvedConceptCover.none()
      : source = null,
        sourceId = null,
        usesNeutralPlaceholder = true;

  final ConceptCoverSource? source;
  final String? sourceId;
  final bool usesNeutralPlaceholder;
}

/// A reference is an independent link to an original [Photo]. It stores only
/// presentation metadata; manipulating it can never mutate the source photo.
class ConceptReference {
  ConceptReference({
    required this.id,
    required this.conceptId,
    required this.photoId,
    this.tabId,
    required this.order,
    int? tabOrder,
    Map<String, int>? namedTabOrders,
    NormalizedFrame? frame,
    this.note,
    this.orphanedAt,
  })  : tabOrder = tabOrder ?? order,
        namedTabOrders = Map<String, int>.unmodifiable(
          namedTabOrders ??
              (tabId == null
                  ? const <String, int>{}
                  : <String, int>{tabId: tabOrder ?? order}),
        ),
        frame = frame ?? NormalizedFrame.identity() {
    _requireId(id, 'id');
    _requireId(conceptId, 'conceptId');
    _requireId(photoId, 'photoId');
    if (order < 0) throw ArgumentError.value(order, 'order', 'Must be >= 0');
    if (this.tabOrder < 0) {
      throw ArgumentError.value(this.tabOrder, 'tabOrder', 'Must be >= 0');
    }
  }

  final String id;
  final String conceptId;
  final String photoId;
  final String? tabId;
  final int order;

  /// Order inside the current named tab. [order] remains the independent
  /// order of the virtual All tab.
  final int tabOrder;

  /// Independent named-tab memberships. Legacy records expose their single
  /// [tabId]/[tabOrder] pair through this map when first read.
  final Map<String, int> namedTabOrders;

  bool belongsToNamedTab(String id) => namedTabOrders.containsKey(id);
  int namedTabOrder(String id) => namedTabOrders[id] ?? tabOrder;
  final NormalizedFrame frame;
  final String? note;

  /// Null while the original is available. A missing Photo becomes a
  /// placeholder instead of invalidating Concept history or deleting it.
  final DateTime? orphanedAt;

  bool get isOrphaned => orphanedAt != null;

  ConceptReference copyWith({
    String? tabId,
    bool clearTabId = false,
    int? order,
    int? tabOrder,
    Map<String, int>? namedTabOrders,
    NormalizedFrame? frame,
    String? note,
    bool clearNote = false,
    DateTime? orphanedAt,
    bool clearOrphanedAt = false,
  }) {
    final nextNamedTabOrders = namedTabOrders ??
        (clearTabId
            ? const <String, int>{}
            : tabId != null
                ? <String, int>{tabId: tabOrder ?? this.tabOrder}
                : this.namedTabOrders);
    return ConceptReference(
      id: id,
      conceptId: conceptId,
      photoId: photoId,
      tabId: clearTabId ? null : (tabId ?? this.tabId),
      order: order ?? this.order,
      tabOrder: tabOrder ?? this.tabOrder,
      namedTabOrders: nextNamedTabOrders,
      frame: frame ?? this.frame,
      note: clearNote ? null : (note ?? this.note),
      orphanedAt: clearOrphanedAt ? null : (orphanedAt ?? this.orphanedAt),
    );
  }
}

/// Reframe values are fractions of the source image and therefore survive a
/// change of thumbnail size or device pixel density.
///
/// `crop*` is a non-empty rectangle in the source-coordinate domain `[0, 1]`.
/// `scale` is the magnification relative to that crop fitted to the card, so
/// it cannot zoom out below `1`. `offsetX/Y` are fractions of the remaining
/// pan travel: `-1` and `1` are the two legal extremes and `0` is centred.
class NormalizedFrame {
  NormalizedFrame({
    required this.cropLeft,
    required this.cropTop,
    required this.cropRight,
    required this.cropBottom,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  }) {
    _validate(
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  NormalizedFrame.identity()
      : cropLeft = 0,
        cropTop = 0,
        cropRight = 1,
        cropBottom = 1,
        scale = 1,
        offsetX = 0,
        offsetY = 0;

  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final double scale;
  final double offsetX;
  final double offsetY;

  factory NormalizedFrame.validated({
    required double cropLeft,
    required double cropTop,
    required double cropRight,
    required double cropBottom,
    required double scale,
    required double offsetX,
    required double offsetY,
  }) {
    _validate(
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
    return NormalizedFrame(
      cropLeft: cropLeft,
      cropTop: cropTop,
      cropRight: cropRight,
      cropBottom: cropBottom,
      scale: scale,
      offsetX: offsetX,
      offsetY: offsetY,
    );
  }

  static void _validate({
    required double cropLeft,
    required double cropTop,
    required double cropRight,
    required double cropBottom,
    required double scale,
    required double offsetX,
    required double offsetY,
  }) {
    final values = <double>[
      cropLeft,
      cropTop,
      cropRight,
      cropBottom,
      scale,
      offsetX,
      offsetY,
    ];
    if (values.any((value) => !value.isFinite) ||
        cropLeft < 0 ||
        cropTop < 0 ||
        cropRight > 1 ||
        cropBottom > 1 ||
        cropLeft >= cropRight ||
        cropTop >= cropBottom ||
        scale < 1 ||
        offsetX < -1 ||
        offsetX > 1 ||
        offsetY < -1 ||
        offsetY > 1) {
      throw ArgumentError('Invalid normalized frame');
    }
  }
}

/// Only user-created tabs have persisted IDs. All and To-do are virtual keys.
class ConceptTab {
  ConceptTab({
    required this.id,
    required this.conceptId,
    required this.name,
    required this.order,
  }) {
    _requireId(id, 'id');
    _requireId(conceptId, 'conceptId');
    _requireText(name, 'name');
    if (order < 0) throw ArgumentError.value(order, 'order', 'Must be >= 0');
  }

  final String id;
  final String conceptId;
  final String name;
  final int order;
}

abstract final class ConceptTabKey {
  static const String all = 'all';
  static const String todo = 'todo';

  static String named(String tabId) {
    _requireId(tabId, 'tabId');
    return 'tab:$tabId';
  }

  static bool isSystem(String key) => key == all || key == todo;
}

class ConceptTodo {
  ConceptTodo({
    required this.id,
    required this.conceptId,
    required this.referenceId,
    required this.order,
    this.isDone = false,
    this.completedAt,
  }) {
    _requireId(id, 'id');
    _requireId(conceptId, 'conceptId');
    _requireId(referenceId, 'referenceId');
    if (order < 0) throw ArgumentError.value(order, 'order', 'Must be >= 0');
    if (!isDone && completedAt != null) {
      throw ArgumentError('An unfinished To-do cannot have completedAt');
    }
  }

  final String id;
  final String conceptId;
  final String referenceId;
  final int order;
  final bool isDone;
  final DateTime? completedAt;

  ConceptTodo copyWith({int? order, bool? isDone, DateTime? completedAt}) {
    final nextIsDone = isDone ?? this.isDone;
    return ConceptTodo(
      id: id,
      conceptId: conceptId,
      referenceId: referenceId,
      order: order ?? this.order,
      isDone: nextIsDone,
      completedAt: nextIsDone ? (completedAt ?? this.completedAt) : null,
    );
  }
}

class CanvasDocument {
  CanvasDocument({
    required this.id,
    required this.conceptId,
    required this.tabKey,
    Iterable<CanvasStroke> strokes = const <CanvasStroke>[],
  }) : strokes = UnmodifiableListView<CanvasStroke>(List.of(strokes)) {
    _requireId(id, 'id');
    _requireId(conceptId, 'conceptId');
    _requireTabKey(tabKey);
  }

  final String id;
  final String conceptId;
  final String tabKey;

  /// Drawing belongs to the tab document, never to the source reference.
  final UnmodifiableListView<CanvasStroke> strokes;

  CanvasDocument copyWith({Iterable<CanvasStroke>? strokes}) => CanvasDocument(
        id: id,
        conceptId: conceptId,
        tabKey: tabKey,
        strokes: strokes ?? this.strokes,
      );
}

/// A lightweight freehand mark in canvas coordinates. Keeping raw points here
/// makes the canvas durable without generating a raster asset for every edit.
class CanvasStroke {
  CanvasStroke({
    required this.id,
    required Iterable<CanvasPoint> points,
    this.colorArgb = 0xFFECE8DF,
    this.width = 3,
  }) : points = UnmodifiableListView<CanvasPoint>(List.of(points)) {
    _requireId(id, 'id');
    if (this.points.isEmpty) throw ArgumentError('Canvas stroke needs a point');
    if (!width.isFinite || width <= 0) {
      throw ArgumentError.value(width, 'width', 'Must be finite and > 0');
    }
  }

  final String id;
  final UnmodifiableListView<CanvasPoint> points;
  final int colorArgb;
  final double width;
}

class CanvasPoint {
  CanvasPoint(this.x, this.y) {
    if (!x.isFinite || !y.isFinite) {
      throw ArgumentError('Canvas point must be finite');
    }
  }

  final double x;
  final double y;
}

class CanvasInstance {
  CanvasInstance({
    required this.id,
    required this.documentId,
    required this.referenceId,
    required this.x,
    required this.y,
    required this.scale,
    required this.rotation,
    required this.zIndex,
  }) {
    _requireId(id, 'id');
    _requireId(documentId, 'documentId');
    _requireId(referenceId, 'referenceId');
    if (!x.isFinite || !y.isFinite || !scale.isFinite || !rotation.isFinite) {
      throw ArgumentError('Canvas transform must be finite');
    }
    if (scale <= 0) throw ArgumentError.value(scale, 'scale', 'Must be > 0');
  }

  final String id;
  final String documentId;
  final String referenceId;
  final double x;
  final double y;
  final double scale;
  final double rotation;
  final int zIndex;

  CanvasInstance copyWith({
    double? x,
    double? y,
    double? scale,
    double? rotation,
    int? zIndex,
  }) =>
      CanvasInstance(
        id: id,
        documentId: documentId,
        referenceId: referenceId,
        x: x ?? this.x,
        y: y ?? this.y,
        scale: scale ?? this.scale,
        rotation: rotation ?? this.rotation,
        zIndex: zIndex ?? this.zIndex,
      );
}

enum ShootMemoBlockType { paragraph, list, image }

class ShootMemoBlock {
  ShootMemoBlock.paragraph(
      {required this.id, required this.text, this.bold = false})
      : type = ShootMemoBlockType.paragraph,
        imageSource = null {
    _requireId(id, 'id');
  }

  ShootMemoBlock.list({required this.id, required this.text, this.bold = false})
      : type = ShootMemoBlockType.list,
        imageSource = null {
    _requireId(id, 'id');
  }

  ShootMemoBlock.image({required this.id, required this.imageSource})
      : type = ShootMemoBlockType.image,
        text = '',
        bold = false {
    _requireId(id, 'id');
  }

  final String id;
  final ShootMemoBlockType type;
  final String text;
  final bool bold;
  final MemoImageSource? imageSource;
}

enum MemoImageSourceType { photo, managedMedia }

class MemoImageSource {
  MemoImageSource({required this.type, required this.sourceId}) {
    _requireId(sourceId, 'sourceId');
  }

  final MemoImageSourceType type;
  final String sourceId;
}

class ShootMemo {
  ShootMemo({required Iterable<ShootMemoBlock> blocks})
      : blocks = UnmodifiableListView<ShootMemoBlock>(List.of(blocks)) {
    final ids = this.blocks.map((block) => block.id).toSet();
    if (ids.length != this.blocks.length) {
      throw ArgumentError('Shoot memo block IDs must be unique');
    }
  }

  final UnmodifiableListView<ShootMemoBlock> blocks;
}

/// Reusable content copied into a Concept memo when inserted.
class MemoTemplate {
  MemoTemplate({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
    required this.updatedAt,
  }) {
    _requireId(id, 'id');
    _requireId(title.trim(), 'title');
  }

  final String id;
  final String title;
  final ShootMemo body;
  final DateTime createdAt;
  final DateTime updatedAt;
}

/// Reusable checklist text. Insertions become independent Concept items.
class ChecklistTemplate {
  ChecklistTemplate({
    required this.id,
    required this.text,
    required this.createdAt,
    required this.updatedAt,
  }) {
    _requireId(id, 'id');
    _requireId(text.trim(), 'text');
  }

  final String id;
  final String text;
  final DateTime createdAt;
  final DateTime updatedAt;
}

class ConceptChecklistItem {
  ConceptChecklistItem({
    required this.id,
    required this.conceptId,
    required this.text,
    required this.order,
    this.isDone = false,
    this.completedAt,
  }) {
    _requireId(id, 'id');
    _requireId(conceptId, 'conceptId');
    _requireId(text.trim(), 'text');
    if (order < 0) throw ArgumentError.value(order, 'order', 'Must be >= 0');
    if (!isDone && completedAt != null) {
      throw ArgumentError('Incomplete checklist items cannot have completedAt');
    }
  }

  final String id;
  final String conceptId;
  final String text;
  final int order;
  final bool isDone;
  final DateTime? completedAt;
}

enum ManagedMediaOwner { conceptCover, shootMemo }

class ManagedMediaAsset {
  /// Legacy global memo media used this owner ID; newer memo assets are scoped
  /// to a template or Concept using `template_<id>` / `concept_<id>`.
  static const String globalShootMemoOwnerId = 'global';

  ManagedMediaAsset({
    required this.id,
    required this.owner,
    required this.ownerId,
    required this.relativePath,
    required this.createdAt,
  }) {
    _requireId(id, 'id');
    _requireId(ownerId, 'ownerId');
    if (!ManagedMediaLayout.isOwnedRelativePath(relativePath)) {
      throw ArgumentError.value(relativePath, 'relativePath', 'Unsafe path');
    }
    final expectedOwner = owner == ManagedMediaOwner.conceptCover
        ? ManagedMediaLayout.conceptCoverOwner
        : ManagedMediaLayout.shootMemoOwner;
    final pathParts = relativePath.split('/');
    if (pathParts[2] != expectedOwner || pathParts[3] != ownerId) {
      throw ArgumentError('Asset path owner and record owner must match');
    }
    final fileName = pathParts[4];
    final extensionIndex = fileName.lastIndexOf('.');
    if (extensionIndex <= 0 || fileName.substring(0, extensionIndex) != id) {
      throw ArgumentError(
        'Managed asset ID must match the filename in its owned path',
      );
    }
  }

  final String id;
  final ManagedMediaOwner owner;
  final String ownerId;
  final String relativePath;
  final DateTime createdAt;
}

void _requireId(String value, String name) {
  if (value.trim().isEmpty) {
    throw ArgumentError.value(value, name, 'Must not be blank');
  }
}

void _requireText(String value, String name) => _requireId(value, name);

void _requireTabKey(String value) {
  if (value == ConceptTabKey.all || value == ConceptTabKey.todo) return;
  if (!value.startsWith('tab:') || value.length == 4) {
    throw ArgumentError.value(value, 'tabKey', 'Invalid Concept tab key');
  }
}
