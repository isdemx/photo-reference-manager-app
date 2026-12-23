import 'package:hive/hive.dart';
part 'collage.g.dart';

@HiveType(typeId: 103)
class CollageDrawingStroke extends HiveObject {
  static const int toolPencil = 0;
  static const int toolBrush = 1;
  static const int toolGraffiti = 2;
  static const int toolNeon = 3;
  static const int toolHighlighter = 4;
  static const int toolArrow = 5;

  static bool usesVariableWidth(int tool) {
    return tool == toolBrush || tool == toolGraffiti || tool == toolNeon;
  }

  @HiveField(0)
  String id;

  /// Pencil points are [dx0, dy0, dx1, dy1, ...].
  /// Brush points are [dx0, dy0, width0, dx1, dy1, width1, ...].
  @HiveField(1)
  List<double> pointValues;

  @HiveField(2)
  int colorValue;

  @HiveField(3)
  double width;

  @HiveField(4)
  double opacity;

  @HiveField(5)
  bool isEraser;

  @HiveField(6)
  int zIndex;

  @HiveField(7)
  int tool;

  CollageDrawingStroke({
    required this.id,
    required this.pointValues,
    required this.colorValue,
    required this.width,
    required this.opacity,
    required this.isEraser,
    required this.zIndex,
    this.tool = toolPencil,
  });

  factory CollageDrawingStroke.fromJson(Map<String, dynamic> json) {
    return CollageDrawingStroke(
      id: json['id'] as String,
      pointValues: (json['pointValues'] as List<dynamic>)
          .map((e) => (e as num).toDouble())
          .toList(),
      colorValue: json['colorValue'] as int,
      width: (json['width'] as num).toDouble(),
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      isEraser: (json['isEraser'] as bool?) ?? false,
      zIndex: (json['zIndex'] as int?) ?? 0,
      tool: (json['tool'] as int?) ?? toolPencil,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'pointValues': pointValues,
        'colorValue': colorValue,
        'width': width,
        'opacity': opacity,
        'isEraser': isEraser,
        'zIndex': zIndex,
        'tool': tool,
      };
}

@HiveType(typeId: 104)
class CollageTextItem extends HiveObject {
  static const int alignLeft = 0;
  static const int alignCenter = 1;
  static const int alignRight = 2;

  @HiveField(0)
  String id;

  @HiveField(1)
  String text;

  @HiveField(2)
  double offsetX;

  @HiveField(3)
  double offsetY;

  @HiveField(4)
  double width;

  @HiveField(5)
  double fontSize;

  @HiveField(6)
  int colorValue;

  @HiveField(7)
  double opacity;

  @HiveField(8)
  String fontFamily;

  @HiveField(9)
  bool bold;

  @HiveField(10)
  bool italic;

  @HiveField(11)
  int textAlign;

  @HiveField(12)
  int zIndex;

  CollageTextItem({
    required this.id,
    required this.text,
    required this.offsetX,
    required this.offsetY,
    required this.width,
    required this.fontSize,
    required this.colorValue,
    required this.opacity,
    required this.fontFamily,
    required this.bold,
    required this.italic,
    required this.textAlign,
    required this.zIndex,
  });

  factory CollageTextItem.fromJson(Map<String, dynamic> json) {
    return CollageTextItem(
      id: json['id'] as String,
      text: (json['text'] as String?) ?? '',
      offsetX: (json['offsetX'] as num).toDouble(),
      offsetY: (json['offsetY'] as num).toDouble(),
      width: (json['width'] as num?)?.toDouble() ?? 280.0,
      fontSize: (json['fontSize'] as num?)?.toDouble() ?? 32.0,
      colorValue: (json['colorValue'] as int?) ?? 0xFFFFFFFF,
      opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
      fontFamily: (json['fontFamily'] as String?) ?? 'Arial',
      bold: (json['bold'] as bool?) ?? false,
      italic: (json['italic'] as bool?) ?? false,
      textAlign: (json['textAlign'] as int?) ?? alignCenter,
      zIndex: (json['zIndex'] as int?) ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'offsetX': offsetX,
        'offsetY': offsetY,
        'width': width,
        'fontSize': fontSize,
        'colorValue': colorValue,
        'opacity': opacity,
        'fontFamily': fontFamily,
        'bold': bold,
        'italic': italic,
        'textAlign': textAlign,
        'zIndex': zIndex,
      };
}

@HiveType(typeId: 101)
class CollageItem extends HiveObject {
  @HiveField(0)
  String fileName;

