import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// Hand-written rather than generated adapters keep the immutable C02 domain
/// entities free from Hive annotations. Field indexes are the on-disk contract:
/// add new fields at the end and never repurpose an existing index.
class ConceptAdapter extends TypeAdapter<Concept> {
  @override
  final int typeId = ConceptHiveTypeIds.concept;

  @override
  Concept read(BinaryReader reader) {
    final fields = _fields(reader);
    final coverMode = ConceptCoverMode.values[fields[4] as int];
    final sourceIndex = fields[5] as int?;
    final cover = coverMode == ConceptCoverMode.auto
        ? const ConceptCover.auto()
        : ConceptCover.manual(
            source: ConceptCoverSource.values[sourceIndex!],
            sourceId: fields[6] as String,
          );
    return Concept(
      id: fields[0] as String,
      title: fields[1] as String,
      shortBrief: fields[2] as String? ?? '',
      shootNotes: fields[3] as String? ?? '',
      cover: cover,
      shootDate: fields[7] as DateTime?,
      location: fields[8] as String?,
      createdAt: fields[9] as DateTime,
      updatedAt: fields[10] as DateTime,
      lastActiveTabKey: fields[11] as String? ?? ConceptTabKey.all,
      canvasCollages: _readCanvasCollages(fields[12]),
      canvasSourceByTabKey: _readCanvasSources(fields[13]),
    );
  }

  @override
  void write(BinaryWriter writer, Concept value) {
    writer
      ..writeByte(14)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.title)
      ..writeByte(2)
      ..write(value.shortBrief)
      ..writeByte(3)
      ..write(value.shootNotes)
      ..writeByte(4)
      ..write(value.cover.mode.index)
      ..writeByte(5)
      ..write(value.cover.source?.index)
      ..writeByte(6)
      ..write(value.cover.sourceId)
      ..writeByte(7)
      ..write(value.shootDate)
      ..writeByte(8)
      ..write(value.location)
      ..writeByte(9)
      ..write(value.createdAt)
      ..writeByte(10)
      ..write(value.updatedAt)
      ..writeByte(11)
      ..write(value.lastActiveTabKey)
      ..writeByte(12)
      ..write(value.canvasCollages)
      ..writeByte(13)
      ..write(value.canvasSourceByTabKey);
  }
}

Map<String, Collage> _readCanvasCollages(dynamic raw) {
  if (raw is! Map) return const <String, Collage>{};
  return <String, Collage>{
    for (final entry in raw.entries)
      if (entry.key is String && entry.value is Collage)
        entry.key as String: entry.value as Collage,
  };
}

Map<String, String> _readCanvasSources(dynamic raw) {
  if (raw is! Map) return const <String, String>{};
  return <String, String>{
    for (final entry in raw.entries)
      if (entry.key is String && entry.value is String)
        entry.key as String: entry.value as String,
  };
}

class ConceptReferenceAdapter extends TypeAdapter<ConceptReference> {
  @override
  final int typeId = ConceptHiveTypeIds.conceptReference;

  @override
  ConceptReference read(BinaryReader reader) {
    final fields = _fields(reader);
    return ConceptReference(
      id: fields[0] as String,
      conceptId: fields[1] as String,
      photoId: fields[2] as String,
      tabId: fields[3] as String?,
      order: fields[4] as int,
      tabOrder: fields[14] as int?,
      namedTabOrders: _readNamedTabOrders(fields[15]),
      frame: NormalizedFrame.validated(
        cropLeft: fields[5] as double,
        cropTop: fields[6] as double,
        cropRight: fields[7] as double,
        cropBottom: fields[8] as double,
        scale: fields[9] as double,
        offsetX: fields[10] as double,
        offsetY: fields[11] as double,
      ),
      note: fields[12] as String?,
      orphanedAt: fields[13] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, ConceptReference value) {
    final frame = value.frame;
    writer
      ..writeByte(16)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.conceptId)
      ..writeByte(2)
      ..write(value.photoId)
      ..writeByte(3)
      ..write(value.tabId)
      ..writeByte(4)
      ..write(value.order)
      ..writeByte(5)
      ..write(frame.cropLeft)
      ..writeByte(6)
      ..write(frame.cropTop)
      ..writeByte(7)
      ..write(frame.cropRight)
      ..writeByte(8)
      ..write(frame.cropBottom)
      ..writeByte(9)
      ..write(frame.scale)
      ..writeByte(10)
      ..write(frame.offsetX)
      ..writeByte(11)
      ..write(frame.offsetY)
      ..writeByte(12)
      ..write(value.note)
      ..writeByte(13)
      ..write(value.orphanedAt)
      ..writeByte(14)
      ..write(value.tabOrder)
      ..writeByte(15)
      ..write(value.namedTabOrders);
  }
}

Map<String, int>? _readNamedTabOrders(dynamic raw) {
  if (raw is! Map) return null;
  return <String, int>{
    for (final entry in raw.entries)
      if (entry.key is String && entry.value is int)
        entry.key as String: entry.value as int,
  };
}