  @HiveField(1)
  double offsetX;

  @HiveField(2)
  double offsetY;

  @HiveField(3)
  double scale;

  @HiveField(4)
  double rotation;

  @HiveField(5)
  double baseWidth;

  @HiveField(6)
  double baseHeight;

  @HiveField(7)
  double internalOffsetX;

  @HiveField(8)
  double internalOffsetY;

  @HiveField(9)
  double brightness;

  @HiveField(10)
  double saturation;

  @HiveField(11)
  double temp;

  @HiveField(12)
  double hue;

  @HiveField(13)
  double cropRectLeft;

  @HiveField(14)
  double cropRectTop;

  @HiveField(15)
  double cropRectRight;

  @HiveField(16)
  double cropRectBottom;

  @HiveField(17)
  int zIndex;

  @HiveField(18)
  double? videoStartFrac; // 0..1

  @HiveField(19)
  double? videoEndFrac; // 0..1

  @HiveField(20)
  double? videoSpeed; // 0.1..4.0

  @HiveField(21)
  double contrast;

  @HiveField(22)
  double opacity;

  @HiveField(23)
  bool flipX;

  /// Stable Gallery identity for embedded Concept canvases. Legacy collages
  /// can keep this null and continue resolving their items by file name.
  @HiveField(24)
  String? photoId;

  CollageItem({
    required this.fileName,
    required this.offsetX,
    required this.offsetY,
    required this.scale,
    required this.rotation,
    required this.baseWidth,
    required this.baseHeight,
    required this.internalOffsetX,
    required this.internalOffsetY,
    required this.brightness,
    required this.saturation,
    required this.temp,
    required this.hue,
    required this.cropRectLeft,
    required this.cropRectTop,
    required this.cropRectRight,
    required this.cropRectBottom,
    required this.zIndex,
    this.videoStartFrac,
    this.videoEndFrac,
    this.videoSpeed,
    this.contrast = 1.0,
    this.opacity = 1.0,
    this.flipX = false,
    this.photoId,
  });

  factory CollageItem.fromJson(Map<String, dynamic> json) => CollageItem(
        fileName: json['fileName'],
        offsetX: json['offsetX'],
        offsetY: json['offsetY'],
        scale: json['scale'],
        rotation: json['rotation'],
        baseWidth: json['baseWidth'],
        baseHeight: json['baseHeight'],
        internalOffsetX: json['internalOffsetX'],
        internalOffsetY: json['internalOffsetY'],
        brightness: json['brightness'],
        saturation: json['saturation'],
        temp: json['temp'],
        hue: json['hue'],
        cropRectLeft: json['cropRectLeft'],
        cropRectTop: json['cropRectTop'],
        cropRectRight: json['cropRectRight'],
        cropRectBottom: json['cropRectBottom'],
        zIndex: json['zIndex'],
        videoStartFrac: (json.containsKey('videoStartFrac'))
            ? (json['videoStartFrac'] as num?)?.toDouble()
            : null,
        videoEndFrac: (json.containsKey('videoEndFrac'))
            ? (json['videoEndFrac'] as num?)?.toDouble()
            : null,
        videoSpeed: (json.containsKey('videoSpeed'))
            ? (json['videoSpeed'] as num?)?.toDouble()
            : null,
        contrast: (json['contrast'] as num?)?.toDouble() ?? 1.0,
        opacity: (json['opacity'] as num?)?.toDouble() ?? 1.0,
        flipX: (json['flipX'] as bool?) ?? false,
        photoId: json['photoId'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'fileName': fileName,
        'offsetX': offsetX,
        'offsetY': offsetY,
        'scale': scale,
        'rotation': rotation,
        'baseWidth': baseWidth,
        'baseHeight': baseHeight,
        'internalOffsetX': internalOffsetX,
        'internalOffsetY': internalOffsetY,
        'brightness': brightness,
        'saturation': saturation,
        'temp': temp,
        'hue': hue,
        'cropRectLeft': cropRectLeft,
        'cropRectTop': cropRectTop,
        'cropRectRight': cropRectRight,
        'cropRectBottom': cropRectBottom,
        'zIndex': zIndex,
        'videoStartFrac': videoStartFrac, // <-- new
        'videoEndFrac': videoEndFrac, // <-- new
        'videoSpeed': videoSpeed, // <-- new
        'contrast': contrast,
        'opacity': opacity,
        'flipX': flipX,
        'photoId': photoId,
      };
}

@HiveType(typeId: 102)
class CollageViewZoneEntry extends HiveObject {
  @HiveField(0)
  int index;

  @HiveField(1)
  double translationX;

  @HiveField(2)
  double translationY;

  @HiveField(3)
  double scale;

  CollageViewZoneEntry({
    required this.index,
    required this.translationX,
    required this.translationY,
    required this.scale,
  });

  factory CollageViewZoneEntry.fromJson(Map<String, dynamic> json) {
    return CollageViewZoneEntry(
      index: json['index'] as int,
      translationX: (json['translationX'] as num).toDouble(),
      translationY: (json['translationY'] as num).toDouble(),
      scale: (json['scale'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        'translationX': translationX,
        'translationY': translationY,
        'scale': scale,
      };
}

@HiveType(typeId: 100)
class Collage extends HiveObject {
  @HiveField(0)
  String id;

  @HiveField(1)
  String title;

  @HiveField(2)
  int backgroundColorValue;

  @HiveField(3)
  List<CollageItem> items;

  @HiveField(4)
  DateTime? dateCreated;

  @HiveField(5)
  DateTime? dateUpdated;

  @HiveField(6)
  String? previewPath;

  @HiveField(7)
  bool? isPrivate;

  @HiveField(8)
  double? canvasOffsetX;

  @HiveField(9)
  double? canvasOffsetY;

  @HiveField(10)
  double? canvasScale;

  @HiveField(11)
  List<CollageViewZoneEntry>? viewZones;

  @HiveField(12)
  List<CollageDrawingStroke>? drawingStrokes;

  @HiveField(13)
  List<CollageTextItem>? textItems;

  @HiveField(14)
  String? backgroundTextureId;

  @HiveField(15)
  double? backgroundTextureOpacity;

  Collage(
      {required this.id,
      required this.title,
      required this.backgroundColorValue,
      required this.items,
      required this.dateCreated,
      required this.dateUpdated,
      this.previewPath,
      this.isPrivate,
      this.canvasOffsetX,
      this.canvasOffsetY,
      this.canvasScale,
      this.viewZones,
      this.drawingStrokes,
      this.textItems,
      this.backgroundTextureId,
      this.backgroundTextureOpacity});

  factory Collage.fromJson(Map<String, dynamic> json) => Collage(
        id: json['id'],
        title: json['title'],
        backgroundColorValue: json['backgroundColorValue'],
        items: (json['items'] as List<dynamic>)
            .map((e) => CollageItem.fromJson(e))
            .toList(),
        dateCreated: json['dateCreated'] != null
            ? DateTime.parse(json['dateCreated'])
            : null,
        dateUpdated: json['dateUpdated'] != null
            ? DateTime.parse(json['dateUpdated'])
            : null,
        previewPath: json['previewPath'],
        isPrivate: json['isPrivate'] as bool?,
        canvasOffsetX: (json['canvasOffsetX'] as num?)?.toDouble(),
        canvasOffsetY: (json['canvasOffsetY'] as num?)?.toDouble(),
        canvasScale: (json['canvasScale'] as num?)?.toDouble(),
        viewZones: (json['viewZones'] as List<dynamic>?)
            ?.map((e) => CollageViewZoneEntry.fromJson(e))
            .toList(),
        drawingStrokes: (json['drawingStrokes'] as List<dynamic>?)
            ?.map((e) => CollageDrawingStroke.fromJson(e))
            .toList(),
        textItems: (json['textItems'] as List<dynamic>?)
            ?.map((e) => CollageTextItem.fromJson(e))
            .toList(),
        backgroundTextureId: json['backgroundTextureId'] as String?,
        backgroundTextureOpacity:
            (json['backgroundTextureOpacity'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'backgroundColorValue': backgroundColorValue,
        'items': items.map((e) => e.toJson()).toList(),
        'dateCreated': dateCreated?.toIso8601String(),
        'dateUpdated': dateUpdated?.toIso8601String(),
        'previewPath': previewPath,
        'isPrivate': isPrivate,
        'canvasOffsetX': canvasOffsetX,
        'canvasOffsetY': canvasOffsetY,
        'canvasScale': canvasScale,
        'viewZones': viewZones?.map((e) => e.toJson()).toList(),
        'drawingStrokes': drawingStrokes?.map((e) => e.toJson()).toList(),
        'textItems': textItems?.map((e) => e.toJson()).toList(),
        'backgroundTextureId': backgroundTextureId,
        'backgroundTextureOpacity': backgroundTextureOpacity,
      };
}