class ConceptTabAdapter extends TypeAdapter<ConceptTab> {
  @override
  final int typeId = ConceptHiveTypeIds.conceptTab;

  @override
  ConceptTab read(BinaryReader reader) {
    final fields = _fields(reader);
    return ConceptTab(
      id: fields[0] as String,
      conceptId: fields[1] as String,
      name: fields[2] as String,
      order: fields[3] as int,
    );
  }

  @override
  void write(BinaryWriter writer, ConceptTab value) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.conceptId)
      ..writeByte(2)
      ..write(value.name)
      ..writeByte(3)
      ..write(value.order);
  }
}

class ConceptTodoAdapter extends TypeAdapter<ConceptTodo> {
  @override
  final int typeId = ConceptHiveTypeIds.conceptTodo;

  @override
  ConceptTodo read(BinaryReader reader) {
    final fields = _fields(reader);
    return ConceptTodo(
      id: fields[0] as String,
      conceptId: fields[1] as String,
      referenceId: fields[2] as String,
      order: fields[3] as int,
      isDone: fields[4] as bool? ?? false,
      completedAt: fields[5] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, ConceptTodo value) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.conceptId)
      ..writeByte(2)
      ..write(value.referenceId)
      ..writeByte(3)
      ..write(value.order)
      ..writeByte(4)
      ..write(value.isDone)
      ..writeByte(5)
      ..write(value.completedAt);
  }
}

class CanvasDocumentAdapter extends TypeAdapter<CanvasDocument> {
  @override
  final int typeId = ConceptHiveTypeIds.canvasDocument;

  @override
  CanvasDocument read(BinaryReader reader) {
    final fields = _fields(reader);
    return CanvasDocument(
      id: fields[0] as String,
      conceptId: fields[1] as String,
      tabKey: fields[2] as String,
      strokes: _readCanvasStrokes(fields[3]),
    );
  }

  @override
  void write(BinaryWriter writer, CanvasDocument value) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.conceptId)
      ..writeByte(2)
      ..write(value.tabKey)
      ..writeByte(3)
      ..write(_writeCanvasStrokes(value.strokes));
  }
}

List<Map<String, Object>> _writeCanvasStrokes(Iterable<CanvasStroke> strokes) =>
    strokes
        .map((stroke) => <String, Object>{
              'id': stroke.id,
              'color': stroke.colorArgb,
              'width': stroke.width,
              'points': stroke.points
                  .map((point) => <double>[point.x, point.y])
                  .toList(growable: false),
            })
        .toList(growable: false);

List<CanvasStroke> _readCanvasStrokes(dynamic raw) {
  if (raw is! Iterable) return const <CanvasStroke>[];
  return raw.map((entry) {
    final map = Map<Object?, Object?>.from(entry as Map);
    final rawPoints = map['points'] as Iterable;
    return CanvasStroke(
      id: map['id'] as String,
      colorArgb: map['color'] as int? ?? 0xFFECE8DF,
      width: (map['width'] as num?)?.toDouble() ?? 3,
      points: rawPoints.map((rawPoint) {
        final point = rawPoint as Iterable;
        final values = point.toList(growable: false);
        return CanvasPoint(
            (values[0] as num).toDouble(), (values[1] as num).toDouble());
      }),
    );
  }).toList(growable: false);
}

class CanvasInstanceAdapter extends TypeAdapter<CanvasInstance> {
  @override
  final int typeId = ConceptHiveTypeIds.canvasInstance;

  @override
  CanvasInstance read(BinaryReader reader) {
    final fields = _fields(reader);
    return CanvasInstance(
      id: fields[0] as String,
      documentId: fields[1] as String,
      referenceId: fields[2] as String,
      x: fields[3] as double,
      y: fields[4] as double,
      scale: fields[5] as double,
      rotation: fields[6] as double,
      zIndex: fields[7] as int,
    );
  }

  @override
  void write(BinaryWriter writer, CanvasInstance value) {
    writer
      ..writeByte(8)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.documentId)
      ..writeByte(2)
      ..write(value.referenceId)
      ..writeByte(3)
      ..write(value.x)
      ..writeByte(4)
      ..write(value.y)
      ..writeByte(5)
      ..write(value.scale)
      ..writeByte(6)
      ..write(value.rotation)
      ..writeByte(7)
      ..write(value.zIndex);
  }
}

class ShootMemoAdapter extends TypeAdapter<ShootMemo> {
  @override
  final int typeId = ConceptHiveTypeIds.shootMemo;

  @override
  ShootMemo read(BinaryReader reader) {
    final fields = _fields(reader);
    return ShootMemo(
      blocks: (fields[0] as List?)?.cast<ShootMemoBlock>() ?? const [],
    );
  }

  @override
  void write(BinaryWriter writer, ShootMemo value) {
    writer
      ..writeByte(1)
      ..writeByte(0)
      ..write(value.blocks.toList());
  }
}

class ShootMemoBlockAdapter extends TypeAdapter<ShootMemoBlock> {
  @override
  final int typeId = ConceptHiveTypeIds.shootMemoBlock;

  @override
  ShootMemoBlock read(BinaryReader reader) {
    final fields = _fields(reader);
    final type = ShootMemoBlockType.values[fields[1] as int];
    if (type == ShootMemoBlockType.image) {
      return ShootMemoBlock.image(
        id: fields[0] as String,
        imageSource: MemoImageSource(
          type: MemoImageSourceType.values[fields[4] as int],
          sourceId: fields[5] as String,
        ),
      );
    }
    return type == ShootMemoBlockType.paragraph
        ? ShootMemoBlock.paragraph(
            id: fields[0] as String,
            text: fields[2] as String? ?? '',
            bold: fields[3] as bool? ?? false,
          )
        : ShootMemoBlock.list(
            id: fields[0] as String,
            text: fields[2] as String? ?? '',
            bold: fields[3] as bool? ?? false,
          );
  }

  @override
  void write(BinaryWriter writer, ShootMemoBlock value) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.type.index)
      ..writeByte(2)
      ..write(value.text)
      ..writeByte(3)
      ..write(value.bold)
      ..writeByte(4)
      ..write(value.imageSource?.type.index)
      ..writeByte(5)
      ..write(value.imageSource?.sourceId);
  }
}

class ManagedMediaAssetAdapter extends TypeAdapter<ManagedMediaAsset> {
  @override
  final int typeId = ConceptHiveTypeIds.managedMediaAsset;

  @override
  ManagedMediaAsset read(BinaryReader reader) {
    final fields = _fields(reader);
    return ManagedMediaAsset(
      id: fields[0] as String,
      owner: ManagedMediaOwner.values[fields[1] as int],
      ownerId: fields[2] as String,
      relativePath: fields[3] as String,
      createdAt: fields[4] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, ManagedMediaAsset value) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.owner.index)
      ..writeByte(2)
      ..write(value.ownerId)
      ..writeByte(3)
      ..write(value.relativePath)
      ..writeByte(4)
      ..write(value.createdAt);
  }
}

class MemoTemplateAdapter extends TypeAdapter<MemoTemplate> {
  @override
  final int typeId = ConceptHiveTypeIds.memoTemplate;
  @override
  MemoTemplate read(BinaryReader reader) {
    final fields = _fields(reader);
    return MemoTemplate(
      id: fields[0] as String,
      title: fields[1] as String,
      body: fields[2] as ShootMemo,
      createdAt: fields[3] as DateTime,
      updatedAt: fields[4] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, MemoTemplate value) {
    writer
      ..writeByte(5)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.title)
      ..writeByte(2)
      ..write(value.body)
      ..writeByte(3)
      ..write(value.createdAt)
      ..writeByte(4)
      ..write(value.updatedAt);
  }
}

class ChecklistTemplateAdapter extends TypeAdapter<ChecklistTemplate> {
  @override
  final int typeId = ConceptHiveTypeIds.checklistTemplate;
  @override
  ChecklistTemplate read(BinaryReader reader) {
    final fields = _fields(reader);
    return ChecklistTemplate(
        id: fields[0] as String,
        text: fields[1] as String,
        createdAt: fields[2] as DateTime,
        updatedAt: fields[3] as DateTime);
  }

  @override
  void write(BinaryWriter writer, ChecklistTemplate value) {
    writer
      ..writeByte(4)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.text)
      ..writeByte(2)
      ..write(value.createdAt)
      ..writeByte(3)
      ..write(value.updatedAt);
  }
}

class ConceptChecklistItemAdapter extends TypeAdapter<ConceptChecklistItem> {
  @override
  final int typeId = ConceptHiveTypeIds.conceptChecklistItem;
  @override
  ConceptChecklistItem read(BinaryReader reader) {
    final fields = _fields(reader);
    return ConceptChecklistItem(
        id: fields[0] as String,
        conceptId: fields[1] as String,
        text: fields[2] as String,
        order: fields[3] as int,
        isDone: fields[4] as bool? ?? false,
        completedAt: fields[5] as DateTime?);
  }

  @override
  void write(BinaryWriter writer, ConceptChecklistItem value) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(value.id)
      ..writeByte(1)
      ..write(value.conceptId)
      ..writeByte(2)
      ..write(value.text)
      ..writeByte(3)
      ..write(value.order)
      ..writeByte(4)
      ..write(value.isDone)
      ..writeByte(5)
      ..write(value.completedAt);
  }
}

Map<int, dynamic> _fields(BinaryReader reader) {
  final fieldCount = reader.readByte();
  return <int, dynamic>{
    for (var i = 0; i < fieldCount; i++) reader.readByte(): reader.read(),
  };
}
