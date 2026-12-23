// photo_collage_refactor_one_file.dart
// Один большой файл. Потом разнесёшь по папкам:
// helpers/*, services/*, controller/*, widget/*

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';
import 'package:vector_math/vector_math_64.dart' show Vector3;

// --- твои доменные/проектные импорты ---
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';

import 'package:photographers_reference_app/src/presentation/bloc/collage_bloc.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_drag_payload.dart';
import 'package:photographers_reference_app/src/presentation/helpers/collage_preview_helper.dart';
import 'package:photographers_reference_app/src/presentation/helpers/collage_save_helper.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_controls_ios.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_controls_macos.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_controls_shared.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_canvas_context_menu.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_drawing_painter.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_drawing_toolbar.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_text_toolbar.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_top_center_action.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/services/drag_drop_import_service.dart';
import 'package:photographers_reference_app/src/services/navigation_history_service.dart';

import 'package:photographers_reference_app/src/presentation/widgets/photo_adjustments_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_picker_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_controls_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_surface_widget.dart';

import 'package:photographers_reference_app/src/services/window_service.dart';
import 'package:photographers_reference_app/src/utils/collage_added_photo_layout.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';
import 'package:photographers_reference_app/src/utils/edit_combined_color_filter.dart';
import 'package:photographers_reference_app/src/utils/longpress_vibrating.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

class _BackgroundTextureOption {
  const _BackgroundTextureOption(this.id, this.label, this.assetPath);

  final String id;
  final String label;
  final String assetPath;
}

const List<_BackgroundTextureOption> _backgroundTextureOptions = [
  _BackgroundTextureOption(
    'sandpaper',
    'Sandpaper',
    'assets/textures/sandpaper.png',
  ),
  _BackgroundTextureOption(
    'film_grain',
    'Film grain',
    'assets/textures/film_grain.png',
  ),
  _BackgroundTextureOption(
    'paper_fiber',
    'Paper',
    'assets/textures/paper_fiber.png',
  ),
  _BackgroundTextureOption(
    'concrete_dust',
    'Concrete',
    'assets/textures/concrete_dust.png',
  ),
  _BackgroundTextureOption(
    'brushed_graphite',
    'Graphite',
    'assets/textures/brushed_graphite.png',
  ),
  _BackgroundTextureOption(
    'linen',
    'Linen',
    'assets/textures/linen.png',
  ),
];

////////////////////////////////////////////////////////////////
/// SECTION: Models (State)
////////////////////////////////////////////////////////////////

/// Состояние одного фото (drag + zoom + zIndex + edit + brightness + saturation + rotation).
class CollagePhotoState {
  final String id;
  Photo photo;

  /// Позиция (drag)
  Offset offset;

  /// Масштаб (zoom)
  double scale;

  /// Угол поворота (радианы)
  double rotation;

  /// Слои наложения (чем больше, тем выше)
  int zIndex;

  /// Флип по горизонтали
  bool flipX;

  /// Поле для сдвига фото внутри контейнера (когда item.isEditing)
  Offset internalOffset;

  /// Начальный масштаб при onScaleStart (плавный зум)
  double? baseScaleOnGesture;
  Offset? baseOffsetOnGesture;
  Offset? baseCanvasFocalOnGesture;

  /// "Базовые" размеры (без учёта scale)
  double baseWidth;
  double baseHeight;

  /// Режим редактирования
  bool isEditing;

  /// Область обрезки [0..1] (left, top, right, bottom)
  Rect cropRect;

  /// Яркость (0..4), по умолчанию 1
  double brightness;

  /// Насыщенность (0..2), по умолчанию 1
  double saturation;

  /// Оттенок (угол в радианах, -π/4..π/4), по умолчанию 0
  double hue;

  /// Температура (условно -5..5)
  double temp;

  /// Контраст (0..2), по умолчанию 1
  double contrast;

  /// Прозрачность (0..1), по умолчанию 1
  double opacity;

  /// Контекст выбора из PhotoPickerWidget
  String? pickContextId;
  int? pickContextIndex;

  CollagePhotoState({
    required this.id,
    required this.photo,
    required this.offset,
    required this.scale,
    required this.rotation,
    required this.zIndex,
    required this.baseWidth,
    required this.baseHeight,
    this.isEditing = false,
    Rect? cropRect,
    this.brightness = 1.0,
    this.saturation = 1.0,
    this.temp = 0.0,
    this.hue = 0.0,
    this.contrast = 1.0,
    this.opacity = 1.0,
    this.flipX = false,
    this.pickContextId,
    this.pickContextIndex,
    Offset? internalOffset,
    this.baseOffsetOnGesture,
  })  : cropRect = cropRect ?? const Rect.fromLTWH(0, 0, 1, 1),
        internalOffset = internalOffset ?? Offset.zero;

  bool get isVideo => photo.mediaType == 'video';
  bool get isImage => photo.mediaType == 'image';
}

/// UI-состояние видео.
class VideoUi {
  double startFrac;
  double endFrac;
  double posFrac;
  double volume;
  double speed;
  Duration duration;
  int seekRequestId;
  VideoPlayerController? controller;
  bool controllerOwnedBySurface;

  /// Последняя запрошенная позиция нужна, чтобы быстрые последовательные seek
  /// считались от предыдущего шага, а не от устаревшей позиции плеера.
  Duration? pendingSeekPosition;

  /// Очередь seek-операций. Платформенные video backends выполняют seek
  /// асинхронно, поэтому параллельные запросы могут закончиться не по порядку.
  Future<void> seekTail = Future<void>.value();

  final VideoSeekRequestCoalescer seekCoalescer = VideoSeekRequestCoalescer();

  /// A per-video estimate obtained asynchronously from FFprobe. It is an
  /// estimate because seeking is timestamp-based and a variable-frame-rate
  /// stream has no single exact frame duration.
  Duration approximateFrameStep = CollageController.approximateFrameStep;
  bool frameStepProbeStarted = false;

  VideoUi({
    this.startFrac = 0.0,
    this.endFrac = 1.0,
    this.posFrac = 0.0,
    this.volume = 0.0,
    this.speed = 1.0,
    this.duration = Duration.zero,
    this.seekRequestId = 0,
    this.controller,
    this.controllerOwnedBySurface = false,
  });

  void disposeControllerIfAny({bool force = false}) {
    final c = controller;
    controller = null;
    final shouldDispose = force || !controllerOwnedBySurface;
    controllerOwnedBySurface = false;
    if (!shouldDispose) return;
    if (c != null) {
      try {
        c.dispose();
      } catch (_) {}
    }
  }
}

/// Runs at most one seek at a time and keeps only the newest target while a
/// slow platform player is seeking. This bounds work while a key is held.
@visibleForTesting
class VideoSeekRequestCoalescer {
  bool _running = false;
  Duration? _latestTarget;

  bool get isRunning => _running;

  Future<void> request({
    required Duration target,
    required Future<void> Function(Duration target) seek,
  }) async {
    _latestTarget = target;
    if (_running) return;

    _running = true;
    try {
      while (_latestTarget != null) {
        final next = _latestTarget!;
        _latestTarget = null;
        await seek(next);
      }
    } finally {
      _running = false;
    }
  }

  void cancelPending() => _latestTarget = null;
}

////////////////////////////////////////////////////////////////
/// SECTION: Helpers
////////////////////////////////////////////////////////////////

/// A) Video time helpers (у тебя уже было; оставляю тут)
///
/// Parses an FFprobe frame-rate value such as `24000/1001`. Invalid and
/// implausible values intentionally return null so callers retain the fallback.
@visibleForTesting
Duration? approximateFrameStepFromRate(String? rate) {
  if (rate == null) return null;
  final parts = rate.trim().split('/');
  if (parts.length != 2) return null;
  final numerator = double.tryParse(parts[0]);
  final denominator = double.tryParse(parts[1]);
  if (numerator == null || denominator == null || denominator == 0) {
    return null;
  }
  final framesPerSecond = numerator / denominator;
  if (!framesPerSecond.isFinite ||
      framesPerSecond < 1 ||
      framesPerSecond > 240) {
    return null;
  }
  final microseconds =
      (Duration.microsecondsPerSecond / framesPerSecond).round();
  return microseconds > 0 ? Duration(microseconds: microseconds) : null;
}

Duration fracToTime(Duration total, double f) {
  if (total == Duration.zero) return Duration.zero;
  final ms = (total.inMilliseconds * f.clamp(0.0, 1.0)).round();
  return Duration(milliseconds: ms);
}

double timeToFrac(Duration total, Duration t) {
  if (total == Duration.zero) return 0.0;
  return (t.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
}

/// B) Tap vs Drag tracker: вместо двух Map’ов в State.
/// Работает так:
/// - pointerDown(id, pos)
/// - pointerMove(id, pos)
/// - pointerUp(id) => true если это TAP (движения почти не было)
class TapDragTracker {
  final double slopPx;

  final Map<String, Offset> _downPos = <String, Offset>{};
  final Set<String> _moved = <String>{};

  TapDragTracker({this.slopPx = 8.0});

  void pointerDown(String id, Offset position) {
    _downPos[id] = position;
    _moved.remove(id);
  }

  void pointerMove(String id, Offset position) {
    final start = _downPos[id];
    if (start == null) return;
    if (_moved.contains(id)) return;
    final moved = (position - start).distance > slopPx;
    if (moved) _moved.add(id);
  }

  /// returns true if TAP (no drag)
  bool pointerUp(String id) {
    final isTap = !_moved.contains(id);
    _downPos.remove(id);
    _moved.remove(id);
    return isTap;
  }

  void clear(String id) {
    _downPos.remove(id);
    _moved.remove(id);
  }

  void clearAll() {
    _downPos.clear();
    _moved.clear();
  }
}

const Set<PointerDeviceKind> _photoTransformGestureDevices =
    <PointerDeviceKind>{
  PointerDeviceKind.touch,
  PointerDeviceKind.mouse,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
};

class _PhotoScaleGestureRecognizer extends ScaleGestureRecognizer {
  _PhotoScaleGestureRecognizer({super.debugOwner})
      : super(supportedDevices: _photoTransformGestureDevices);

  bool allowPointerPanZoom = false;

  // Flutter's ScaleGestureRecognizer accepts PointerPanZoom events regardless
  // of supportedDevices, so reject them explicitly before the gesture starts.
  @override
  bool isPointerPanZoomAllowed(PointerPanZoomStartEvent event) =>
      allowPointerPanZoom;
}

class PhotoTransformGestureDetector extends StatelessWidget {
  const PhotoTransformGestureDetector({
    super.key,
    required this.child,
    this.behavior,
    this.onScaleStart,
    this.onScaleUpdate,
    this.onScaleEnd,
    this.allowPointerPanZoom = false,
  });

  final Widget child;
  final HitTestBehavior? behavior;
  final GestureScaleStartCallback? onScaleStart;
  final GestureScaleUpdateCallback? onScaleUpdate;
  final GestureScaleEndCallback? onScaleEnd;
  final bool allowPointerPanZoom;

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: behavior,
      gestures: <Type, GestureRecognizerFactory>{
        _PhotoScaleGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<_PhotoScaleGestureRecognizer>(
          () => _PhotoScaleGestureRecognizer(debugOwner: this),
          (recognizer) {
            recognizer
              ..allowPointerPanZoom = allowPointerPanZoom
              ..onStart = onScaleStart
              ..onUpdate = onScaleUpdate
              ..onEnd = onScaleEnd
              ..gestureSettings = MediaQuery.maybeGestureSettingsOf(
                context,
              );
          },
        ),
      },
      child: child,
    );
  }
}

/// C) Matrix / transform helpers для InteractiveViewer.
class TransformMath {
  static double getScale(Matrix4 matrix) => matrix.getMaxScaleOnAxis();

  static Offset getTranslation(Matrix4 matrix) =>
      Offset(matrix.storage[12], matrix.storage[13]);

  static Matrix4 matrixFromOffsetScale(Offset offset, double scale) {
    return Matrix4.identity()
      ..translate(offset.dx, offset.dy)
      ..scale(scale);
  }

  static Matrix4 trackpadCanvasPan({
    required Matrix4 current,
    required Offset panDelta,
    required bool itemGestureActive,
  }) {
    if (itemGestureActive || panDelta == Offset.zero) {
      return current;
    }

    // Two-finger translation belongs to the Canvas. Pinch is handled by the
    // photo below the pointer and never changes the Canvas transform.
    return Matrix4.translationValues(panDelta.dx, panDelta.dy, 0)
      ..multiply(current);
  }

  static PhotoGestureTransform photoScaleAroundFocal({
    required double startScale,
    required Offset startOffset,
    required Offset startCanvasFocalPoint,
    required Offset currentCanvasFocalPoint,
    required double gestureScale,
    required double minScale,
    required double maxScale,
  }) {
    if (!startScale.isFinite || startScale <= 0) {
      return PhotoGestureTransform(scale: startScale, offset: startOffset);
    }
    final safeGestureScale =
        gestureScale.isFinite && gestureScale > 0 ? gestureScale : 1.0;
    final nextScale =
        (startScale * safeGestureScale).clamp(minScale, maxScale).toDouble();
    final scaleRatio = nextScale / startScale;
    final anchoredVector = startCanvasFocalPoint - startOffset;
    final nextOffset = currentCanvasFocalPoint - anchoredVector * scaleRatio;
    return PhotoGestureTransform(scale: nextScale, offset: nextOffset);
  }

  /// Зум к абсолютному scale вокруг focalPoint.
  static Matrix4 zoomToScale({
    required Matrix4 current,
    required double targetScale,
    required double minScale,
    required double maxScale,
    required Offset focalPoint,
  }) {
    final currentScale = getScale(current);
    final clamped = targetScale.clamp(minScale, maxScale);
    final scaleDelta = clamped / currentScale;
    if (scaleDelta == 1.0) return current;

    final zoom = Matrix4.identity()
      ..translate(focalPoint.dx, focalPoint.dy)
      ..scale(scaleDelta)
      ..translate(-focalPoint.dx, -focalPoint.dy);

    return zoom * current;
  }
}

/// Shared logarithmic mapping used by the Canvas zoom slider.
class CollageZoomMath {
  const CollageZoomMath._();

  static double scaleForSlider({
    required double position,
    required double minScale,
    required double maxScale,
  }) {
    final logMin = math.log(minScale);
    final logMax = math.log(maxScale);
    final clamped = position.clamp(0.0, 1.0);
    return math.exp(logMin + (logMax - logMin) * clamped);
  }

  static double sliderForScale({
    required double scale,
    required double minScale,
    required double maxScale,
  }) {
    final clamped = scale.clamp(minScale, maxScale);
    final logMin = math.log(minScale);
    final logMax = math.log(maxScale);
    return (math.log(clamped) - logMin) / (logMax - logMin);
  }
}

/// Prevents framework rebuilds during embedded Canvas reconstruction from
/// being mistaken for user changes.
class EmbeddedCollageAutosaveGate {
  bool _hydrated = false;

  bool get canSave => _hydrated;

  void markHydrated() => _hydrated = true;
}

class PhotoGestureTransform {
  final double scale;
  final Offset offset;

  const PhotoGestureTransform({required this.scale, required this.offset});
}

/// D) Overview grid helper.
/// Возвращает рассчитанные offsets/scales, ничего не мутируя.
class OverviewLayoutResult {
  final List<Offset> offsets;
  final List<double> scales;

  const OverviewLayoutResult({required this.offsets, required this.scales});
}

class OverviewLayoutHelper {
  static OverviewLayoutResult compute({
    required List<CollagePhotoState> items,
    required double screenWidth,
    double spacing = 20.0,
    double itemTargetWidth = 200.0,
  }) {
    if (items.isEmpty) {
      return const OverviewLayoutResult(offsets: [], scales: []);
    }

    final columns = (screenWidth / (itemTargetWidth + spacing))
        .floor()
        .clamp(1, items.length);
    final actualItemWidth = (screenWidth - (columns + 1) * spacing) / columns;

    final offsets = <Offset>[];
    final scales = <double>[];

    for (int i = 0; i < items.length; i++) {
      final row = i ~/ columns;
      final col = i % columns;

      final x = spacing + col * (actualItemWidth + spacing);
      final y = spacing + row * (actualItemWidth + spacing);

      final item = items[i];
      final scale = actualItemWidth / item.baseWidth;

      offsets.add(Offset(x, y));
      scales.add(scale);
    }

    return OverviewLayoutResult(offsets: offsets, scales: scales);
  }
}

////////////////////////////////////////////////////////////////
/// SECTION: Services (Prefs + Persist)
////////////////////////////////////////////////////////////////

class CollagePrefsService {
  static const String _kTutorPassed = 'collage_tutor_passed';
  static const String _kCollageScale = 'collage_scale';

  Future<bool> isTutorPassed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kTutorPassed) ?? false;
  }

  Future<void> markTutorPassed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTutorPassed, true);
  }

  Future<double?> loadCollageScale() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_kCollageScale);
  }

  Future<void> saveCollageScale(double scale) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_kCollageScale, scale);
  }
}

class CollagePersistService {
  /// Сохранить/обновить коллаж в БД через Bloc + перерендерить превью.
  Future<Collage> saveToDb({
    required CollageBloc collageBloc,
    required GlobalKey boundaryKey,
    required Collage? existing,
    required String titleForNew,
    required int backgroundColorValue,
    required String? backgroundTextureId,
    required double backgroundTextureOpacity,
    required List<CollagePhotoState> items,
    required Map<String, VideoUi> videoStates,
    required bool isPrivate,
    required double canvasOffsetX,
    required double canvasOffsetY,
    required double canvasScale,
    required List<_ViewZone?> viewZones,
    required Rect? previewCropRect,
    required List<CollageDrawingStroke> drawingStrokes,
    required List<CollageTextItem> textItems,
  }) async {
    final now = DateTime.now();

    final itemsList = items.map((it) {
      final ui = videoStates[it.id];
      final isVideo = it.photo.mediaType == 'video';
      return CollageItem(
        fileName: it.photo.fileName,
        photoId: it.photo.id,
        offsetX: it.offset.dx,
        offsetY: it.offset.dy,
        scale: it.scale,
        rotation: it.rotation,
        baseWidth: it.baseWidth,
        baseHeight: it.baseHeight,
        internalOffsetX: it.internalOffset.dx,
        internalOffsetY: it.internalOffset.dy,
        brightness: it.brightness,
        saturation: it.saturation,
        temp: it.temp,
        hue: it.hue,
        contrast: it.contrast,
        opacity: it.opacity,
        cropRectLeft: it.cropRect.left,
        cropRectTop: it.cropRect.top,
        cropRectRight: it.cropRect.right,
        cropRectBottom: it.cropRect.bottom,
        zIndex: it.zIndex,
        videoStartFrac: isVideo ? (ui?.startFrac ?? 0.0) : null,
        videoEndFrac: isVideo ? (ui?.endFrac ?? 1.0) : null,
        videoSpeed: isVideo ? (ui?.speed ?? 1.0) : null,
        flipX: it.flipX,
      );
    }).toList();

    final zoneEntries = <CollageViewZoneEntry>[];
    for (var i = 0; i < viewZones.length; i++) {
      final zone = viewZones[i];
      if (zone == null) continue;
      zoneEntries.add(CollageViewZoneEntry(
        index: i,
        translationX: zone.translation.dx,
        translationY: zone.translation.dy,
        scale: zone.scale,
      ));
    }

    if (existing == null) {
      final collageId = const Uuid().v4();

      String previewPath = '';
      try {
        previewPath = await CollagePreviewHelper.renderPreviewPng(
          boundaryKey: boundaryKey,
          collageId: collageId,
          pixelRatio: 2.0,
          cropRect: previewCropRect,
        );
      } catch (_) {}

      final newCollage = Collage(
        id: collageId,
        title: titleForNew.trim(),
        backgroundColorValue: backgroundColorValue,
        backgroundTextureId: backgroundTextureId,
        backgroundTextureOpacity: backgroundTextureOpacity,
        items: itemsList,
        dateCreated: now,
        dateUpdated: now,
        previewPath: previewPath.isEmpty ? null : previewPath,
        isPrivate: isPrivate,
        canvasOffsetX: canvasOffsetX,
        canvasOffsetY: canvasOffsetY,
        canvasScale: canvasScale,
        viewZones: zoneEntries,
        drawingStrokes: drawingStrokes,
        textItems: textItems,
      );

      collageBloc.add(AddCollage(newCollage));
      return newCollage;
    } else {
      String previewPath = existing.previewPath ?? '';
      try {
        previewPath = await CollagePreviewHelper.renderPreviewPng(
          boundaryKey: boundaryKey,
          collageId: existing.id,
          pixelRatio: 2.0,
          cropRect: previewCropRect,
        );
      } catch (_) {}

      final updated = Collage(
        id: existing.id,
        title: existing.title,
        backgroundColorValue: backgroundColorValue,
        backgroundTextureId: backgroundTextureId,
        backgroundTextureOpacity: backgroundTextureOpacity,
        items: itemsList,
        dateCreated: existing.dateCreated,
        dateUpdated: now,
        previewPath: previewPath.isEmpty ? existing.previewPath : previewPath,
        isPrivate: isPrivate,
        canvasOffsetX: canvasOffsetX,
        canvasOffsetY: canvasOffsetY,
        canvasScale: canvasScale,
        viewZones: zoneEntries,
        drawingStrokes: drawingStrokes,
        textItems: textItems,
      );

      collageBloc.add(UpdateCollage(updated));
      return updated;
    }
  }
}

////////////////////////////////////////////////////////////////
/// SECTION: Controller (вся логика изменений)
////////////////////////////////////////////////////////////////

class CollageController {
  final List<CollagePhotoState> items;
  final Map<String, VideoUi> videoStates;

  int maxZIndex;

  static const Duration approximateFrameStep = Duration(milliseconds: 42);
  String? _approximateFrameVideoId;

  CollageController({
    required this.items,
    required this.videoStates,
    required this.maxZIndex,
  });

  int indexOf(CollagePhotoState item) => items.indexOf(item);

  void bringToFront(CollagePhotoState item) {
    maxZIndex++;
    item.zIndex = maxZIndex;
  }

  void sendBackward(CollagePhotoState item) {
    if (items.length < 2) return;
    final sorted = List<CollagePhotoState>.of(items)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final index = sorted.indexOf(item);
    if (index <= 0) return;
    final below = sorted[index - 1];
    final tmp = item.zIndex;
    item.zIndex = below.zIndex;
    below.zIndex = tmp;
  }

  void sendForward(CollagePhotoState item) {
    if (items.length < 2) return;
    final sorted = List<CollagePhotoState>.of(items)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final index = sorted.indexOf(item);
    if (index == -1 || index >= sorted.length - 1) return;
    final above = sorted[index + 1];
    final tmp = item.zIndex;
    item.zIndex = above.zIndex;
    above.zIndex = tmp;
  }

  void ensureVideoStateFor(CollagePhotoState item) {
    if (item.photo.mediaType != 'video') return;
    videoStates.putIfAbsent(item.id, () => VideoUi());
  }

  void removeAt(int index) {
    if (index < 0 || index >= items.length) return;
    final removed = items.removeAt(index);
    final ui = videoStates.remove(removed.id);
    ui?.disposeControllerIfAny();
  }

  void removeById(String id) {
    final idx = items.indexWhere((e) => e.id == id);
    if (idx != -1) removeAt(idx);
  }

  void clearEditing() {
    for (final it in items) {
      it.isEditing = false;
    }
  }

  void setEditing(CollagePhotoState item, bool editing) {
    if (editing) {
      for (final it in items) {
        it.isEditing = false;
      }
    }
    item.isEditing = editing;
  }

  CollagePhotoState addPhoto({
    required Photo photo,
    required CollagePhotoState Function(Photo) createState,
    Offset initialOffset = const Offset(50, 50),
  }) {
    final s = createState(photo);
    addState(s, initialOffset: initialOffset);
    return s;
  }

  void addState(
    CollagePhotoState state, {
    Offset? initialOffset,
  }) {
    state.offset = initialOffset ?? state.offset;
    maxZIndex++;
    state.zIndex = maxZIndex;
    items.add(state);
    ensureVideoStateFor(state);
  }

  /// Enables approximate frame stepping for the currently active video.
  /// This deliberately advances by time, not decoded frames: video backends
  /// may repeat or skip frames when seeking.
  Future<bool> enableApproximateFrameStepping(int? activeItemIndex) async {
    final entry = _activeVideoEntry(activeItemIndex);
    if (entry == null) return false;

    final ui = entry.ui;
    final controller = ui.controller;
    if (controller == null || !controller.value.isInitialized) return false;

    try {
      await controller.pause();
    } catch (_) {
      return false;
    }
    _approximateFrameVideoId = entry.item.id;
    return true;
  }

  /// Starts a background FFprobe query without delaying playback controls.
  /// `avg_frame_rate` is the least surprising time-based estimate for both
  /// constant-rate video and VFR video; it is not a promise of decoded-frame
  /// precision. If probing fails or gives unusable metadata, the 42 ms fallback
  /// remains in effect.
  Future<void> loadApproximateFrameStep({
    required int? activeItemIndex,
    required String filePath,
  }) async {
    final entry = _activeVideoEntry(activeItemIndex);
    if (entry == null || entry.ui.frameStepProbeStarted) return;
    entry.ui.frameStepProbeStarted = true;

    try {
      await FFprobeKit.getMediaInformationAsync(filePath, (session) {
        // The selection may change while FFprobe runs. Keep the result for the
        // same VideoUi instance, but never write into a replacement state.
        if (videoStates[entry.item.id] != entry.ui) return;
        for (final stream
            in session.getMediaInformation()?.getStreams() ?? const []) {
          if (stream.getType() != 'video') continue;
          final step = approximateFrameStepFromRate(
                stream.getAverageFrameRate(),
              ) ??
              approximateFrameStepFromRate(stream.getRealFrameRate());
          if (step != null) entry.ui.approximateFrameStep = step;
          break;
        }
      });
    } catch (_) {
      // FFprobe is optional for frame stepping; keep the fallback.
    }
  }

  bool isApproximateFrameSteppingFor(int? activeItemIndex) {
    if (activeItemIndex == null ||
        activeItemIndex < 0 ||
        activeItemIndex >= items.length) {
      return false;
    }
    return _approximateFrameVideoId == items[activeItemIndex].id;
  }

  void clearApproximateFrameStepping() {
    final videoId = _approximateFrameVideoId;
    if (videoId != null) videoStates[videoId]?.seekCoalescer.cancelPending();
    _approximateFrameVideoId = null;
  }

  Future<void> seekActiveVideoBy({
    required int? activeItemIndex,
    required Duration delta,
  }) async {
    final entry = _activeVideoEntry(activeItemIndex);
    if (entry == null) return;

    // Frame stepping is intentionally bound to one video. Selecting another
    // item must not make comma/period step a stale controller.
    if (_approximateFrameVideoId != null &&
        _approximateFrameVideoId != entry.item.id) {
      clearApproximateFrameStepping();
    }

    final ui = entry.ui;
    final controller = ui.controller;
    if (controller == null || !controller.value.isInitialized) return;

    final duration = controller.value.duration;
    final base = ui.pendingSeekPosition ?? controller.value.position;
    final target = clampVideoSeekTarget(
      position: base,
      duration: duration,
      delta: delta,
    );
    ui.pendingSeekPosition = target;
    ui.seekRequestId++;

    try {
      await ui.seekCoalescer.request(
        target: target,
        seek: (nextTarget) async {
          await controller.seekTo(nextTarget);
          ui.posFrac = timeToFrac(duration, nextTarget);
        },
      );
    } catch (_) {
      // The controller may be disposed while an async seek is in flight.
    } finally {
      if (!ui.seekCoalescer.isRunning) {
        ui.pendingSeekPosition = null;
      }
    }
  }

  Future<void> toggleActiveVideoPlayPause(int? activeItemIndex) async {
    final entry = _activeVideoEntry(activeItemIndex);
    if (entry == null) return;

    final c = entry.ui.controller;
    if (c == null || !c.value.isInitialized) return;

    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
      clearApproximateFrameStepping();
    }
  }

  _ActiveVideoEntry? _activeVideoEntry(int? activeItemIndex) {
    if (activeItemIndex == null ||
        activeItemIndex < 0 ||
        activeItemIndex >= items.length) {
      return null;
    }
    final item = items[activeItemIndex];
    if (!item.isVideo) return null;
    final ui = videoStates[item.id];
    return ui == null ? null : _ActiveVideoEntry(item, ui);
  }
}

class _ActiveVideoEntry {
  const _ActiveVideoEntry(this.item, this.ui);

  final CollagePhotoState item;
  final VideoUi ui;
}

@visibleForTesting
Duration clampVideoSeekTarget({
  required Duration position,
  required Duration duration,
  required Duration delta,
}) {
  final target = position + delta;
  if (target <= Duration.zero || duration <= Duration.zero) {
    return Duration.zero;
  }
  return target >= duration ? duration : target;
}

////////////////////////////////////////////////////////////////
/// SECTION: Widget (UI)
////////////////////////////////////////////////////////////////

class PhotoCollageWidget extends StatefulWidget {
  final List<Photo> photos; // Уже выбранные фото
  final List<Photo> allPhotos; // Все доступные фото
  final Collage? initialCollage;
  final bool startWithSelectedPhotos;
  final ConceptReferenceDragSession? incomingDrag;
  final VoidCallback? onClose;
  final bool embeddedInConcept;
  final Future<void> Function(Collage collage)? onEmbeddedChanged;
  final Future<List<Photo>> Function(List<Photo> photos)? onImportedPhotos;
  final ValueChanged<bool>? onFullscreenChanged;

  const PhotoCollageWidget({
    super.key,
    required this.photos,
    required this.allPhotos,
    this.initialCollage,
    this.startWithSelectedPhotos = false,
    this.incomingDrag,
    this.onClose,
    this.embeddedInConcept = false,
    this.onEmbeddedChanged,
    this.onImportedPhotos,
    this.onFullscreenChanged,
  });

  @override
  State<PhotoCollageWidget> createState() => _PhotoCollageWidgetState();
}

class _PhotoCollageWidgetState extends State<PhotoCollageWidget> {
  // --- Keys ---
  final GlobalKey _collageKey = GlobalKey();
  final GlobalKey _deleteIconKey = GlobalKey();
  final GlobalKey _viewportStackKey = GlobalKey();
  final Map<String, GlobalKey> _textItemKeys = <String, GlobalKey>{};

  // --- Focus ---
  final FocusNode _focusNode = FocusNode();

  // --- Helpers/Services/Controller ---
  final TapDragTracker _tapDrag = TapDragTracker(slopPx: 8.0);
  final CollagePrefsService _prefs = CollagePrefsService();
  final CollagePersistService _persist = CollagePersistService();

  // --- Transform ---
  final TransformationController _transformationController =
      TransformationController();
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _ignoreTransformUpdates = false;
  double _collageScale = 1.0;
  static const double _minCollageScale = 0.9;
  static const double _maxCollageScale = 60.0;
  static const double _defaultCanvasSizeMultiplier = 144.0;
  static const double _iosCanvasSide = 12000.0;
  static const List<double> _canvasSizePresets = <double>[
    144.0,
    120.0,
    80.0,
    64.0,
    48.0,
    40.0,
    32.0,
    24.0,
    16.0,
    12.0,
    10.0,
    8.0,
    6.0,
    4.0,
    3.0,
    2.0,
    1.5,
    1.0,
    0.5,
  ];
  double _canvasSizeMultiplier = _defaultCanvasSizeMultiplier;
  static const int _maxViewZones = 10;
  static const List<Color> _viewZonePalette = [
    Colors.redAccent,
    Colors.orangeAccent,
    Colors.amber,
    Colors.greenAccent,
    Colors.cyanAccent,
    Colors.blueAccent,
    Colors.indigoAccent,
    Colors.purpleAccent,
    Colors.pinkAccent,
    Colors.tealAccent,
  ];

  // --- Items state ---
  late final Map<String, VideoUi> _videoStates = <String, VideoUi>{};
  late final List<CollagePhotoState> _items = <CollagePhotoState>[];
  late CollageController _controller;

  final Map<String, List<String>> _pickContexts = <String, List<String>>{};
  final Map<String, Photo> _photoByFileName = <String, Photo>{};
  final List<Photo> _allPhotosLocal = <Photo>[];

  int _maxZIndex = 0;
  int? _activeItemIndex;
  int? _activeViewZoneIndex;
  final List<_ViewZone?> _viewZones =
      List<_ViewZone?>.filled(_maxViewZones, null, growable: true);
  final List<Color> _viewZoneColors =
      List<Color>.generate(_maxViewZones, (i) => _viewZonePalette[i]);
  bool _showViewZoneOverlay = false;
  bool _instaSelectionMode = false;
  bool _isDraggingInstaSelection = false;
  bool _isSavingInstaCarousel = false;
  Offset? _instaSelectionStartCanvas;
  Rect? _instaSelectionDragStartRect;
  bool _isMovingInstaSelection = false;
  bool _isResizingInstaSelection = false;
  Rect? _instaSelectionRect;
  int? _draggingViewZoneIndex;
  Offset? _viewZoneDragLastScreen;
  int? _resizingViewZoneIndex;
  Offset? _viewZoneResizeStartScreenPos;
  Rect? _viewZoneResizeStartScreenRect;
  Offset? _viewZoneResizeAnchorTopLeft;
  double? _viewZoneResizeStartScale;
  Matrix4? _preViewZoneMatrix;
  PersistentBottomSheetController? _viewZoneSheetController;
  bool _skipViewZoneRestore = false;
  int? _pendingViewZoneIndex;
  double? _pendingZoomMultiplier;
  Offset _mobileCanvasJoystickOffset = Offset.zero;
  Timer? _mobileCanvasJoystickTimer;
  bool _isTouchCanvasPanActive = false;
  Offset? _touchCanvasPanLastGlobalPosition;

  // --- Delete drag target ---
  Rect _deleteRect = Rect.zero;
  bool _deleteHover = false;
  int? _draggingIndex; // индекс в _items (не в sorted!)
  String? _draggingTextItemId;
  DragDropImportService? _importService;
  ConceptReferenceDragSession? _listenedIncomingDrag;
  bool _incomingDragActive = false;
  Timer? _embeddedSaveDebounce;
  String? _lastEmbeddedSnapshot;
  final EmbeddedCollageAutosaveGate _embeddedAutosaveGate =
      EmbeddedCollageAutosaveGate();

  // --- Modes ---
  bool _overviewMode = false;
  List<Offset> _originalOffsets = <Offset>[];
  List<double> _originalScales = <double>[];

  bool _isItemScaleGestureActive = false;
  Offset? _itemDragLastGlobalFocalPoint;
  String? _trackpadPhotoGestureItemId;
  double? _trackpadPhotoGestureStartScale;
  Offset? _trackpadPhotoGestureStartOffset;
  Offset? _trackpadPhotoGestureCanvasFocal;
  bool _trackpadPhotoPinchActive = false;
  bool _isCropHandleGestureActive = false;
  bool _fullscreenBottomHoverLeft = false;
  bool _fullscreenBottomHoverRight = false;
  bool _iosCollageControlsExpanded = false;
  bool _isIOSLandscape = false;
  bool _allowIOSRoutePop = false;
  Timer? _arrowRepeatDelay;
  Timer? _arrowRepeatTick;
  LogicalKeyboardKey? _heldArrowKey;
  Timer? _approximateFrameRepeatTick;
  LogicalKeyboardKey? _heldApproximateFrameKey;
  String? _heldApproximateFrameVideoId;

  static const Duration _approximateFrameRepeatInterval = Duration(
    milliseconds: 100,
  );

  bool get _showDesktopTopBar =>
      isDesktopPlatform && !_isFullscreen && !widget.embeddedInConcept;

  void _popCollageRoute() {
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
      return;
    }
    if (!Platform.isIOS) {
      Navigator.pop(context);
      return;
    }

    // PopScope disables the iOS edge-swipe, so explicit UI back waits one frame
    // until the route can be popped programmatically.
    setState(() => _allowIOSRoutePop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.pop(context);
      if (mounted) {
        setState(() => _allowIOSRoutePop = false);
      }
    });
  }

  void _openSettings() {
    showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: 0.7),
      builder: (_) => const SettingsDialog(appVersion: null),
    );
  }

  PreferredSizeWidget _desktopTopBar() {
    final navHistory = NavigationHistoryService.instance;
    return MacosTopBar(
      onToggleSidebar: () {},
      onOpenNewWindow: () {
        WindowService.openWindow(
          route: '/my_collages',
          args: {},
          title: 'Refma - Collage',
        );
      },
      onBack: () => navHistory.goBack(context),
      onForward: () => navHistory.goForward(context),
      canGoBack: true,
      canGoForward: true,
      onUpload: () => Navigator.push(
        context,
        PageRouteBuilder(
          pageBuilder: (_, __, ___) => const UploadScreen(),
          transitionsBuilder: (_, __, ___, child) => child,
        ),
      ),
      onAllPhotos: () => Navigator.pushNamed(context, '/all_photos'),
      onCollages: () => Navigator.pushNamed(context, '/my_collages'),
      onConcepts: () => Navigator.pushNamed(context, '/concepts'),
      onTags: () => Navigator.pushNamed(context, '/all_tags'),
      onSettings: _openSettings,
      title: _currentCollage?.title ?? 'Collage',
      centerActions: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MacosTopCenterAction(
            icon: Icons.info_outline,
            onTap: _showHelp,
            tooltip: 'Help / Info',
          ),
          const SizedBox(width: 4),
          MacosTopCenterAction(
            icon: _isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            onTap: _toggleFullscreen,
            tooltip:
                _isFullscreen ? 'Exit fullscreen (F)' : 'Enter fullscreen (F)',
          ),
        ],
      ),
    );
  }

  void _exitEditingMode({bool keepActiveSelection = true}) {
    setState(() {
      _controller.clearEditing();
      _isItemScaleGestureActive = false;
      _isCropHandleGestureActive = false;
      _draggingIndex = null;
      _draggingTextItemId = null;
      _deleteHover = false;
      _tapDrag.clearAll();
      _clearActiveTextItem();
      for (final key in _controlsHover.keys) {
        _controlsHover[key] = false;
      }
      if (!keepActiveSelection) {
        _activeItemIndex = null;
      }
    });
  }

  void _scheduleDeleteRectUpdate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _updateDeleteRect();
    });
  }

  void _startArrowRepeat(LogicalKeyboardKey key) {
    if (_heldArrowKey == key && _arrowRepeatTick != null) return;
    _heldArrowKey = key;
    _arrowRepeatDelay?.cancel();
    _arrowRepeatTick?.cancel();
    _arrowRepeatDelay = Timer(const Duration(milliseconds: 250), () {
      _arrowRepeatTick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (_heldArrowKey == LogicalKeyboardKey.arrowRight) {
          _switchPhotoInActiveContainer(next: true);
        } else if (_heldArrowKey == LogicalKeyboardKey.arrowLeft) {
          _switchPhotoInActiveContainer(next: false);
        }
      });
    });
  }

  void _cancelArrowRepeat() {
    _heldArrowKey = null;
    _arrowRepeatDelay?.cancel();
    _arrowRepeatTick?.cancel();
    _arrowRepeatDelay = null;
    _arrowRepeatTick = null;
  }

  void _startApproximateFrameRepeat(LogicalKeyboardKey key) {
    if (_heldApproximateFrameKey == key &&
        _approximateFrameRepeatTick != null) {
      return;
    }
    final activeItemIndex = _activeItemIndex;
    if (activeItemIndex == null ||
        activeItemIndex < 0 ||
        activeItemIndex >= _items.length ||
        !_controller.isApproximateFrameSteppingFor(activeItemIndex)) {
      return;
    }

    _cancelApproximateFrameRepeat();
    _heldApproximateFrameKey = key;
    _heldApproximateFrameVideoId = _items[activeItemIndex].id;
    _approximateFrameRepeatTick = Timer.periodic(
      _approximateFrameRepeatInterval,
      (_) {
        final heldKey = _heldApproximateFrameKey;
        final heldVideoId = _heldApproximateFrameVideoId;
        if (heldKey == null ||
            heldVideoId == null ||
            _activeItemIndex == null ||
            _activeItemIndex! < 0 ||
            _activeItemIndex! >= _items.length ||
            _items[_activeItemIndex!].id != heldVideoId ||
            !_controller.isApproximateFrameSteppingFor(_activeItemIndex)) {
          _cancelApproximateFrameRepeat();
          return;
        }
        unawaited(_seekActiveVideoBySeconds(
          heldKey == LogicalKeyboardKey.comma ? -1 : 1,
        ));
      },
    );
  }

  void _cancelApproximateFrameRepeat() {
    _heldApproximateFrameKey = null;
    _heldApproximateFrameVideoId = null;
    _approximateFrameRepeatTick?.cancel();
    _approximateFrameRepeatTick = null;
  }

  void _handleCollageFocusChanged() {
    if (!_focusNode.hasFocus) _cancelApproximateFrameRepeat();
  }

  // --- UI ---
  Color _backgroundColor = Colors.black;
  String? _backgroundTextureId;
  double _backgroundTextureOpacity = .22;
  bool _isPrivate = false;
  bool _isFullscreen = false;
  bool _wasMaximizedBeforeFullscreen = false;

  bool _showTutorial = false;
  bool _showForInitDeleteIcon = true;
  bool _hasAutoFitted = false;
  bool _pendingInitialLayout = false;

  // hover state for video
  final Map<String, bool> _controlsHover = <String, bool>{};
  final Map<String, bool> _videoHover = <String, bool>{};

  final List<CollageDrawingStroke> _drawingStrokes = <CollageDrawingStroke>[];
  bool _drawingMode = false;
  Color _drawingColor = Colors.white;
  double _drawingWidth = 3.0;
  double _drawingOpacity = 1.0;
  bool _drawingEraser = false;
  int _drawingTool = CollageDrawingStroke.toolPencil;
  String? _activeDrawingStrokeId;
  bool _drawingSelectMode = false;
  Rect? _drawingSelectionRect;
  Offset? _drawingSelectionStart;
  Offset? _drawingSelectionLastPoint;
  bool _movingDrawingSelection = false;
  final Set<String> _selectedDrawingStrokeIds = <String>{};
  final Set<String> _baseSelectedDrawingStrokeIds = <String>{};
  final List<_DrawingUndoEntry> _drawingUndoStack = <_DrawingUndoEntry>[];
  Map<String, List<double>> _drawingMoveStartPointValues =
      <String, List<double>>{};
  bool _drawingSelectionMoved = false;
  final List<CollageTextItem> _textItems = <CollageTextItem>[];
  final TextEditingController _textEditingController = TextEditingController();
  final FocusNode _textFocusNode = FocusNode();
  String? _activeTextItemId;
  bool _ignoreNextCanvasTap = false;
  bool _textOverlayRefreshScheduled = false;

  Size _canvasViewportSize = Size.zero;
  static const double _videoControlsHeight = 34.0;
  final ScrollController _overviewScrollController = ScrollController();
  Collage? _currentCollage;

  @override
  void initState() {
    super.initState();

    _currentCollage = widget.initialCollage;
    _isPrivate = widget.initialCollage?.isPrivate ?? false;
    try {
      _importService = context.read<DragDropImportService>();
      _importService?.registerCollageHandler(_handleImportedPhotos);
      _importService?.registerCollageTextHandler(_handlePastedText);
    } on ProviderNotFoundException {
      // Embedded/test collages can work without desktop file-drop support.
    }

    _controller = CollageController(
      items: _items,
      videoStates: _videoStates,
      maxZIndex: _maxZIndex,
    );

    _focusNode.requestFocus();
    _focusNode.addListener(_handleCollageFocusChanged);
    _transformationController.addListener(_handleTransformChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initTutorialFlag();
      _updateDeleteRect();
      _ensureViewZoneState();
      if (!mounted) return;
      setState(() {
        _showForInitDeleteIcon = false;
      });
    });
    _listenToIncomingDrag(widget.incomingDrag);
  }

  @override
  void didUpdateWidget(covariant PhotoCollageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.incomingDrag, oldWidget.incomingDrag)) {
      _listenToIncomingDrag(widget.incomingDrag);
    }
    if (widget.embeddedInConcept && widget.allPhotos != oldWidget.allPhotos) {
      _syncAllPhotosFromWidget();
      final allowed = widget.allPhotos.map((photo) => photo.id).toSet();
      final previousLength = _items.length;
      _items.removeWhere(
        (item) => item.photo.id != 'dummy' && !allowed.contains(item.photo.id),
      );
      if (_items.length != previousLength) {
        _activeItemIndex = null;
        _scheduleEmbeddedSave();
      }
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _scheduleEmbeddedSave();
  }

  void _scheduleEmbeddedSave() {
    if (!_embeddedAutosaveGate.canSave ||
        !widget.embeddedInConcept ||
        widget.onEmbeddedChanged == null) {
      return;
    }
    _embeddedSaveDebounce?.cancel();
    _embeddedSaveDebounce = Timer(const Duration(milliseconds: 350), () {
      _persistEmbeddedSnapshotNow();
    });
  }

  void _persistEmbeddedSnapshotNow() {
    if (!_embeddedAutosaveGate.canSave ||
        !widget.embeddedInConcept ||
        widget.onEmbeddedChanged == null ||
        !mounted) {
      return;
    }
    _embeddedSaveDebounce?.cancel();
    final snapshot = _buildEmbeddedSnapshot();
    final signatureData = snapshot.toJson()..remove('dateUpdated');
    final signature = jsonEncode(signatureData);
    if (signature == _lastEmbeddedSnapshot) return;
    _lastEmbeddedSnapshot = signature;
    unawaited(widget.onEmbeddedChanged!(snapshot));
  }

  Collage _buildEmbeddedSnapshot() {
    final existing = _currentCollage;
    final now = DateTime.now();
    final items = <CollageItem>[
      for (final item in _items)
        CollageItem(
          fileName: item.photo.fileName,
          photoId: item.photo.id == 'dummy' ? null : item.photo.id,
          offsetX: item.offset.dx,
          offsetY: item.offset.dy,
          scale: item.scale,
          rotation: item.rotation,
          baseWidth: item.baseWidth,
          baseHeight: item.baseHeight,
          internalOffsetX: item.internalOffset.dx,
          internalOffsetY: item.internalOffset.dy,
          brightness: item.brightness,
          saturation: item.saturation,
          temp: item.temp,
          hue: item.hue,
          contrast: item.contrast,
          opacity: item.opacity,
          cropRectLeft: item.cropRect.left,
          cropRectTop: item.cropRect.top,
          cropRectRight: item.cropRect.right,
          cropRectBottom: item.cropRect.bottom,
          zIndex: item.zIndex,
          videoStartFrac: _videoStates[item.id]?.startFrac,
          videoEndFrac: _videoStates[item.id]?.endFrac,
          videoSpeed: _videoStates[item.id]?.speed,
          flipX: item.flipX,
        ),
    ];
    final zones = <CollageViewZoneEntry>[
      for (var index = 0; index < _viewZones.length; index++)
        if (_viewZones[index] case final zone?)
          CollageViewZoneEntry(
            index: index,
            translationX: zone.translation.dx,
            translationY: zone.translation.dy,
            scale: zone.scale,
          ),
    ];
    return Collage(
      id: existing?.id ?? const Uuid().v4(),
      title: existing?.title ?? 'Concept Canvas',
      backgroundColorValue: _backgroundColor.toARGB32(),
      backgroundTextureId: _backgroundTextureId,
      backgroundTextureOpacity: _backgroundTextureOpacity,
      items: items,
      dateCreated: existing?.dateCreated ?? now,
      dateUpdated: now,
      canvasOffsetX:
          TransformMath.getTranslation(_transformationController.value).dx,
      canvasOffsetY:
          TransformMath.getTranslation(_transformationController.value).dy,
      canvasScale: TransformMath.getScale(_transformationController.value),
      viewZones: zones,
      drawingStrokes: _drawingStrokes
          .map((stroke) => CollageDrawingStroke.fromJson(stroke.toJson()))
          .toList(growable: false),
      textItems: _textItems
          .map((item) => CollageTextItem.fromJson(item.toJson()))
          .toList(growable: false),
    );
  }

  void _listenToIncomingDrag(ConceptReferenceDragSession? session) {
    if (session == null || identical(session, _listenedIncomingDrag)) return;
    _listenedIncomingDrag = session;
    _incomingDragActive = true;
    unawaited(_consumeIncomingDrag(session));
  }

  Future<void> _consumeIncomingDrag(
    ConceptReferenceDragSession session,
  ) async {
    final globalPosition = await session.completed;
    if (!mounted) return;
    setState(() => _incomingDragActive = false);
    if (globalPosition == null) return;

    final photosById = <String, Photo>{
      for (final photo in _allPhotosLocal) photo.id: photo,
    };
    final photos = session.references
        .map((reference) => photosById[reference.photoId])
        .whereType<Photo>()
        .toList(growable: false);
    if (photos.isEmpty) return;

    final added = <CollagePhotoState>[];
    for (final photo in photos) {
      added.add(_createCollagePhotoState(photo));
    }
    setState(() {
      // Concept Gallery drag is another import path into the same Collage.
      // Dropped-photo layout is calculated in viewport coordinates. Using
      // the transformed collage box here would invert the canvas transform
      // once now and then a second time in _screenToCanvas below.
      final localDrop = _globalToViewportPoint(globalPosition);
      if (localDrop != null && session.sourceDisplaySizes.isNotEmpty) {
        _layoutDroppedPhotoBatch(
          added,
          localDrop,
          session.sourceDisplaySizes,
          sourceDragAnchor: session.sourceDragAnchor,
        );
      } else {
        // Non-gallery imports do not carry a source card size and retain the
        // regular centered import layout.
        _layoutNewPhotoBatch(added);
      }
      for (final item in added) {
        _controller.addState(item, initialOffset: item.offset);
      }
      _activeItemIndex = _items.length - 1;
      _maxZIndex = _controller.maxZIndex;
    });
    HapticFeedback.mediumImpact();
  }

  void _ensureViewZoneState() {
    _ensureViewZoneListSize();
    _ensureViewZoneColors();
  }

  void _ensureViewZoneListSize() {
    if (_viewZones.length >= _maxViewZones) return;
    for (int i = _viewZones.length; i < _maxViewZones; i++) {
      _viewZones.add(null);
    }
  }

  void _ensureViewZoneColors() {
    if (_viewZoneColors.length >= _maxViewZones) return;
    for (int i = _viewZoneColors.length; i < _maxViewZones; i++) {
      _viewZoneColors.add(_viewZonePalette[i % _viewZonePalette.length]);
    }
  }

  Future<void> _initTutorialFlag() async {
    final passed = await _prefs.isTutorPassed();
    if (!passed && mounted) {
      setState(() => _showTutorial = true);
    }
  }

  void _syncAllPhotosFromWidget() {
    for (final p in widget.allPhotos) {
      if (_photoByFileName.containsKey(p.fileName)) continue;
      _photoByFileName[p.fileName] = p;
      _allPhotosLocal.add(p);
    }
  }

  void _registerPhoto(Photo photo) {
    if (_photoByFileName.containsKey(photo.fileName)) return;
    _photoByFileName[photo.fileName] = photo;
    _allPhotosLocal.add(photo);
  }

  void _initEmptyCollage() {
    _items.clear();
    _videoStates.clear();
    _drawingStrokes.clear();
    _drawingUndoStack.clear();
    _clearDrawingSelectionFields();
    _textItems.clear();
    _clearActiveTextItem();
    _maxZIndex = 0;
    _activeItemIndex = null;
    _controller.maxZIndex = 0;
    _pendingInitialLayout = false;
    setState(() {});
  }

  void _initCollageFromSelectedPhotos() {
    _items.clear();
    _videoStates.clear();
    _drawingStrokes.clear();
    _drawingUndoStack.clear();
    _clearDrawingSelectionFields();
    _textItems.clear();
    _clearActiveTextItem();
    _pendingInitialLayout = true;

    final filtered = widget.photos.where(
      (p) => p.mediaType == 'image' || p.mediaType == 'video',
    );

    for (final p in filtered) {
      final s = _createCollagePhotoState(p);
      _items.add(s);
      if (p.mediaType == 'video') {
        _videoStates[s.id] = VideoUi();
      }
    }
  }

  void _applyInitialLayoutForSelectedPhotos() {
    if (_items.isEmpty) return;

    _layoutNewPhotoBatch(_items);
    if (_items.length == 1) {
      _activeItemIndex = 0;
    }

    for (int i = 0; i < _items.length; i++) {
      _items[i].zIndex = i;
    }
    _maxZIndex = _items.length;
    _controller.maxZIndex = _maxZIndex;

    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    _syncAllPhotosFromWidget();

    if (_items.isEmpty) {
      if (widget.initialCollage != null) {
        _initCollageFromExisting(widget.initialCollage!);
      } else if (widget.startWithSelectedPhotos && widget.photos.isNotEmpty) {
        _initCollageFromSelectedPhotos();
      } else {
        _initEmptyCollage(); // ✅ только пусто
      }
      _controller.maxZIndex = _maxZIndex;
    }

    if (!_hasAutoFitted) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final initial = widget.initialCollage;
        final hasDurableViewport = initial?.canvasOffsetX != null &&
            initial?.canvasOffsetY != null &&
            initial?.canvasScale != null;
        // Embedded canvases own their viewport. Waiting for the unrelated
        // global collage-scale preference delayed hydration and could discard
        // the user's first gesture after opening a Concept.
        final saved =
            initial != null && !hasDurableViewport && !widget.embeddedInConcept
                ? await _prefs.loadCollageScale()
                : null;
        if (!mounted) return;
        if (widget.initialCollage == null) {
          final size = _viewportSize();
          final scale = 5.0;
          final center = Offset(size.width / 2, size.height / 2);
          final translation =
              Offset(center.dx * (1 - scale), center.dy * (1 - scale));
          _setTransform(
              TransformMath.matrixFromOffsetScale(translation, scale));
        } else if (widget.initialCollage?.canvasOffsetX != null &&
            widget.initialCollage?.canvasOffsetY != null &&
            widget.initialCollage?.canvasScale != null) {
          final savedScale = widget.initialCollage!.canvasScale!
              .clamp(_minCollageScale, _maxCollageScale);
          final translation = Offset(
            widget.initialCollage!.canvasOffsetX!,
            widget.initialCollage!.canvasOffsetY!,
          );
          _setTransform(
              TransformMath.matrixFromOffsetScale(translation, savedScale));
        } else if (widget.embeddedInConcept &&
            widget.initialCollage?.canvasScale == null) {
          // A new Concept Canvas should feel like a close view into a much
          // larger field, with generous room to zoom out. Three quarters of
          // the logarithmic slider is intentional: using a linear 75% of the
          // 60x maximum would start far too close.
          final scale = _sliderValueToScale(.75);
          final size = _viewportSize();
          final center = Offset(size.width / 2, size.height / 2);
          final translation =
              Offset(center.dx * (1 - scale), center.dy * (1 - scale));
          _setTransform(
              TransformMath.matrixFromOffsetScale(translation, scale));
        } else if (saved != null) {
          final clamped = saved.clamp(_minCollageScale, _maxCollageScale);
          final translation =
              TransformMath.getTranslation(_transformationController.value);
          _setTransform(
              TransformMath.matrixFromOffsetScale(translation, clamped));
        }
        if (_pendingInitialLayout) {
          _pendingInitialLayout = false;
          _applyInitialLayoutForSelectedPhotos();
        }
        _ensureDefaultViewZone();
        _updateDeleteRect();
        _hasAutoFitted = true;
        if (widget.embeddedInConcept) {
          // Rebuilds required to reconstruct items and load preferences must
          // never persist the controller's temporary identity matrix over the
          // durable Concept snapshot. Autosave starts only after the saved
          // transform has been applied.
          _embeddedAutosaveGate.markHydrated();
          final hydrated = _buildEmbeddedSnapshot();
          final signatureData = hydrated.toJson()..remove('dateUpdated');
          _lastEmbeddedSnapshot = jsonEncode(signatureData);
        }
      });
    }
  }

  void _handleTransformChanged() {
    if (_ignoreTransformUpdates) return;
    final matrix = _transformationController.value;
    final scale = TransformMath.getScale(matrix);
    if (!mounted) return;
    setState(() {
      _collageScale = scale;
    });
  }

  void _setTransform(Matrix4 matrix) {
    final scale = TransformMath.getScale(matrix);
    _ignoreTransformUpdates = true;
    _transformationController.value = matrix;
    _ignoreTransformUpdates = false;

    if (mounted) {
      setState(() {
        _collageScale = scale;
      });
    }
  }

  void _setTransformWithoutUiRebuild(Matrix4 matrix) {
    _ignoreTransformUpdates = true;
    _transformationController.value = matrix;
    _ignoreTransformUpdates = false;
    _scheduleEmbeddedSave();
  }

  Future<void> _saveCollageScale(double scale) async {
    await _prefs.saveCollageScale(scale);
  }

  void _translateCanvasByScreenDelta(Offset delta) {
    if (delta == Offset.zero || _overviewMode) return;

    final next = _transformationController.value.clone()
      ..translate(delta.dx, delta.dy);
    final scale = TransformMath.getScale(next);
    final canvas = _currentCanvasSize();
    final viewport = _viewportSize();
    final scaledWidth = canvas.width * scale;
    final scaledHeight = canvas.height * scale;

    double tx = next.storage[12];
    double ty = next.storage[13];

    if (scaledWidth <= viewport.width) {
      tx = (viewport.width - scaledWidth) / 2;
    } else {
      tx = tx.clamp(viewport.width - scaledWidth, 0.0).toDouble();
    }

    if (scaledHeight <= viewport.height) {
      ty = (viewport.height - scaledHeight) / 2;
    } else {
      ty = ty.clamp(viewport.height - scaledHeight, 0.0).toDouble();
    }

    next.storage[12] = tx;
    next.storage[13] = ty;
    _setTransformWithoutUiRebuild(next);
  }

  void _applyMobileCanvasPan(Offset direction) {
    if (_overviewMode || direction == Offset.zero) return;
    _translateCanvasByScreenDelta(direction);
  }

  void _startMobileCanvasJoystick() {
    _mobileCanvasJoystickTimer?.cancel();
    _mobileCanvasJoystickTimer =
        Timer.periodic(const Duration(milliseconds: 16), (_) {
      if (!mounted || _mobileCanvasJoystickOffset == Offset.zero) return;
      final distance = _mobileCanvasJoystickOffset.distance.clamp(0.0, 1.0);
      if (distance <= 0) return;
      final direction = -_mobileCanvasJoystickOffset / distance;
      final speed = (4.0 + 12.0 * distance) / 6;
      _applyMobileCanvasPan(direction * speed);
    });
  }

  void _stopMobileCanvasJoystick() {
    _mobileCanvasJoystickTimer?.cancel();
    _mobileCanvasJoystickTimer = null;
    if (!mounted || _mobileCanvasJoystickOffset == Offset.zero) return;
    setState(() {
      _mobileCanvasJoystickOffset = Offset.zero;
    });
  }

  bool get _canPanCanvasByTouch {
    return isMobilePlatform &&
        !_overviewMode &&
        !_drawingMode &&
        _activeTextItemId == null &&
        !_instaSelectionMode &&
        !_showViewZoneOverlay &&
        !_isSavingInstaCarousel &&
        !_isItemScaleGestureActive &&
        _draggingIndex == null;
  }

  void _startTouchCanvasPan(DragStartDetails details) {
    if (!_canPanCanvasByTouch) return;
    _exitEditingMode();
    _isTouchCanvasPanActive = true;
    _touchCanvasPanLastGlobalPosition = details.globalPosition;
  }

  void _updateTouchCanvasPan(DragUpdateDetails details) {
    if (!_isTouchCanvasPanActive || !_canPanCanvasByTouch) return;
    final previous = _touchCanvasPanLastGlobalPosition;
    if (previous == null) {
      _touchCanvasPanLastGlobalPosition = details.globalPosition;
      return;
    }

    final delta = details.globalPosition - previous;
    _touchCanvasPanLastGlobalPosition = details.globalPosition;
    _translateCanvasByScreenDelta(delta);
  }

  void _endTouchCanvasPan() {
    if (!_isTouchCanvasPanActive) return;
    _isTouchCanvasPanActive = false;
    _touchCanvasPanLastGlobalPosition = null;
    _saveCollageScale(_collageScale);
  }

  void _zoomToScale(double scale, Offset focalPoint) {
    final next = TransformMath.zoomToScale(
      current: _transformationController.value,
      targetScale: scale,
      minScale: _minCollageScale,
      maxScale: _maxCollageScale,
      focalPoint: focalPoint,
    );
    _setTransform(next);
  }

  void _updateDeleteRect() {
    final iconBox =
        _deleteIconKey.currentContext?.findRenderObject() as RenderBox?;
    if (iconBox == null) return;
    final position = iconBox.localToGlobal(Offset.zero);
    setState(() {
      _deleteRect = Rect.fromLTWH(
        position.dx,
        position.dy,
        iconBox.size.width,
        iconBox.size.height,
      );
    });
  }

  // ----------------------------
  // Init collage items
  // ----------------------------

  void _initCollageFromExisting(Collage collage) {
    _backgroundColor = Color(collage.backgroundColorValue);
    _backgroundTextureId = collage.backgroundTextureId;
    _backgroundTextureOpacity =
        (collage.backgroundTextureOpacity ?? .22).clamp(0.0, 1.0);
    _isPrivate = collage.isPrivate ?? false;
    _pendingInitialLayout = false;

    _items.clear();
    _videoStates.clear();
    _drawingStrokes
      ..clear()
      ..addAll(collage.drawingStrokes ?? const <CollageDrawingStroke>[]);
    _drawingUndoStack.clear();
    _clearDrawingSelectionFields();
    _textItems
      ..clear()
      ..addAll(collage.textItems ?? const <CollageTextItem>[]);
    _clearActiveTextItem();

    for (final src in collage.items) {
      final photo = widget.allPhotos.firstWhere(
        (p) => src.photoId != null
            ? p.id == src.photoId
            : p.fileName == src.fileName,
        orElse: () => Photo(
          folderIds: [],
          comment: '',
          tagIds: [],
          path: '',
          id: 'dummy',
          fileName: src.fileName,
          mediaType: 'image',
          dateAdded: DateTime.now(),
          sortOrder: 0,
        ),
      );
      _registerPhoto(photo);

      final item = CollagePhotoState(
        id: const Uuid().v4(),
        photo: photo,
        offset: Offset(src.offsetX, src.offsetY),
        scale: src.scale,
        rotation: src.rotation,
        zIndex: src.zIndex,
        baseWidth: src.baseWidth,
        baseHeight: src.baseHeight,
        brightness: src.brightness,
        saturation: src.saturation,
        temp: src.temp,
        hue: src.hue,
        contrast: src.contrast,
        opacity: src.opacity,
        cropRect: Rect.fromLTRB(
          src.cropRectLeft,
          src.cropRectTop,
          src.cropRectRight,
          src.cropRectBottom,
        ),
        internalOffset: Offset(src.internalOffsetX, src.internalOffsetY),
        flipX: src.flipX,
      );

      _items.add(item);

      if (photo.mediaType == 'video') {
        _videoStates[item.id] = VideoUi(
          startFrac: (src.videoStartFrac ?? 0.0).clamp(0.0, 1.0),
          endFrac: (src.videoEndFrac ?? 1.0).clamp(0.0, 1.0),
          speed: (src.videoSpeed ?? 1.0).clamp(0.1, 4.0),
          posFrac: 0.0,
          volume: 0.0,
          duration: Duration.zero,
        );
      }
    }

    final zIndexes = <int>[
      for (final item in _items) item.zIndex,
      for (final stroke in _drawingStrokes) stroke.zIndex,
      for (final text in _textItems) text.zIndex,
    ];
    _maxZIndex = zIndexes.isEmpty ? 0 : zIndexes.reduce(math.max);
    _controller.maxZIndex = _maxZIndex;

    for (var i = 0; i < _viewZones.length; i++) {
      _viewZones[i] = null;
    }
    final zones = collage.viewZones ?? const <CollageViewZoneEntry>[];
    for (final zone in zones) {
      if (zone.index < 0 || zone.index >= _viewZones.length) continue;
      _viewZones[zone.index] = _ViewZone(
        translation: Offset(zone.translationX, zone.translationY),
        scale: zone.scale,
      );
    }

    setState(() {});
  }

  void _initCollageItems() {
    if (widget.initialCollage == null) {
      // ✅ создаём новый коллаж — всегда пустой
      _items.clear();
      _videoStates.clear();
      _drawingStrokes.clear();
      _drawingUndoStack.clear();
      _clearDrawingSelectionFields();
      _textItems.clear();
      _clearActiveTextItem();
      _maxZIndex = 0;
      _activeItemIndex = null;
      setState(() {});
      return;
    }
    _items.clear();
    _videoStates.clear();
    _drawingStrokes.clear();
    _drawingUndoStack.clear();
    _clearDrawingSelectionFields();
    _textItems.clear();
    _clearActiveTextItem();

    final filtered = widget.photos.where(
      (p) => p.mediaType == 'image' || p.mediaType == 'video',
    );

    for (final p in filtered) {
      final s = _createCollagePhotoState(p);
      _items.add(s);
      if (p.mediaType == 'video') {
        _videoStates[s.id] = VideoUi();
      }
    }

    _layoutNewPhotoBatch(_items);
    if (_items.length == 1) {
      _activeItemIndex = 0;
    }

    for (int i = 0; i < _items.length; i++) {
      _items[i].zIndex = i;
    }
    _maxZIndex = _items.length;
    _controller.maxZIndex = _maxZIndex;

    setState(() {});
  }

  CollagePhotoState _createCollagePhotoState(Photo photo) {
    final naturalSize = _getNaturalSizeForPhoto(photo);
    final baseW = naturalSize.width;
    final baseH = naturalSize.height;

    return CollagePhotoState(
      id: const Uuid().v4(),
      photo: photo,
      offset: Offset.zero,
      scale: 1.0,
      rotation: 0.0,
      zIndex: 0,
      baseWidth: baseW,
      baseHeight: baseH,
      isEditing: false,
      cropRect: const Rect.fromLTWH(0, 0, 1, 1),
      brightness: 1.0,
      saturation: 1.0,
      temp: 0.0,
      hue: 0.0,
      contrast: 1.0,
      opacity: 1.0,
      flipX: false,
    );
  }

  // ----------------------------
  // Keyboard actions
  // ----------------------------

  Future<void> _seekActiveVideoBySeconds(int deltaSeconds) async {
    final activeIsFrameStepping =
        _controller.isApproximateFrameSteppingFor(_activeItemIndex);
    final direction = deltaSeconds.isNegative ? -1 : 1;
    final activeItemIndex = _activeItemIndex;
    final frameStep = activeItemIndex == null ||
            activeItemIndex < 0 ||
            activeItemIndex >= _items.length
        ? CollageController.approximateFrameStep
        : _videoStates[_items[activeItemIndex].id]?.approximateFrameStep ??
            CollageController.approximateFrameStep;
    await _controller.seekActiveVideoBy(
      activeItemIndex: _activeItemIndex,
      delta: activeIsFrameStepping
          ? frameStep * direction
          : Duration(seconds: deltaSeconds),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _enableApproximateFrameStepping() async {
    final activeItemIndex = _activeItemIndex;
    final enabled =
        await _controller.enableApproximateFrameStepping(activeItemIndex);
    if (enabled &&
        activeItemIndex != null &&
        activeItemIndex >= 0 &&
        activeItemIndex < _items.length) {
      unawaited(_controller.loadApproximateFrameStep(
        activeItemIndex: activeItemIndex,
        filePath: _resolvePhotoPath(_items[activeItemIndex].photo),
      ));
    }
    // A selection change while pause() was in flight must not leave the
    // newly active item in the previous video's frame-step mode.
    if (_activeItemIndex != activeItemIndex) {
      _controller.clearApproximateFrameStepping();
    }
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _toggleActiveVideoPlayPause() async {
    await _controller.toggleActiveVideoPlayPause(_activeItemIndex);
    if (!_controller.isApproximateFrameSteppingFor(_activeItemIndex)) {
      _cancelApproximateFrameRepeat();
    }
    if (!mounted) return;
    setState(() {});
  }

  void _zoomByStep(double multiplier) {
    final current = _collageScale;
    final next =
        (current * multiplier).clamp(_minCollageScale, _maxCollageScale);
    final focal = _canvasViewportSize == Size.zero
        ? Offset.zero
        : _canvasViewportSize.center(Offset.zero);
    _zoomToScale(next, focal);
    _saveCollageScale(next);
  }

  // ----------------------------
  // Overview mode
  // ----------------------------

  void _toggleOverviewMode() {
    setState(() {
      _overviewMode = !_overviewMode;
      if (_overviewMode) {
        _enterOverviewLayout();
      } else {
        _exitOverviewLayout();
      }
    });
  }

  void _enterOverviewLayout() {
    _originalOffsets = _items.map((e) => e.offset).toList();
    _originalScales = _items.map((e) => e.scale).toList();
  }

  void _exitOverviewLayout({int? bringToFrontIndex}) {
    if (_originalOffsets.length == _items.length &&
        _originalScales.length == _items.length) {
      for (int i = 0; i < _items.length; i++) {
        _items[i].offset = _originalOffsets[i];
        _items[i].scale = _originalScales[i];
      }
    }

    if (bringToFrontIndex != null &&
        bringToFrontIndex >= 0 &&
        bringToFrontIndex < _items.length) {
      _controller.bringToFront(_items[bringToFrontIndex]);
      _maxZIndex = _controller.maxZIndex;
    }

    setState(() {
      _overviewMode = false;
    });
  }

  // ----------------------------
  // UI actions
  // ----------------------------

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    setState(() {
      _isFullscreen = next;
      if (isMobilePlatform) {
        _iosCollageControlsExpanded = false;
      }
    });
    widget.onFullscreenChanged?.call(next);
    if (isMobilePlatform) {
      if (next) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        WakelockPlus.enable();
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        WakelockPlus.disable();
      }
      return;
    }
    if (!isDesktopPlatform) return;
    try {
      if (next && isMacOSDesktopPlatform) {
        WakelockPlus.enable();
        _wasMaximizedBeforeFullscreen = await windowManager.isMaximized();
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: false,
        );
        await windowManager.maximize();
      } else if (isMacOSDesktopPlatform) {
        WakelockPlus.disable();
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: true,
        );
        if (!_wasMaximizedBeforeFullscreen) {
          await windowManager.unmaximize();
        }
      }
    } catch (_) {}
  }

  Future<void> _restoreDesktopWindowChrome() async {
    if (!isMacOSDesktopPlatform || !_isFullscreen) return;
    try {
      WakelockPlus.disable();
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: true,
      );
      if (!_wasMaximizedBeforeFullscreen) {
        await windowManager.unmaximize();
      }
    } catch (_) {}
  }

  Future<void> _toggleIOSOrientation() async {
    if (!isMobilePlatform) return;

    final nextLandscape = !_isIOSLandscape;
    final currentViewport = _viewportSize();
    final canvasAnchor = _screenToCanvas(currentViewport.center(Offset.zero));
    final scale = TransformMath.getScale(_transformationController.value)
        .clamp(_minCollageScale, _maxCollageScale)
        .toDouble();

    setState(() {
      _isIOSLandscape = nextLandscape;
      _iosCollageControlsExpanded = false;
    });

    await SystemChrome.setPreferredOrientations(
      nextLandscape
          ? const [DeviceOrientation.landscapeRight]
          : const [DeviceOrientation.portraitUp],
    );
    _restoreCanvasAnchorAfterLayout(canvasAnchor, scale);
  }

  void _restoreCanvasAnchorAfterLayout(Offset canvasAnchor, double scale) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final viewport = _viewportSize();
        if (viewport.width <= 0 || viewport.height <= 0) return;

        final center = viewport.center(Offset.zero);
        final translation = center - canvasAnchor * scale;
        _setTransform(
          TransformMath.matrixFromOffsetScale(translation, scale),
        );
      });
    });
  }

  void _showHelp() {
    setState(() {
      _showTutorial = true;
    });
  }

  Future<void> _markTutorialPassed() async {
    await _prefs.markTutorPassed();
  }

  _BackgroundTextureOption? get _selectedBackgroundTexture {
    final id = _backgroundTextureId;
    if (id == null) return null;
    for (final option in _backgroundTextureOptions) {
      if (option.id == id) return option;
    }
    return null;
  }

  Widget _buildCanvasBackground() {
    final texture = _selectedBackgroundTexture;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: _backgroundColor),
        if (texture != null && _backgroundTextureOpacity > 0)
          IgnorePointer(
            child: Opacity(
              opacity: _backgroundTextureOpacity,
              child: Image.asset(
                texture.assetPath,
                alignment: Alignment.topLeft,
                // The background lives inside the zoomed Canvas. Counteract
                // that transform so one source pixel remains approximately
                // one viewport pixel instead of turning into a huge blurred
                // block at the Concept Canvas' high default zoom.
                scale: math.max(_collageScale, .001),
                fit: BoxFit.none,
                repeat: ImageRepeat.repeat,
                filterQuality: FilterQuality.low,
                gaplessPlayback: true,
              ),
            ),
          ),
      ],
    );
  }

  void _showColorPickerDialog() {
    final oldColor = _backgroundColor;
    final oldTextureId = _backgroundTextureId;
    final oldTextureOpacity = _backgroundTextureOpacity;
    Color tempColor = _backgroundColor;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          void refresh(VoidCallback update) {
            setState(update);
            setDialogState(() {});
          }

          Widget textureTile(_BackgroundTextureOption? option) {
            final selected = _backgroundTextureId == option?.id;
            return InkWell(
              key: Key('collage-background-texture-${option?.id ?? 'none'}'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => refresh(() {
                _backgroundTextureId = option?.id;
              }),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: _backgroundColor,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: selected
                              ? context.appThemeColors.text
                              : context.appThemeColors.border,
                          width: selected ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: option == null
                          ? Center(
                              child: Icon(
                                Icons.block,
                                size: 18,
                                color: context.appThemeColors.subtle,
                              ),
                            )
                          : Opacity(
                              opacity: _backgroundTextureOpacity,
                              child: Image.asset(
                                option.assetPath,
                                width: double.infinity,
                                height: double.infinity,
                                fit: BoxFit.cover,
                                filterQuality: FilterQuality.low,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    option?.label ?? 'None',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                ],
              ),
            );
          }

          return AlertDialog(
            title: const Text('Background'),
            content: SizedBox(
              width: 430,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Color',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    BlockPicker(
                      pickerColor: tempColor,
                      availableColors: const [
                        Colors.white,
                        Colors.black,
                        Color(0xFF111111),
                        Colors.grey,
                        Colors.blueGrey,
                        Colors.brown,
                        Colors.red,
                        Colors.redAccent,
                        Colors.pink,
                        Colors.purple,
                        Colors.indigo,
                        Colors.blue,
                        Colors.lightBlue,
                        Colors.cyan,
                        Colors.teal,
                        Colors.green,
                        Colors.lightGreen,
                        Colors.lime,
                        Colors.yellow,
                        Colors.amber,
                        Colors.orange,
                        Colors.deepOrange,
                      ],
                      layoutBuilder: (context, colors, child) => SizedBox(
                        height: 102,
                        child: GridView.count(
                          crossAxisCount: 11,
                          crossAxisSpacing: 5,
                          mainAxisSpacing: 5,
                          children: [for (final color in colors) child(color)],
                        ),
                      ),
                      itemBuilder: (color, isCurrentColor, changeColor) {
                        final isLight = color.computeLuminance() > .7;
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: color,
                            border: Border.all(
                              color: isCurrentColor
                                  ? context.appThemeColors.text
                                  : context.appThemeColors.border,
                              width: isCurrentColor ? 2 : 1,
                            ),
                          ),
                          child: InkWell(
                            onTap: changeColor,
                            customBorder: const CircleBorder(),
                            child: isCurrentColor
                                ? Icon(
                                    Icons.check,
                                    color:
                                        isLight ? Colors.black : Colors.white,
                                    size: 12,
                                  )
                                : null,
                          ),
                        );
                      },
                      onColorChanged: (color) {
                        tempColor = color;
                        refresh(() => _backgroundColor = color);
                      },
                    ),
                    const SizedBox(height: 18),
                    Divider(color: context.appThemeColors.border, height: 1),
                    const SizedBox(height: 16),
                    const Text(
                      'Surface',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 150,
                      child: GridView.count(
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 4,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.35,
                        children: [
                          textureTile(null),
                          for (final option in _backgroundTextureOptions)
                            textureTile(option),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text('Texture intensity'),
                        const Spacer(),
                        Text(
                          '${(_backgroundTextureOpacity * 100).round()}%',
                          style: TextStyle(
                            color: context.appThemeColors.subtle,
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Slider(
                      key: const Key('collage-background-texture-opacity'),
                      min: 0,
                      max: .65,
                      value: _backgroundTextureOpacity.clamp(0, .65),
                      onChanged: _backgroundTextureId == null
                          ? null
                          : (value) => refresh(
                                () => _backgroundTextureOpacity = value,
                              ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  setState(() {
                    _backgroundColor = oldColor;
                    _backgroundTextureId = oldTextureId;
                    _backgroundTextureOpacity = oldTextureOpacity;
                  });
                  Navigator.pop(dialogContext);
                },
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmCancelCollage() async {
    final shouldClose = await showDialog<bool>(
      context: context,
      builder: (_) {
        return AlertDialog(
          title: const Text('Cancel collage?'),
          content: const Text(
            'Close this collage without any additional confirmation?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );

    if (shouldClose == true && mounted) {
      _popCollageRoute();
    }
  }

  void _showAllPhotosSheet({Offset? globalPlacementPoint}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return FractionallySizedBox(
          widthFactor: 1,
          heightFactor: 1,
          child: DraggablePhotoPickerSheet(
            onPhotoSelected: (result) {
              Navigator.pop(context);
              unawaited(
                _addPickedToCollage(
                  <PhotoPickResult>[result],
                  globalPlacementPoint: globalPlacementPoint,
                ),
              );
            },
            onMultiSelectDone: (List<PhotoPickResult> list) {
              Navigator.pop(context);
              unawaited(
                _addPickedToCollage(
                  list,
                  globalPlacementPoint: globalPlacementPoint,
                ),
              );
            },
          ),
        );
      },
    );
  }

  Future<void> _addPickedToCollage(
    List<PhotoPickResult> results, {
    Offset? globalPlacementPoint,
  }) async {
    if (results.isEmpty) return;
    var acceptedResults = results;
    final onImportedPhotos = widget.onImportedPhotos;
    if (onImportedPhotos != null) {
      final accepted = await onImportedPhotos(
        results.map((result) => result.photo).toList(growable: false),
      );
      if (!mounted) return;
      final acceptedIds = accepted.map((photo) => photo.id).toSet();
      acceptedResults = results
          .where((result) => acceptedIds.contains(result.photo.id))
          .toList(growable: false);
    }
    if (acceptedResults.isEmpty) return;
    for (final result in acceptedResults) {
      _registerPhoto(result.photo);
      _pickContexts.putIfAbsent(
        result.contextId,
        () => result.contextFileNames,
      );
    }

    setState(() {
      final items = <CollagePhotoState>[
        for (final result in acceptedResults)
          _createCollagePhotoState(result.photo),
      ];
      _layoutNewPhotoBatch(
        items,
        viewportCenter: globalPlacementPoint == null
            ? null
            : _globalToViewportPoint(globalPlacementPoint),
      );
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final result = acceptedResults[i];
        _controller.addState(item, initialOffset: item.offset);
        item.pickContextId = result.contextId;
        item.pickContextIndex = result.indexInContext;
      }
      _maxZIndex = _controller.maxZIndex;
    });
  }

  void _showCanvasContextMenu(Offset globalPosition) {
    if (!isMacOSDesktopPlatform || _overviewMode || _drawingMode) return;
    unawaited(
      CollageCanvasContextMenu.show(
        context: context,
        globalPosition: globalPosition,
        onAddImage: () =>
            _showAllPhotosSheet(globalPlacementPoint: globalPosition),
      ),
    );
  }

  void _addPhotosToCollage(List<Photo> photos) {
    if (photos.isEmpty) return;
    for (final photo in photos) {
      _registerPhoto(photo);
    }
    setState(() {
      final items = <CollagePhotoState>[
        for (final photo in photos) _createCollagePhotoState(photo),
      ];
      _layoutNewPhotoBatch(items);
      for (final item in items) {
        _controller.addState(item, initialOffset: item.offset);
      }
      _maxZIndex = _controller.maxZIndex;
    });
    _persistEmbeddedSnapshotNow();
  }

  void _activateAsImportDestination() {
    _importService?.activateCanvasHandler(_handleImportedPhotos);
    _importService?.activateCanvasTextHandler(_handlePastedText);
  }

  Future<void> _handleImportedPhotos(List<Photo> photos) async {
    if (!mounted) return;
    final accepted = widget.onImportedPhotos == null
        ? photos
        : await widget.onImportedPhotos!(photos);
    if (!mounted) return;
    _addPhotosToCollage(accepted);
  }

  Future<void> _handlePastedText(String text) async {
    if (!mounted || text.trim().isEmpty) return;
    final viewport = _viewportSize();
    final center = _screenToCanvas(viewport.center(Offset.zero));
    const width = 92.0;
    const fontSize = 8.0;
    setState(() {
      _maxZIndex++;
      _controller.maxZIndex = _maxZIndex;
      _textItems.add(
        CollageTextItem(
          id: const Uuid().v4(),
          text: text,
          offsetX: center.dx - width / 2,
          offsetY: center.dy - fontSize,
          width: width,
          fontSize: fontSize,
          colorValue: Colors.white.toARGB32(),
          opacity: 1.0,
          fontFamily: 'Arial',
          bold: false,
          italic: false,
          textAlign: CollageTextItem.alignCenter,
          zIndex: _maxZIndex,
        ),
      );
    });
  }

  Future<void> _onGenerateCollage() async {
    _controller.clearEditing();
    _drawingMode = false;
    final activeText = _activeTextItem;
    if (activeText != null && activeText.text.trim().isEmpty) {
      _textItems.removeWhere((item) => item.id == activeText.id);
    }
    _clearActiveTextItem();
    setState(() {});
    await CollageSaveHelper.saveCollage(
      _collageKey,
      context,
      cropRect: _currentViewZoneCropRect(),
    );
  }

  void _toggleDrawingMode() {
    setState(() {
      final next = !_drawingMode;
      _drawingMode = next;
      _activeDrawingStrokeId = null;
      _drawingSelectMode = false;
      _drawingSelectionRect = null;
      _drawingSelectionStart = null;
      _drawingSelectionLastPoint = null;
      _movingDrawingSelection = false;
      _selectedDrawingStrokeIds.clear();
      _clearActiveTextItem();
      if (next) {
        _controller.clearEditing();
        _draggingIndex = null;
        _deleteHover = false;
        _isItemScaleGestureActive = false;
        _instaSelectionMode = false;
      }
    });
  }

  Offset _clampCanvasPoint(Offset point) {
    final size = _currentCanvasSize();
    return Offset(
      point.dx.clamp(0.0, size.width).toDouble(),
      point.dy.clamp(0.0, size.height).toDouble(),
    );
  }

  void _startDrawingGesture(DragStartDetails details) {
    if (!_drawingMode) return;
    if (_drawingSelectMode) {
      _startDrawingSelection(details);
    } else {
      _startDrawingStroke(details);
    }
  }

  void _updateDrawingGesture(DragUpdateDetails details) {
    if (!_drawingMode) return;
    if (_drawingSelectMode) {
      _updateDrawingSelection(details);
    } else {
      _updateDrawingStroke(details);
    }
  }

  void _endDrawingGesture() {
    if (!_drawingMode) return;
    if (_drawingSelectMode) {
      _endDrawingSelection();
    } else {
      _endDrawingStroke();
    }
  }

  void _startDrawingStroke(DragStartDetails details) {
    final point = _clampCanvasPoint(details.localPosition);
    final tool =
        _drawingEraser ? CollageDrawingStroke.toolPencil : _drawingTool;
    final pointValues = CollageDrawingStroke.usesVariableWidth(tool)
        ? <double>[point.dx, point.dy, _drawingWidth]
        : <double>[point.dx, point.dy];
    setState(() {
      _maxZIndex++;
      _controller.maxZIndex = _maxZIndex;
      final id = const Uuid().v4();
      _activeDrawingStrokeId = id;
      _drawingStrokes.add(
        CollageDrawingStroke(
          id: id,
          pointValues: pointValues,
          colorValue: _drawingColor.toARGB32(),
          width: _drawingWidth,
          opacity: _drawingOpacity,
          isEraser: _drawingEraser,
          zIndex: _maxZIndex,
          tool: tool,
        ),
      );
    });
  }

  void _updateDrawingStroke(DragUpdateDetails details) {
    if (!_drawingMode) return;
    final id = _activeDrawingStrokeId;
    if (id == null) return;
    final index = _drawingStrokes.indexWhere((stroke) => stroke.id == id);
    if (index == -1) return;

    final point = _clampCanvasPoint(details.localPosition);
    final stroke = _drawingStrokes[index];
    final previous = _lastDrawingPoint(stroke);
    if (previous != null && (point - previous).distance < 1.5) return;

    setState(() {
      if (CollageDrawingStroke.usesVariableWidth(stroke.tool) &&
          !stroke.isEraser) {
        final dynamicWidth = _brushWidthForDelta(
          point - (previous ?? point),
          stroke.width,
        );
        _appendVariableDrawingPoint(stroke, point, dynamicWidth);
      } else {
        _appendDrawingPoint(stroke, point);
      }
    });
  }

  void _endDrawingStroke() {
    final id = _activeDrawingStrokeId;
    if (id == null) return;
    setState(() {
      final index = _drawingStrokes.indexWhere((stroke) => stroke.id == id);
      final stroke = index == -1 ? null : _drawingStrokes[index];
      if (stroke != null && _strokePointCount(stroke) < 2) {
        _drawingStrokes.removeAt(index);
      } else if (stroke != null) {
        _smoothFinishedDrawingStroke(stroke);
        _drawingUndoStack.add(_DrawingUndoEntry.addStroke(stroke.id));
      }
      _activeDrawingStrokeId = null;
    });
  }

  Offset? _lastDrawingPoint(CollageDrawingStroke stroke) {
    final values = stroke.pointValues;
    if (CollageDrawingStroke.usesVariableWidth(stroke.tool) &&
        !stroke.isEraser) {
      if (values.length < 3) return null;
      return Offset(values[values.length - 3], values[values.length - 2]);
    }
    if (values.length < 2) return null;
    return Offset(values[values.length - 2], values.last);
  }

  int _strokePointCount(CollageDrawingStroke stroke) {
    final step =
        CollageDrawingStroke.usesVariableWidth(stroke.tool) && !stroke.isEraser
            ? 3
            : 2;
    return stroke.pointValues.length ~/ step;
  }

  double _brushWidthForDelta(Offset delta, double baseWidth) {
    final speed = delta.distance;
    final t = (speed / 8.0).clamp(0.0, 1.0);
    final eased = math.sqrt(t);
    final slowWidth = baseWidth * 1.55;
    final fastWidth = baseWidth * 0.28;
    return slowWidth + (fastWidth - slowWidth) * eased;
  }

  void _appendDrawingPoint(CollageDrawingStroke stroke, Offset point) {
    final previous = _lastDrawingPoint(stroke);
    if (previous == null) {
      stroke.pointValues.addAll(<double>[point.dx, point.dy]);
      return;
    }

    final distance = (point - previous).distance;
    final steps = math.max(1, (distance / 2.5).ceil());
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final p = Offset.lerp(previous, point, t)!;
      stroke.pointValues.addAll(<double>[p.dx, p.dy]);
    }
  }

  void _appendVariableDrawingPoint(
    CollageDrawingStroke stroke,
    Offset point,
    double width,
  ) {
    final previous = _lastDrawingPoint(stroke);
    final previousWidth = _lastDrawingWidth(stroke);
    if (previous == null || previousWidth == null) {
      stroke.pointValues.addAll(<double>[point.dx, point.dy, width]);
      return;
    }

    final distance = (point - previous).distance;
    final steps = math.max(1, (distance / 2.0).ceil());
    for (var i = 1; i <= steps; i++) {
      final t = i / steps;
      final p = Offset.lerp(previous, point, t)!;
      final w = previousWidth + (width - previousWidth) * t;
      stroke.pointValues.addAll(<double>[p.dx, p.dy, w]);
    }
  }

  double? _lastDrawingWidth(CollageDrawingStroke stroke) {
    if (!CollageDrawingStroke.usesVariableWidth(stroke.tool) ||
        stroke.isEraser) {
      return null;
    }
    final values = stroke.pointValues;
    if (values.length < 3) return null;
    return values.last;
  }

  void _smoothFinishedDrawingStroke(CollageDrawingStroke stroke) {
    if (_strokePointCount(stroke) < 4) return;
    if (CollageDrawingStroke.usesVariableWidth(stroke.tool) &&
        !stroke.isEraser) {
      stroke.pointValues = _smoothVariablePointValues(stroke.pointValues);
    } else {
      stroke.pointValues = _smoothPointValues(stroke.pointValues);
    }
  }

  List<double> _smoothPointValues(List<double> values) {
    var points = <Offset>[];
    for (var i = 0; i + 1 < values.length; i += 2) {
      points.add(Offset(values[i], values[i + 1]));
    }
    points = _smoothOffsets(points);
    return [
      for (final point in points) ...[point.dx, point.dy],
    ];
  }

  List<double> _smoothVariablePointValues(List<double> values) {
    var points = <_DrawingBrushPoint>[];
    for (var i = 0; i + 2 < values.length; i += 3) {
      points.add(_DrawingBrushPoint(
        Offset(values[i], values[i + 1]),
        values[i + 2],
      ));
    }
    for (var pass = 0; pass < 2; pass++) {
      if (points.length < 3) break;
      final next = <_DrawingBrushPoint>[];
      next.add(points.first);
      for (var i = 0; i < points.length - 1; i++) {
        final a = points[i];
        final b = points[i + 1];
        next.add(_DrawingBrushPoint(
          a.offset * 0.75 + b.offset * 0.25,
          a.width * 0.75 + b.width * 0.25,
        ));
        next.add(_DrawingBrushPoint(
          a.offset * 0.25 + b.offset * 0.75,
          a.width * 0.25 + b.width * 0.75,
        ));
      }
      next.add(points.last);
      points = next;
    }
    return [
      for (final point in points) ...[
        point.offset.dx,
        point.offset.dy,
        point.width,
      ],
    ];
  }

  List<Offset> _smoothOffsets(List<Offset> points) {
    for (var pass = 0; pass < 2; pass++) {
      if (points.length < 3) break;
      final next = <Offset>[];
      next.add(points.first);
      for (var i = 0; i < points.length - 1; i++) {
        final a = points[i];
        final b = points[i + 1];
        next.add(a * 0.75 + b * 0.25);
        next.add(a * 0.25 + b * 0.75);
      }
      next.add(points.last);
      points = next;
    }
    return points;
  }

  void _startDrawingSelection(DragStartDetails details) {
    final point = _clampCanvasPoint(details.localPosition);
    final existing = _drawingSelectionRect;
    final additive = HardwareKeyboard.instance.isShiftPressed;
    final canMove = existing != null &&
        existing.contains(point) &&
        _selectedDrawingStrokeIds.isNotEmpty;
    setState(() {
      _activeDrawingStrokeId = null;
      _movingDrawingSelection = canMove;
      _drawingSelectionLastPoint = point;
      _drawingSelectionMoved = false;
      _deleteHover = false;
      _drawingMoveStartPointValues = canMove
          ? {
              for (final stroke in _drawingStrokes)
                if (_selectedDrawingStrokeIds.contains(stroke.id))
                  stroke.id: List<double>.of(stroke.pointValues),
            }
          : <String, List<double>>{};
      if (!canMove) {
        _drawingSelectionStart = point;
        _drawingSelectionRect = Rect.fromPoints(point, point);
        _baseSelectedDrawingStrokeIds
          ..clear()
          ..addAll(additive ? _selectedDrawingStrokeIds : const <String>{});
        if (!additive) {
          _selectedDrawingStrokeIds.clear();
        }
      }
    });
    if (canMove) {
      _scheduleDeleteRectUpdate();
    }
  }

  void _updateDrawingSelection(DragUpdateDetails details) {
    final point = _clampCanvasPoint(details.localPosition);
    setState(() {
      if (_movingDrawingSelection) {
        final last = _drawingSelectionLastPoint;
        if (last == null) {
          _drawingSelectionLastPoint = point;
          return;
        }
        final wasHover = _deleteHover;
        _deleteHover = _deleteRect.contains(details.globalPosition);
        if (_deleteHover && !wasHover) {
          vibrate(5);
        }
        final delta = point - last;
        if (delta == Offset.zero) return;
        _translateSelectedDrawingStrokes(delta);
        _drawingSelectionRect = _drawingSelectionRect?.shift(delta);
        _drawingSelectionLastPoint = point;
        _drawingSelectionMoved = true;
        return;
      }

      final start = _drawingSelectionStart;
      if (start == null) return;
      final rect = Rect.fromPoints(start, point);
      _drawingSelectionRect = rect;
      final hits = _drawingStrokes
          .where((stroke) => _strokeIntersectsRect(stroke, rect))
          .map((stroke) => stroke.id);
      _selectedDrawingStrokeIds
        ..clear()
        ..addAll(_baseSelectedDrawingStrokeIds)
        ..addAll(hits);
    });
  }

  void _endDrawingSelection() {
    setState(() {
      if (_movingDrawingSelection &&
          _deleteHover &&
          _selectedDrawingStrokeIds.isNotEmpty) {
        final removed = _drawingStrokes
            .where((stroke) => _selectedDrawingStrokeIds.contains(stroke.id))
            .map(_cloneDrawingStroke)
            .toList(growable: false);
        if (removed.isNotEmpty) {
          _drawingUndoStack.add(_DrawingUndoEntry.restoreStrokes(removed));
        }
        _drawingStrokes.removeWhere(
          (stroke) => _selectedDrawingStrokeIds.contains(stroke.id),
        );
        _deleteHover = false;
        _clearDrawingSelectionFields();
        return;
      }
      if (_movingDrawingSelection &&
          _drawingSelectionMoved &&
          _drawingMoveStartPointValues.isNotEmpty) {
        _drawingUndoStack.add(
          _DrawingUndoEntry.moveStrokes(_drawingMoveStartPointValues),
        );
      }
      _drawingSelectionStart = null;
      _drawingSelectionLastPoint = null;
      _movingDrawingSelection = false;
      _drawingSelectionMoved = false;
      _drawingMoveStartPointValues = <String, List<double>>{};
      final rect = _drawingSelectionRect;
      if (_selectedDrawingStrokeIds.isNotEmpty) {
        _drawingSelectionRect = _selectedDrawingStrokesBounds();
      } else if (rect != null && (rect.width < 2 || rect.height < 2)) {
        _drawingSelectionRect = null;
      }
      _baseSelectedDrawingStrokeIds.clear();
    });
  }

  void _translateSelectedDrawingStrokes(Offset delta) {
    if (_selectedDrawingStrokeIds.isEmpty) return;
    for (final stroke in _drawingStrokes) {
      if (!_selectedDrawingStrokeIds.contains(stroke.id)) continue;
      final step = CollageDrawingStroke.usesVariableWidth(stroke.tool) &&
              !stroke.isEraser
          ? 3
          : 2;
      for (var i = 0; i + 1 < stroke.pointValues.length; i += step) {
        stroke.pointValues[i] += delta.dx;
        stroke.pointValues[i + 1] += delta.dy;
      }
    }
  }

  void _clearDrawingSelection() {
    setState(() {
      _clearDrawingSelectionFields();
    });
  }

  void _deleteSelectedDrawingStrokes() {
    if (_selectedDrawingStrokeIds.isEmpty) return;
    setState(() {
      final removed = _drawingStrokes
          .where((stroke) => _selectedDrawingStrokeIds.contains(stroke.id))
          .map(_cloneDrawingStroke)
          .toList(growable: false);
      if (removed.isNotEmpty) {
        _drawingUndoStack.add(_DrawingUndoEntry.restoreStrokes(removed));
      }
      _drawingStrokes.removeWhere(
          (stroke) => _selectedDrawingStrokeIds.contains(stroke.id));
      _clearDrawingSelectionFields();
    });
  }

  void _clearDrawingSelectionFields() {
    _drawingSelectionRect = null;
    _drawingSelectionStart = null;
    _drawingSelectionLastPoint = null;
    _movingDrawingSelection = false;
    _drawingSelectionMoved = false;
    _drawingMoveStartPointValues = <String, List<double>>{};
    _selectedDrawingStrokeIds.clear();
    _baseSelectedDrawingStrokeIds.clear();
  }

  bool _strokeIntersectsRect(CollageDrawingStroke stroke, Rect rect) {
    final normalized = _normalizeRect(rect);
    if (normalized.isEmpty) return false;
    final bounds = _strokeBounds(stroke);
    if (bounds == null) return false;
    final hitRect = normalized.inflate(math.max(1.0, stroke.width * 0.5));
    if (!bounds.overlaps(hitRect) && !hitRect.overlaps(bounds)) return false;

    final points = _drawingStrokePoints(stroke);
    if (points.any(hitRect.contains)) return true;
    for (var i = 0; i < points.length - 1; i++) {
      if (_segmentIntersectsRect(points[i], points[i + 1], hitRect)) {
        return true;
      }
    }
    return false;
  }

  Rect _normalizeRect(Rect rect) {
    return Rect.fromLTRB(
      math.min(rect.left, rect.right),
      math.min(rect.top, rect.bottom),
      math.max(rect.left, rect.right),
      math.max(rect.top, rect.bottom),
    );
  }

  bool _segmentIntersectsRect(Offset a, Offset b, Rect rect) {
    if (rect.contains(a) || rect.contains(b)) return true;
    return _segmentsIntersect(a, b, rect.topLeft, rect.topRight) ||
        _segmentsIntersect(a, b, rect.topRight, rect.bottomRight) ||
        _segmentsIntersect(a, b, rect.bottomRight, rect.bottomLeft) ||
        _segmentsIntersect(a, b, rect.bottomLeft, rect.topLeft);
  }

  bool _segmentsIntersect(Offset a, Offset b, Offset c, Offset d) {
    final d1 = _cross(b - a, c - a);
    final d2 = _cross(b - a, d - a);
    final d3 = _cross(d - c, a - c);
    final d4 = _cross(d - c, b - c);
    return ((d1 >= 0 && d2 <= 0) || (d1 <= 0 && d2 >= 0)) &&
        ((d3 >= 0 && d4 <= 0) || (d3 <= 0 && d4 >= 0));
  }

  double _cross(Offset a, Offset b) {
    return a.dx * b.dy - a.dy * b.dx;
  }

  Rect? _selectedDrawingStrokesBounds() {
    Rect? result;
    for (final stroke in _drawingStrokes) {
      if (!_selectedDrawingStrokeIds.contains(stroke.id)) continue;
      final bounds = _strokeBounds(stroke);
      if (bounds == null) continue;
      result = result == null ? bounds : result.expandToInclude(bounds);
    }
    return result;
  }

  Rect? _strokeBounds(CollageDrawingStroke stroke) {
    final points = _drawingStrokePoints(stroke);
    if (points.isEmpty) return null;
    var left = points.first.dx;
    var right = points.first.dx;
    var top = points.first.dy;
    var bottom = points.first.dy;
    for (final point in points.skip(1)) {
      left = math.min(left, point.dx);
      right = math.max(right, point.dx);
      top = math.min(top, point.dy);
      bottom = math.max(bottom, point.dy);
    }
    return Rect.fromLTRB(left, top, right, bottom)
        .inflate(math.max(4.0, stroke.width));
  }

  List<Offset> _drawingStrokePoints(CollageDrawingStroke stroke) {
    final values = stroke.pointValues;
    final step =
        CollageDrawingStroke.usesVariableWidth(stroke.tool) && !stroke.isEraser
            ? 3
            : 2;
    final points = <Offset>[];
    for (var i = 0; i + 1 < values.length; i += step) {
      points.add(Offset(values[i], values[i + 1]));
    }
    return points;
  }

  CollageDrawingStroke _cloneDrawingStroke(CollageDrawingStroke stroke) {
    return CollageDrawingStroke(
      id: stroke.id,
      pointValues: List<double>.of(stroke.pointValues),
      colorValue: stroke.colorValue,
      width: stroke.width,
      opacity: stroke.opacity,
      isEraser: stroke.isEraser,
      zIndex: stroke.zIndex,
      tool: stroke.tool,
    );
  }

  void _undoDrawingAction() {
    if (_drawingUndoStack.isEmpty) return;
    setState(() {
      _activeDrawingStrokeId = null;
      _clearDrawingSelectionFields();
      final entry = _drawingUndoStack.removeLast();
      switch (entry.type) {
        case _DrawingUndoType.addStroke:
          _drawingStrokes.removeWhere((stroke) => stroke.id == entry.strokeId);
        case _DrawingUndoType.moveStrokes:
          for (final item in entry.pointValuesByStrokeId.entries) {
            final index =
                _drawingStrokes.indexWhere((stroke) => stroke.id == item.key);
            if (index == -1) continue;
            _drawingStrokes[index].pointValues = List<double>.of(item.value);
          }
        case _DrawingUndoType.restoreStrokes:
          _drawingStrokes.addAll(
            entry.strokes.map(_cloneDrawingStroke),
          );
      }
    });
  }

  void _clearDrawingStrokes() {
    if (_drawingStrokes.isEmpty) return;
    setState(() {
      _activeDrawingStrokeId = null;
      _clearDrawingSelectionFields();
      _drawingUndoStack.add(
        _DrawingUndoEntry.restoreStrokes(
          _drawingStrokes.map(_cloneDrawingStroke).toList(growable: false),
        ),
      );
      _drawingStrokes.clear();
    });
  }

  void _finishDrawingMode() {
    setState(() {
      _drawingMode = false;
      _activeDrawingStrokeId = null;
      _clearDrawingSelectionFields();
    });
  }

  CollageTextItem? get _activeTextItem {
    final id = _activeTextItemId;
    if (id == null) return null;
    for (final item in _textItems) {
      if (item.id == id) return item;
    }
    return null;
  }

  void _clearActiveTextItem() {
    _activeTextItemId = null;
    _textEditingController.clear();
    _textFocusNode.unfocus();
  }

  void _activateTextItem(CollageTextItem item, {bool requestFocus = true}) {
    _activeTextItemId = item.id;
    _textEditingController.value = TextEditingValue(
      text: item.text,
      selection: TextSelection.collapsed(offset: item.text.length),
    );
    _drawingMode = false;
    _activeDrawingStrokeId = null;
    _clearDrawingSelectionFields();
    _controller.clearEditing();
    _activeItemIndex = null;
    if (requestFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _activeTextItemId != item.id) return;
        _textFocusNode.requestFocus();
      });
    }
  }

  void _selectTextItem(CollageTextItem item, {bool requestFocus = true}) {
    setState(() {
      _activateTextItem(item, requestFocus: requestFocus);
      _maxZIndex++;
      item.zIndex = _maxZIndex;
      _controller.maxZIndex = _maxZIndex;
    });
  }

  void _addTextItem() {
    final viewport = _viewportSize();
    final center = _screenToCanvas(viewport.center(Offset.zero));
    const width = 92.0;
    const fontSize = 8.0;

    setState(() {
      final active = _activeTextItem;
      if (active != null && active.text.trim().isEmpty) {
        _textItems.removeWhere((item) => item.id == active.id);
      }
      _maxZIndex++;
      _controller.maxZIndex = _maxZIndex;
      _ignoreNextCanvasTap = true;
      final item = CollageTextItem(
        id: const Uuid().v4(),
        text: '',
        offsetX: center.dx - width / 2,
        offsetY: center.dy - fontSize,
        width: width,
        fontSize: fontSize,
        colorValue: Colors.white.toARGB32(),
        opacity: 1.0,
        fontFamily: 'Arial',
        bold: false,
        italic: false,
        textAlign: CollageTextItem.alignCenter,
        zIndex: _maxZIndex,
      );
      _textItems.add(item);
      _activateTextItem(item);
    });
  }

  void _finishTextEditing() {
    setState(() {
      final active = _activeTextItem;
      if (active != null && active.text.trim().isEmpty) {
        _textItems.removeWhere((item) => item.id == active.id);
      }
      _draggingTextItemId = null;
      _deleteHover = false;
      _clearActiveTextItem();
    });
  }

  void _deleteActiveTextItem() {
    final id = _activeTextItemId;
    if (id == null) return;
    setState(() {
      _textItems.removeWhere((item) => item.id == id);
      _draggingTextItemId = null;
      _deleteHover = false;
      _clearActiveTextItem();
    });
  }

  void _updateActiveTextItem(void Function(CollageTextItem item) update) {
    final item = _activeTextItem;
    if (item == null) return;
    setState(() => update(item));
  }

  void _dragTextItem(
    CollageTextItem item,
    Offset delta, {
    Offset? globalPosition,
  }) {
    setState(() {
      item.offsetX += delta.dx;
      item.offsetY += delta.dy;
      _clampTextItemOffset(item);
      if (globalPosition != null) {
        final wasHover = _deleteHover;
        _deleteHover = _deleteRect.contains(globalPosition);
        if (_deleteHover && !wasHover) {
          vibrate(5);
        }
      }
    });
  }

  void _resizeTextItemFromLeft(CollageTextItem item, double deltaX) {
    setState(() {
      const minWidth = 46.0;
      const maxWidth = 220.0;
      final oldRight = item.offsetX + item.width;
      final nextWidth = (item.width - deltaX).clamp(minWidth, maxWidth);
      item.width = nextWidth.toDouble();
      item.offsetX = oldRight - item.width;
      _clampTextItemOffset(item);
    });
  }

  void _resizeTextItemFromRight(CollageTextItem item, double deltaX) {
    setState(() {
      const minWidth = 46.0;
      const maxWidth = 220.0;
      item.width = (item.width + deltaX).clamp(minWidth, maxWidth).toDouble();
      _clampTextItemOffset(item);
    });
  }

  void _scheduleTextResizeOverlayRefresh() {
    if (_textOverlayRefreshScheduled) return;
    _textOverlayRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _textOverlayRefreshScheduled = false;
      if (!mounted || _activeTextItemId == null) return;
      setState(() {});
    });
  }

  void _endTextDrag(CollageTextItem item) {
    setState(() {
      if (_deleteHover && _draggingTextItemId == item.id) {
        _textItems.removeWhere((textItem) => textItem.id == item.id);
        if (_activeTextItemId == item.id) {
          _clearActiveTextItem();
        }
      }
      _draggingTextItemId = null;
      _deleteHover = false;
    });
  }

  void _clampTextItemOffset(CollageTextItem item) {
    final canvas = _currentCanvasSize();
    const padding = 24.0;
    final minX = padding;
    final maxX = math.max(minX, canvas.width - item.width - padding);
    final minY = padding;
    final maxY = math.max(minY, canvas.height - item.fontSize - padding);
    item.offsetX = item.offsetX.clamp(minX, maxX).toDouble();
    item.offsetY = item.offsetY.clamp(minY, maxY).toDouble();
  }

  TextAlign _textAlignForItem(CollageTextItem item) {
    switch (item.textAlign) {
      case CollageTextItem.alignLeft:
        return TextAlign.left;
      case CollageTextItem.alignRight:
        return TextAlign.right;
      case CollageTextItem.alignCenter:
      default:
        return TextAlign.center;
    }
  }

  String? _fontFamilyForItem(CollageTextItem item) {
    switch (item.fontFamily) {
      case 'system':
        return null;
      case 'serif':
        return 'Times New Roman';
      case 'monospace':
        return 'Courier New';
      default:
        return item.fontFamily;
    }
  }

  TextStyle _textStyleForItem(CollageTextItem item) {
    return TextStyle(
      color: Color(item.colorValue).withValues(
        alpha: item.opacity.clamp(0.0, 1.0),
      ),
      fontSize: item.fontSize,
      fontFamily: _fontFamilyForItem(item),
      fontWeight: item.bold ? FontWeight.w700 : FontWeight.w400,
      fontStyle: item.italic ? FontStyle.italic : FontStyle.normal,
      height: 1.08,
      decoration: TextDecoration.none,
    );
  }

  int _instaCarouselSliceCount(Rect rect) {
    if (rect.width <= 0 || rect.height <= 0) return 1;
    const targetSliceAspect = 4 / 5;
    final raw = rect.width / (rect.height * targetSliceAspect);
    return raw.ceil().clamp(1, 20);
  }

  Rect _normalizedCanvasSelectionRect(Offset a, Offset b) {
    final canvas = Offset.zero & _currentCanvasSize();
    final rect = Rect.fromPoints(a, b).intersect(canvas);
    if (rect.width < 1 || rect.height < 1) return Rect.zero;
    return rect;
  }

  Rect _moveCanvasRectWithinCanvas(Rect rect, Offset delta) {
    final canvas = Offset.zero & _currentCanvasSize();
    var moved = rect.shift(delta);

    var dx = 0.0;
    var dy = 0.0;
    if (moved.left < canvas.left) {
      dx = canvas.left - moved.left;
    } else if (moved.right > canvas.right) {
      dx = canvas.right - moved.right;
    }
    if (moved.top < canvas.top) {
      dy = canvas.top - moved.top;
    } else if (moved.bottom > canvas.bottom) {
      dy = canvas.bottom - moved.bottom;
    }

    moved = moved.shift(Offset(dx, dy));
    return moved.intersect(canvas);
  }

  Rect _resizeCanvasRectWithinCanvas(Rect rect, Offset bottomRight) {
    final canvas = Offset.zero & _currentCanvasSize();
    const minSize = 24.0;
    final clamped = Offset(
      bottomRight.dx.clamp(rect.left + minSize, canvas.right).toDouble(),
      bottomRight.dy.clamp(rect.top + minSize, canvas.bottom).toDouble(),
    );
    return Rect.fromLTRB(rect.left, rect.top, clamped.dx, clamped.dy);
  }

  Rect _instaCarouselExportRect(Rect rect) {
    if (rect.isEmpty) return rect;
    final canvas = Offset.zero & _currentCanvasSize();
    return rect.intersect(canvas);
  }

  Rect _canvasRectToScreen(Rect rect) {
    final topLeft = _canvasToScreen(rect.topLeft);
    final bottomRight = _canvasToScreen(rect.bottomRight);
    return Rect.fromPoints(topLeft, bottomRight);
  }

  void _toggleInstaSelectionMode() {
    setState(() {
      _instaSelectionMode = !_instaSelectionMode;
      _isDraggingInstaSelection = false;
      _isMovingInstaSelection = false;
      _isResizingInstaSelection = false;
      _instaSelectionStartCanvas = null;
      _instaSelectionDragStartRect = null;
      if (!_instaSelectionMode) {
        _instaSelectionRect = null;
      }
    });
  }

  Future<void> _saveInstaCarouselSelection() async {
    if (_isSavingInstaCarousel) return;
    final rect = _instaSelectionRect;
    if (rect == null || rect.isEmpty) return;

    _controller.clearEditing();
    setState(() {
      _isSavingInstaCarousel = true;
    });

    try {
      final exportRect = _instaCarouselExportRect(rect);
      await CollageSaveHelper.saveCollageCarouselSlices(
        _collageKey,
        context,
        cropRect: exportRect,
        sliceCount: _instaCarouselSliceCount(exportRect),
        backgroundColor: _backgroundColor,
      );

      if (!mounted) return;
      setState(() {
        _instaSelectionMode = false;
        _isDraggingInstaSelection = false;
        _isMovingInstaSelection = false;
        _isResizingInstaSelection = false;
        _instaSelectionStartCanvas = null;
        _instaSelectionDragStartRect = null;
        _instaSelectionRect = null;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isSavingInstaCarousel = false;
        });
      }
    }
  }

  Widget _buildInstaSelectionOverlay() {
    final rect = _instaSelectionRect;
    final screenRect =
        rect == null || rect.isEmpty ? Rect.zero : _canvasRectToScreen(rect);
    final sliceCount = rect == null ? 1 : _instaCarouselSliceCount(rect);
    final viewport = _viewportSize();
    final media = MediaQuery.of(context);
    final isMobile = isMobilePlatform;
    final isLandscape = media.size.width > media.size.height;
    final bottomControlsReserve =
        isMobile ? media.padding.bottom + (isLandscape ? 88.0 : 158.0) : 56.0;
    final maxButtonTop =
        math.max(12.0, viewport.height - bottomControlsReserve);
    final buttonLeft = screenRect.isEmpty
        ? 16.0
        : screenRect.left
            .clamp(12.0, math.max(12.0, viewport.width - 260))
            .toDouble();
    final buttonTop = screenRect.isEmpty
        ? 16.0
        : (screenRect.bottom + 10).clamp(12.0, maxButtonTop).toDouble();

    return Positioned.fill(
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _InstaCarouselSelectionPainter(
                screenRect: screenRect,
                sliceCount: sliceCount,
              ),
            ),
          ),
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onPanStart: (details) {
                if (_isSavingInstaCarousel) return;
                _exitEditingMode();
                final canvasPoint = _screenToCanvas(details.localPosition);
                final currentRect = _instaSelectionRect;
                final handleRect = screenRect.isEmpty
                    ? Rect.zero
                    : Rect.fromLTRB(
                        screenRect.right - 56,
                        screenRect.bottom - 56,
                        screenRect.right + 24,
                        screenRect.bottom + 24,
                      );
                final shouldResize = currentRect != null &&
                    !currentRect.isEmpty &&
                    handleRect.contains(details.localPosition);
                final shouldMove = currentRect != null &&
                    !currentRect.isEmpty &&
                    !shouldResize &&
                    currentRect.contains(canvasPoint);
                setState(() {
                  _isDraggingInstaSelection = true;
                  _isMovingInstaSelection = shouldMove;
                  _isResizingInstaSelection = shouldResize;
                  _instaSelectionStartCanvas = canvasPoint;
                  _instaSelectionDragStartRect = currentRect;
                  if (!shouldMove && !shouldResize) {
                    _instaSelectionRect = Rect.zero;
                  }
                });
              },
              onPanUpdate: (details) {
                final start = _instaSelectionStartCanvas;
                if (start == null) return;
                final current = _screenToCanvas(details.localPosition);
                setState(() {
                  if (_isMovingInstaSelection &&
                      _instaSelectionDragStartRect != null) {
                    _instaSelectionRect = _moveCanvasRectWithinCanvas(
                      _instaSelectionDragStartRect!,
                      current - start,
                    );
                  } else if (_isResizingInstaSelection &&
                      _instaSelectionDragStartRect != null) {
                    _instaSelectionRect = _resizeCanvasRectWithinCanvas(
                      _instaSelectionDragStartRect!,
                      current,
                    );
                  } else {
                    _instaSelectionRect =
                        _normalizedCanvasSelectionRect(start, current);
                  }
                });
              },
              onPanEnd: (_) {
                setState(() {
                  _isDraggingInstaSelection = false;
                  _isMovingInstaSelection = false;
                  _isResizingInstaSelection = false;
                  _instaSelectionStartCanvas = null;
                  _instaSelectionDragStartRect = null;
                });
              },
              onPanCancel: () {
                setState(() {
                  _isDraggingInstaSelection = false;
                  _isMovingInstaSelection = false;
                  _isResizingInstaSelection = false;
                  _instaSelectionStartCanvas = null;
                  _instaSelectionDragStartRect = null;
                });
              },
              onSecondaryTap: _toggleInstaSelectionMode,
            ),
          ),
          if (rect != null && !rect.isEmpty && !_isDraggingInstaSelection)
            Positioned(
              left: buttonLeft,
              top: buttonTop,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton.icon(
                        onPressed: _isSavingInstaCarousel
                            ? null
                            : _saveInstaCarouselSelection,
                        icon: _isSavingInstaCarousel
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.view_carousel_outlined),
                        label: Text(
                          _isSavingInstaCarousel
                              ? 'Saving...'
                              : 'Save carousel ($sliceCount)',
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white70,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Cancel selection',
                        onPressed: _isSavingInstaCarousel
                            ? null
                            : _toggleInstaSelectionMode,
                        icon: const Icon(Icons.close, color: Colors.white70),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_isSavingInstaCarousel)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.18),
                  child: const Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0xCC111111),
                        borderRadius: BorderRadius.all(Radius.circular(16)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 14,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(width: 12),
                            Text(
                              'Saving carousel...',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<String?> _showSaveTitleDialog(String initialTitle) async {
    final titleController = TextEditingController(text: initialTitle);
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Save Collage'),
          content: TextField(
            controller: titleController,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => Navigator.of(ctx).pop(titleController.text),
            decoration: const InputDecoration(hintText: 'Collage Title'),
          ),
          actions: [
            TextButton(
              child: const Text('Cancel'),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
            TextButton(
              child: const Text('Save'),
              onPressed: () => Navigator.of(ctx).pop(titleController.text),
            ),
          ],
        ),
      );
    } finally {
      titleController.dispose();
    }
  }

  Future<void> _saveCollageToDb({required bool forceAskTitle}) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final collageBloc = context.read<CollageBloc>();
    final existing = _currentCollage;
    final now = DateTime.now();
    final defaultTitle =
        "My_collage_${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
    final initialTitle = (existing?.title.trim().isNotEmpty ?? false)
        ? existing!.title
        : defaultTitle;

    String? title;
    bool saveAsNew = false;

    if (forceAskTitle || existing == null) {
      final enteredTitle = await _showSaveTitleDialog(initialTitle);
      title = enteredTitle?.trim();
      if (title == null || title.isEmpty) return;
      final existingTitle = existing?.title.trim();
      saveAsNew = existing == null || title != existingTitle;
    } else {
      title = existing.title;
      saveAsNew = false;
    }

    // Перед сохранением выключаем edit mode
    _controller.clearEditing();
    _drawingMode = false;
    final activeText = _activeTextItem;
    if (activeText != null && activeText.text.trim().isEmpty) {
      _textItems.removeWhere((item) => item.id == activeText.id);
    }
    _clearActiveTextItem();
    setState(() {});

    final savedCollage = await _persist.saveToDb(
      collageBloc: collageBloc,
      boundaryKey: _collageKey,
      existing: saveAsNew ? null : existing,
      titleForNew: title,
      backgroundColorValue: _backgroundColor.value,
      backgroundTextureId: _backgroundTextureId,
      backgroundTextureOpacity: _backgroundTextureOpacity,
      items: _items,
      videoStates: _videoStates,
      isPrivate: _isPrivate,
      canvasOffsetX:
          TransformMath.getTranslation(_transformationController.value).dx,
      canvasOffsetY:
          TransformMath.getTranslation(_transformationController.value).dy,
      canvasScale: TransformMath.getScale(_transformationController.value),
      viewZones: _viewZones,
      previewCropRect: _currentViewZoneCropRect(),
      drawingStrokes: _drawingStrokes,
      textItems: _textItems,
    );

    if (!mounted) return;
    setState(() {
      _currentCollage = savedCollage;
    });
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Text(
          saveAsNew ? 'Collage saved as "$title"' : 'Collage saved',
        ),
      ),
    );
  }

  Future<void> _onSaveCollageToDb() async {
    await _saveCollageToDb(forceAskTitle: false);
  }

  Future<void> _onSaveAsCollageToDb() async {
    await _saveCollageToDb(forceAskTitle: true);
  }

  // ----------------------------
  // Active photo switching (arrow keys)
  // ----------------------------

  void _switchPhotoInActiveContainer({required bool next}) {
    if (_activeItemIndex == null) return;
    if (_activeItemIndex! < 0 || _activeItemIndex! >= _items.length) return;

    final item = _items[_activeItemIndex!];
    final contextId = item.pickContextId;
    if (contextId != null && _pickContexts.containsKey(contextId)) {
      final contextFileNames = _pickContexts[contextId]!;
      if (contextFileNames.isEmpty) return;

      int curIndex = item.pickContextIndex ?? -1;
      if (curIndex < 0 || curIndex >= contextFileNames.length) {
        curIndex = contextFileNames.indexOf(item.photo.fileName);
      }
      if (curIndex < 0) return;

      int newIndex = next ? curIndex + 1 : curIndex - 1;
      newIndex = newIndex.clamp(0, contextFileNames.length - 1);

      final nextFileName = contextFileNames[newIndex];
      final nextPhoto = _photoByFileName[nextFileName];
      if (nextPhoto == null) return;

      setState(() {
        _applyPhotoSwitch(item, nextPhoto);
        item.pickContextIndex = newIndex;
      });
      return;
    }

    final currentPhoto = item.photo;
    final allIndex =
        _allPhotosLocal.indexWhere((p) => p.fileName == currentPhoto.fileName);
    if (allIndex == -1) return;

    int newIndex = next ? allIndex + 1 : allIndex - 1;
    newIndex = newIndex.clamp(0, _allPhotosLocal.length - 1);

    setState(() {
      final newPhoto = _allPhotosLocal[newIndex];
      _applyPhotoSwitch(item, newPhoto);
    });
  }

  void _applyPhotoSwitch(CollagePhotoState item, Photo newPhoto) {
    final wasVideo = item.photo.mediaType == 'video';
    final oldW = item.baseWidth * item.scale;
    final oldH = item.baseHeight * item.scale;
    final oldCenter = item.offset + Offset(oldW / 2, oldH / 2);
    if (wasVideo && newPhoto.mediaType != 'video') {
      final ui = _videoStates[item.id];
      ui?.disposeControllerIfAny();
      _videoStates.remove(item.id);
    }

    final naturalSize = _getNaturalSizeForPhoto(newPhoto);
    final naturalWidth = naturalSize.width;
    final naturalHeight = naturalSize.height;

    item.internalOffset = Offset.zero;
    item.cropRect = const Rect.fromLTWH(0, 0, 1, 1);
    item.photo = newPhoto;

    final canvasSize = _viewportSize();
    final maxScreenSide = math.min(canvasSize.width, canvasSize.height);
    final screenScale = _collageScale == 0 ? 1.0 : _collageScale;
    final maxAllowedCanvasSide = maxScreenSide / screenScale;

    final targetMaxSide = math.min(math.max(oldW, oldH), maxAllowedCanvasSide);
    final naturalMax = math.max(naturalWidth, naturalHeight);
    final scale =
        naturalMax == 0 ? 1.0 : (targetMaxSide / naturalMax).clamp(0.001, 1000);

    item.baseWidth = naturalWidth * scale;
    item.baseHeight = naturalHeight * scale;
    item.scale = 1.0;
    item.offset = oldCenter - Offset(item.baseWidth / 2, item.baseHeight / 2);
    _clampItemOffset(item);

    // Если заменили на видео — гарантируем VideoUi
    _controller.ensureVideoStateFor(item);
  }

  Size _viewportSize() {
    if (_canvasViewportSize != Size.zero) return _canvasViewportSize;
    return MediaQuery.of(context).size;
  }

  Size _currentCanvasSize() {
    final base = _viewportSize();
    if (isMobilePlatform) {
      return const Size.square(_iosCanvasSide);
    }
    return Size(
      base.width * _canvasSizeMultiplier,
      base.height * _canvasSizeMultiplier,
    );
  }

  double _containScaleForCanvas() {
    final viewport = _viewportSize();
    final canvas = _currentCanvasSize();
    if (viewport.width <= 0 ||
        viewport.height <= 0 ||
        canvas.width <= 0 ||
        canvas.height <= 0) {
      return _minCollageScale;
    }

    return math.min(
      viewport.width / canvas.width,
      viewport.height / canvas.height,
    );
  }

  Matrix4 _fitCanvasToViewportMatrix() {
    final viewport = _viewportSize();
    final canvas = _currentCanvasSize();
    if (viewport.width <= 0 ||
        viewport.height <= 0 ||
        canvas.width <= 0 ||
        canvas.height <= 0) {
      return _transformationController.value.clone();
    }

    final containScale = _containScaleForCanvas();
    final scale = math.max(containScale, _minCollageScale);
    final clamped = scale.clamp(0.001, _maxCollageScale);
    final offset = Offset(
      (viewport.width - canvas.width * clamped) / 2,
      (viewport.height - canvas.height * clamped) / 2,
    );
    return TransformMath.matrixFromOffsetScale(offset, clamped);
  }

  Offset _screenToCanvas(Offset screen) {
    final topInset = isMobilePlatform && !_isFullscreen
        ? MediaQuery.of(context).padding.top
        : 0.0;
    final inv = Matrix4.inverted(_transformationController.value);
    final v = Vector3(screen.dx, screen.dy - topInset, 0);
    final out = inv.transform3(v);
    return Offset(out.x, out.y);
  }

  Offset? _globalToCanvasPoint(Offset globalPoint) {
    final canvasBox =
        _collageKey.currentContext?.findRenderObject() as RenderBox?;
    return canvasBox?.globalToLocal(globalPoint);
  }

  Offset? _globalToViewportPoint(Offset globalPoint) {
    final viewportBox =
        _viewportStackKey.currentContext?.findRenderObject() as RenderBox?;
    return viewportBox?.globalToLocal(globalPoint);
  }

  Offset _canvasToScreen(Offset canvas) {
    final topInset = isMobilePlatform && !_isFullscreen
        ? MediaQuery.of(context).padding.top
        : 0.0;
    final v = Vector3(canvas.dx, canvas.dy, 0);
    final out = _transformationController.value.transform3(v);
    return Offset(out.x, out.y + topInset);
  }

  void _clampItemOffset(CollagePhotoState item) {
    const double padding = 24.0;
    final size = _currentCanvasSize();
    if (size.width <= 0 || size.height <= 0) return;

    final visualBounds = _itemVisualLocalBounds(item);

    final minX = padding - visualBounds.left;
    final maxX = size.width - visualBounds.right - padding;
    final minY = padding - visualBounds.top;
    final maxY = size.height - visualBounds.bottom - padding;

    double nextX;
    if (maxX < minX) {
      nextX = size.width / 2 - visualBounds.center.dx;
    } else {
      nextX = item.offset.dx.clamp(minX, maxX);
    }

    double nextY;
    if (maxY < minY) {
      nextY = size.height / 2 - visualBounds.center.dy;
    } else {
      nextY = item.offset.dy.clamp(minY, maxY);
    }

    item.offset = Offset(nextX, nextY);
  }

  void _layoutNewPhotoBatch(
    List<CollagePhotoState> items, {
    Offset? viewportCenter,
  }) {
    final viewportSize = _viewportSize();
    final topInset = isMobilePlatform && !_isFullscreen
        ? MediaQuery.of(context).padding.top
        : 0.0;
    final defaultViewport = Rect.fromLTRB(
      0,
      topInset,
      viewportSize.width,
      viewportSize.height,
    );
    final visibleViewport = viewportCenter == null
        ? defaultViewport
        : defaultViewport.shift(viewportCenter - defaultViewport.center);
    final canvasScale = TransformMath.getScale(
      _transformationController.value,
    );
    final layout = calculateAddedPhotoLayout(
      itemSizes: <Size>[
        for (final item in items) Size(item.baseWidth, item.baseHeight),
      ],
      visibleViewport: visibleViewport,
      canvasScale: canvasScale,
    );

    for (var i = 0; i < items.length && i < layout.length; i++) {
      items[i].scale = layout[i].scale;
      items[i].offset = _screenToCanvas(layout[i].screenOffset);
    }
  }

  void _layoutDroppedPhotoBatch(
    List<CollagePhotoState> items,
    Offset localDropPoint,
    List<Size> sourceDisplaySizes, {
    Offset? sourceDragAnchor,
  }) {
    final canvasScale = TransformMath.getScale(
      _transformationController.value,
    );
    final layout = calculateDroppedPhotoLayout(
      itemSizes: <Size>[
        for (final item in items) Size(item.baseWidth, item.baseHeight),
      ],
      sourceDisplaySizes: sourceDisplaySizes,
      dropPoint: localDropPoint,
      canvasScale: canvasScale,
      sourceDragAnchor: sourceDragAnchor,
    );

    for (var i = 0; i < items.length && i < layout.length; i++) {
      items[i].scale = layout[i].scale;
      items[i].offset = _screenToCanvas(layout[i].screenOffset);
      items[i].rotation = layout[i].rotation;
    }
  }

  Size _getNaturalSizeForPhoto(Photo photo) {
    const double targetShortSide = 150;

    if (photo.mediaType == 'video') {
      final vw = photo.videoWidth;
      final vh = photo.videoHeight;
      debugPrint('[Collage] video size meta: ${vw}x$vh');
      if (vw != null && vh != null && vw > 0 && vh > 0) {
        final shortSide = math.min(vw, vh);
        final scale = targetShortSide / shortSide;
        return Size(vw * scale, vh * scale);
      }
      if (photo.videoPreview != null && photo.videoPreview!.isNotEmpty) {
        final previewPath = PhotoPathHelper().getFullPath(photo.videoPreview!);
        final previewFile = File(previewPath);
        if (previewFile.existsSync()) {
          try {
            final decoded = img.decodeImage(previewFile.readAsBytesSync());
            if (decoded != null && decoded.width > 0 && decoded.height > 0) {
              debugPrint(
                '[Collage] video preview size: ${decoded.width}x${decoded.height}',
              );
              final shortSide = math.min(decoded.width, decoded.height);
              final scale = targetShortSide / shortSide;
              return Size(
                decoded.width * scale,
                decoded.height * scale,
              );
            }
          } catch (_) {
            // Corrupt or temporarily unavailable previews use the fallback.
          }
        }
      }
      debugPrint('[Collage] video size fallback to 16:9');
      return const Size(targetShortSide * 16 / 9, targetShortSide);
    }

    final fullPath = _resolvePhotoPath(photo);
    final file = File(fullPath);
    if (file.existsSync()) {
      try {
        final decoded = img.decodeImage(file.readAsBytesSync());
        if (decoded != null && decoded.width > 0) {
          final height = decoded.height * (targetShortSide / decoded.width);
          return Size(targetShortSide, height);
        }
      } catch (_) {
        // Keep the editor usable while the source file is invalid/unavailable.
      }
    }

    return const Size(targetShortSide, targetShortSide);
  }

  // ----------------------------
  // Build
  // ----------------------------

  @override
  Widget build(BuildContext context) {
    final sorted = List<CollagePhotoState>.from(_items)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
    final sortedTexts = List<CollageTextItem>.from(_textItems)
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final CollagePhotoState? editingPhoto =
        sorted.cast<CollagePhotoState?>().firstWhere(
              (it) => it != null && it.isEditing,
              orElse: () => null,
            );

    final isSomePhotoInEditMode = sorted.any((it) => it.isEditing);

    final bool isMobile = isMobilePlatform;
    final double bottomInset = MediaQuery.of(context).padding.bottom;
    final activeText = _activeTextItem;

    final videoOverlays = _overviewMode
        ? const <Widget>[]
        : sorted.where((it) => it.isVideo).map((item) {
            final uiState = _videoStates[item.id];
            if (uiState == null) return const SizedBox.shrink();
            return _buildVideoControlsViewportOverlay(item, uiState);
          }).toList(growable: false);

    final rotationOverlays = _overviewMode
        ? const <Widget>[]
        : sorted
            .where((it) => it.isEditing)
            .map(_buildRotationSliderViewportOverlay)
            .toList(growable: false);

    final cropHandleOverlays = _overviewMode
        ? const <Widget>[]
        : sorted
            .where((it) => it.isEditing)
            .expand(_buildCropHandlesViewportOverlay)
            .toList(growable: false);

    final textResizeOverlays = _overviewMode || activeText == null
        ? const <Widget>[]
        : _buildTextResizeViewportOverlay(activeText);

    return PopScope<void>(
      canPop: widget.onClose == null && (!Platform.isIOS || _allowIOSRoutePop),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && widget.onClose != null) {
          widget.onClose!();
          return;
        }
        if (!didPop && _allowIOSRoutePop && mounted) {
          setState(() => _allowIOSRoutePop = false);
        }
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (_activeTextItemId != null) {
            return KeyEventResult.ignored;
          }

          if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
              event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            if (event is KeyUpEvent) {
              _cancelArrowRepeat();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent) {
              final next = event.logicalKey == LogicalKeyboardKey.arrowRight;
              _switchPhotoInActiveContainer(next: next);
              _startArrowRepeat(event.logicalKey);
              return KeyEventResult.handled;
            }
            if (event is KeyRepeatEvent) {
              _startArrowRepeat(event.logicalKey);
              return KeyEventResult.handled;
            }
            return KeyEventResult.handled;
          }

          final isFrameStepKey = event.logicalKey == LogicalKeyboardKey.comma ||
              event.logicalKey == LogicalKeyboardKey.period;
          if (event is KeyUpEvent &&
              isFrameStepKey &&
              _heldApproximateFrameKey == event.logicalKey) {
            _cancelApproximateFrameRepeat();
            return KeyEventResult.handled;
          }
          if (event is KeyRepeatEvent &&
              isFrameStepKey &&
              _heldApproximateFrameKey == event.logicalKey) {
            // The bounded timer owns cadence instead of OS key-repeat.
            return KeyEventResult.handled;
          }

          if (event is! KeyDownEvent) return KeyEventResult.ignored;

          if ((event.logicalKey == LogicalKeyboardKey.backspace ||
                  event.logicalKey == LogicalKeyboardKey.delete) &&
              _drawingMode &&
              _drawingSelectMode &&
              _selectedDrawingStrokeIds.isNotEmpty) {
            _deleteSelectedDrawingStrokes();
            return KeyEventResult.handled;
          }

          if (_handleViewZoneHotkeys(event)) {
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.enter ||
              event.logicalKey == LogicalKeyboardKey.numpadEnter) {
            if (_activeItemIndex != null &&
                _activeItemIndex! >= 0 &&
                _activeItemIndex! < _items.length) {
              final item = _items[_activeItemIndex!];
              if (item.isEditing) {
                _exitEditingMode();
                return KeyEventResult.handled;
              }
            }
          }

          if (event.logicalKey == LogicalKeyboardKey.keyF) {
            _toggleFullscreen();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyA) {
            _showAllPhotosSheet();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyZ) {
            if (_showViewZoneOverlay) {
              _exitViewZoneOverlay();
            } else {
              _showViewZonePanel();
            }
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyO) {
            _toggleOverviewMode();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyB) {
            _showColorPickerDialog();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyS) {
            if (widget.embeddedInConcept) return KeyEventResult.ignored;
            _onSaveCollageToDb();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyP) {
            if (widget.embeddedInConcept) return KeyEventResult.ignored;
            setState(() => _isPrivate = !_isPrivate);
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.keyI) {
            if (widget.embeddedInConcept) return KeyEventResult.ignored;
            _onGenerateCollage();
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.space) {
            _toggleActiveVideoPlayPause();
            return KeyEventResult.handled;
          }

          final label = event.logicalKey.keyLabel;
          final isPlus = label == '+' || label == '=';
          final isMinus = label == '-' || label == '_';

          if (isPlus ||
              event.logicalKey == LogicalKeyboardKey.equal ||
              event.logicalKey == LogicalKeyboardKey.numpadAdd) {
            if (isPlus ||
                HardwareKeyboard.instance.isShiftPressed ||
                event.logicalKey == LogicalKeyboardKey.numpadAdd) {
              if (_showViewZoneOverlay) {
                _pendingViewZoneIndex = null;
                _skipViewZoneRestore = false;
                _pendingZoomMultiplier = 1.1;
                _viewZoneSheetController?.close();
              } else {
                _zoomByStep(1.1);
              }
              return KeyEventResult.handled;
            }
          }

          if (isMinus ||
              event.logicalKey == LogicalKeyboardKey.minus ||
              event.logicalKey == LogicalKeyboardKey.numpadSubtract) {
            if (_showViewZoneOverlay) {
              _pendingViewZoneIndex = null;
              _skipViewZoneRestore = false;
              _pendingZoomMultiplier = 0.9;
              _viewZoneSheetController?.close();
            } else {
              _zoomByStep(0.9);
            }
            return KeyEventResult.handled;
          }

          final shift = HardwareKeyboard.instance.isShiftPressed;

          // Cmd+, / Cmd+. pauses the selected video and enables approximate
          // time-based frame stepping. FFprobe metadata may refine the initial
          // 42 ms fallback once it arrives; actual decoded frames can still
          // repeat or skip, especially for variable-frame-rate video.
          final command = HardwareKeyboard.instance.isMetaPressed;
          if (isMacOSDesktopPlatform && command && isFrameStepKey) {
            _enableApproximateFrameStepping();
            return KeyEventResult.handled;
          }

          if (isFrameStepKey &&
              !shift &&
              !command &&
              _controller.isApproximateFrameSteppingFor(_activeItemIndex)) {
            unawaited(_seekActiveVideoBySeconds(
              event.logicalKey == LogicalKeyboardKey.comma ? -1 : 1,
            ));
            _startApproximateFrameRepeat(event.logicalKey);
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.comma && shift) {
            _seekActiveVideoBySeconds(-5);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.period && shift) {
            _seekActiveVideoBySeconds(5);
            return KeyEventResult.handled;
          }

          if (event.logicalKey == LogicalKeyboardKey.comma) {
            _seekActiveVideoBySeconds(-5);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.period) {
            _seekActiveVideoBySeconds(5);
            return KeyEventResult.handled;
          }

          return KeyEventResult.ignored;
        },
        child: Scaffold(
          key: _scaffoldKey,
          appBar: _showDesktopTopBar ? _desktopTopBar() : null,
          body: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        _canvasViewportSize =
                            Size(constraints.maxWidth, constraints.maxHeight);
                        final canvasSize = _currentCanvasSize();
                        final topInset = isMobile && !_isFullscreen
                            ? MediaQuery.of(context).padding.top +
                                (widget.embeddedInConcept
                                    ? kToolbarHeight
                                    : 0.0)
                            : 0.0;

                        return Listener(
                          behavior: HitTestBehavior.opaque,
                          // Several Canvas widgets may stay mounted in the
                          // desktop workspace. The one the user last touched
                          // is the only valid destination for a global paste.
                          onPointerDown: (_) => _activateAsImportDestination(),
                          onPointerPanZoomUpdate: (e) {
                            if (_overviewMode || _drawingMode) return;
                            // Canvas zoom is deliberately disabled here, but
                            // macOS reports pan and scale together for a
                            // trackpad pinch. Keep the pan component so a
                            // mixed gesture cannot lose the canvas viewport
                            // update (and its embedded autosave).
                            final current = _transformationController.value;
                            final next = TransformMath.trackpadCanvasPan(
                              current: current,
                              panDelta: e.panDelta,
                              itemGestureActive: _isItemScaleGestureActive,
                            );
                            if (!identical(next, current)) {
                              _setTransform(next);
                            }
                          },
                          onPointerPanZoomEnd: (_) {
                            if (_overviewMode || _drawingMode) return;
                            _saveCollageScale(_collageScale);
                            _persistEmbeddedSnapshotNow();
                          },
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onSecondaryTapDown: (details) =>
                                _showCanvasContextMenu(
                              details.globalPosition,
                            ),
                            onTap: () {
                              if (_overviewMode) return;
                              if (_ignoreNextCanvasTap) {
                                _ignoreNextCanvasTap = false;
                                return;
                              }
                              _exitEditingMode();
                            },
                            child: Stack(
                              key: _viewportStackKey,
                              children: [
                                Positioned.fill(
                                  child: Container(
                                    color: widget.embeddedInConcept
                                        ? context.appThemeColors.canvas
                                        : Colors.grey[900],
                                  ),
                                ),
                                Positioned.fill(
                                  child: Padding(
                                    padding: EdgeInsets.only(top: topInset),
                                    child: InteractiveViewer(
                                      transformationController:
                                          _transformationController,
                                      boundaryMargin:
                                          const EdgeInsets.all(999999),
                                      minScale: _minCollageScale,
                                      maxScale: _maxCollageScale,
                                      scaleEnabled: false,
                                      panEnabled: false,
                                      clipBehavior: Clip.none,
                                      onInteractionEnd: (_) {
                                        _setTransform(
                                            _transformationController.value);
                                        _saveCollageScale(_collageScale);
                                        _persistEmbeddedSnapshotNow();
                                      },
                                      child: IgnorePointer(
                                        ignoring: _overviewMode,
                                        child: RepaintBoundary(
                                          key: _collageKey,
                                          child: SizedBox(
                                            width: canvasSize.width,
                                            height: canvasSize.height,
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                Positioned.fill(
                                                  child: GestureDetector(
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    onPanStart:
                                                        _startTouchCanvasPan,
                                                    onPanUpdate:
                                                        _updateTouchCanvasPan,
                                                    onPanEnd: (_) =>
                                                        _endTouchCanvasPan(),
                                                    onPanCancel:
                                                        _endTouchCanvasPan,
                                                    child:
                                                        _buildCanvasBackground(),
                                                  ),
                                                ),
                                                for (final item in sorted)
                                                  _buildPhotoItem(item),
                                                if (_drawingStrokes.isNotEmpty)
                                                  Positioned.fill(
                                                    child: IgnorePointer(
                                                      child: CustomPaint(
                                                        painter:
                                                            CollageDrawingPainter(
                                                          strokes:
                                                              _drawingStrokes,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                for (final textItem
                                                    in sortedTexts)
                                                  _buildTextItem(textItem),
                                                if (_drawingMode)
                                                  Positioned.fill(
                                                    child: GestureDetector(
                                                      behavior: HitTestBehavior
                                                          .opaque,
                                                      onPanStart:
                                                          _startDrawingGesture,
                                                      onPanUpdate:
                                                          _updateDrawingGesture,
                                                      onPanEnd: (_) =>
                                                          _endDrawingGesture(),
                                                      onPanCancel:
                                                          _endDrawingGesture,
                                                      child: const SizedBox
                                                          .expand(),
                                                    ),
                                                  ),
                                                if (_drawingMode &&
                                                    _drawingSelectMode &&
                                                    _drawingSelectionRect !=
                                                        null)
                                                  Positioned.fill(
                                                    child: IgnorePointer(
                                                      child: CustomPaint(
                                                        painter:
                                                            _DrawingSelectionPainter(
                                                          rect:
                                                              _drawingSelectionRect!,
                                                          hasSelection:
                                                              _selectedDrawingStrokeIds
                                                                  .isNotEmpty,
                                                          strokeWidth: 1.2 /
                                                              (_collageScale ==
                                                                      0
                                                                  ? 1
                                                                  : _collageScale),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                if (_showViewZoneOverlay)
                                                  Positioned.fill(
                                                    child: CustomPaint(
                                                      painter:
                                                          _ViewZonesPainter(
                                                        zones: _viewZones,
                                                        colors: _viewZoneColors,
                                                        viewportSize:
                                                            _viewportSize(),
                                                        strokeWidth: 2 /
                                                            (_collageScale == 0
                                                                ? 1
                                                                : _collageScale),
                                                      ),
                                                    ),
                                                  ),
                                                if (_showViewZoneOverlay)
                                                  Positioned.fill(
                                                    child: GestureDetector(
                                                      behavior: HitTestBehavior
                                                          .translucent,
                                                      onTap:
                                                          _exitViewZoneOverlay,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                ...videoOverlays,
                                ...rotationOverlays,
                                ...cropHandleOverlays,
                                ...textResizeOverlays,
                                if (_showViewZoneOverlay)
                                  ..._buildViewZoneHandles(),
                                if (_overviewMode)
                                  const Positioned.fill(
                                    child: ModalBarrier(
                                      dismissible: false,
                                      color: Colors.black,
                                    ),
                                  ),
                                if (_overviewMode) _buildOverviewGrid(_items),
                                if (!isSomePhotoInEditMode &&
                                    (_showForInitDeleteIcon ||
                                        _draggingIndex != null ||
                                        _draggingTextItemId != null ||
                                        _movingDrawingSelection))
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: 50,
                                    child: Center(
                                      child: Container(
                                        key: _deleteIconKey,
                                        width: 64,
                                        height: 64,
                                        decoration: BoxDecoration(
                                          color: _deleteHover
                                              ? Colors.red
                                              : Colors.white30,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(Icons.delete,
                                            color: Colors.black),
                                      ),
                                    ),
                                  ),
                                if (_showTutorial)
                                  Positioned.fill(
                                    child: Container(
                                      color: Colors.black.withOpacity(0.8),
                                      child: Center(
                                        child: SingleChildScrollView(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              const Icon(Icons.touch_app,
                                                  size: 60,
                                                  color: Colors.white),
                                              const SizedBox(height: 20),
                                              const Text(
                                                'Move with one finger\n'
                                                'Zoom with two fingers\n'
                                                'Long Press to toggle Edit Mode\n'
                                                'Rotate + Brightness + Saturation + Temperature + Hue\n'
                                                'Crop corners when in Edit Mode\n'
                                                'Tap to bring to front\n'
                                                'Press check to save image',
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                              const SizedBox(height: 20),
                                              ElevatedButton(
                                                onPressed: () async {
                                                  if (!mounted) return;
                                                  setState(() =>
                                                      _showTutorial = false);
                                                  await _markTutorialPassed();
                                                },
                                                child: const Text('Got it'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
              if (_instaSelectionMode) _buildInstaSelectionOverlay(),
              if (widget.embeddedInConcept &&
                  isMobilePlatform &&
                  !_isFullscreen &&
                  !_showDesktopTopBar)
                Positioned(
                  left: 0,
                  top: 0,
                  right: 0,
                  height: MediaQuery.paddingOf(context).top + kToolbarHeight,
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: context.appThemeColors.surface,
                    ),
                  ),
                ),
              if (isMobile && activeText != null)
                _buildMobileVerticalToolSlider(
                  top: (_isFullscreen
                      ? 14
                      : MediaQuery.of(context).padding.top + 74),
                  value: activeText.fontSize,
                  min: 2,
                  max: 24,
                  divisions: 44,
                  onChanged: (value) =>
                      _updateActiveTextItem((item) => item.fontSize = value),
                ),
              if (isMobile && _drawingMode)
                _buildMobileVerticalToolSlider(
                  top: (_isFullscreen
                      ? 14
                      : MediaQuery.of(context).padding.top + 74),
                  value: _drawingWidth,
                  min: 1,
                  max: 18,
                  divisions: 34,
                  onChanged: (value) => setState(() => _drawingWidth = value),
                ),
              if (activeText != null)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12 + (isMobile ? bottomInset : 0.0),
                  child: CollageTextToolbar(
                    color: Color(activeText.colorValue),
                    fontSize: activeText.fontSize,
                    width: activeText.width,
                    opacity: activeText.opacity,
                    isMobile: isMobile,
                    fontFamily: activeText.fontFamily,
                    bold: activeText.bold,
                    italic: activeText.italic,
                    textAlign: activeText.textAlign,
                    onColorChanged: (color) => _updateActiveTextItem(
                      (item) => item.colorValue = color.toARGB32(),
                    ),
                    onFontSizeChanged: (value) =>
                        _updateActiveTextItem((item) => item.fontSize = value),
                    onWidthChanged: (value) =>
                        _updateActiveTextItem((item) => item.width = value),
                    onOpacityChanged: (value) =>
                        _updateActiveTextItem((item) => item.opacity = value),
                    onFontFamilyChanged: (value) => _updateActiveTextItem(
                      (item) => item.fontFamily = value,
                    ),
                    onBoldChanged: (value) =>
                        _updateActiveTextItem((item) => item.bold = value),
                    onItalicChanged: (value) =>
                        _updateActiveTextItem((item) => item.italic = value),
                    onTextAlignChanged: (value) =>
                        _updateActiveTextItem((item) => item.textAlign = value),
                    onDelete: _deleteActiveTextItem,
                    onDone: _finishTextEditing,
                  ),
                )
              else if (_drawingMode &&
                  _activeDrawingStrokeId == null &&
                  _drawingSelectionStart == null &&
                  !_movingDrawingSelection)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12 + (isMobile ? bottomInset : 0.0),
                  child: CollageDrawingToolbar(
                    color: _drawingColor,
                    width: _drawingWidth,
                    opacity: _drawingOpacity,
                    isMobile: isMobile,
                    isBrush: _drawingTool == CollageDrawingStroke.toolBrush,
                    isGraffiti:
                        _drawingTool == CollageDrawingStroke.toolGraffiti,
                    isNeon: _drawingTool == CollageDrawingStroke.toolNeon,
                    isHighlighter:
                        _drawingTool == CollageDrawingStroke.toolHighlighter,
                    isArrow: _drawingTool == CollageDrawingStroke.toolArrow,
                    isEraser: _drawingEraser,
                    isSelect: _drawingSelectMode,
                    canUndo: _drawingUndoStack.isNotEmpty,
                    canClear: _drawingStrokes.isNotEmpty,
                    hasSelection: _selectedDrawingStrokeIds.isNotEmpty,
                    onColorChanged: (color) => setState(() {
                      _drawingColor = color;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onWidthChanged: (value) =>
                        setState(() => _drawingWidth = value),
                    onOpacityChanged: (value) =>
                        setState(() => _drawingOpacity = value),
                    onSelectPencil: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolPencil;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectBrush: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolBrush;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectGraffiti: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolGraffiti;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectNeon: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolNeon;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectHighlighter: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolHighlighter;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectArrow: () => setState(() {
                      _drawingTool = CollageDrawingStroke.toolArrow;
                      _drawingEraser = false;
                      _drawingSelectMode = false;
                    }),
                    onSelectEraser: () => setState(() {
                      _drawingEraser = true;
                      _drawingSelectMode = false;
                    }),
                    onSelectArea: () => setState(() {
                      _drawingEraser = false;
                      _drawingSelectMode = true;
                    }),
                    onClearSelection: _clearDrawingSelection,
                    onDeleteSelected: _deleteSelectedDrawingStrokes,
                    onUndo: _undoDrawingAction,
                    onClear: _clearDrawingStrokes,
                    onDone: _finishDrawingMode,
                  ),
                )
              else if (isSomePhotoInEditMode && editingPhoto != null)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12 + (isMobile ? bottomInset : 0.0),
                  child: PhotoAdjustmentsPanel(
                    onRotateLeft: () =>
                        setState(() => editingPhoto.rotation -= math.pi / 2),
                    onRotateRight: () =>
                        setState(() => editingPhoto.rotation += math.pi / 2),
                    onFlipX: () => _toggleEditingFlipX(editingPhoto),
                    onSendBackward: () => _sendItemBackward(editingPhoto),
                    onBringForward: () => _sendItemForward(editingPhoto),
                    onFlipY: null,
                    onDone: () => _exitEditingMode(),
                    onReset: () => _resetPhotoEditSettings(editingPhoto),
                    brightness: editingPhoto.brightness,
                    saturation: editingPhoto.saturation,
                    temp: editingPhoto.temp,
                    hue: editingPhoto.hue,
                    contrast: editingPhoto.contrast,
                    opacity: editingPhoto.opacity,
                    onBrightnessChanged: (v) =>
                        setState(() => editingPhoto.brightness = v),
                    onSaturationChanged: (v) =>
                        setState(() => editingPhoto.saturation = v),
                    onTempChanged: (v) => setState(() => editingPhoto.temp = v),
                    onHueChanged: (v) => setState(() => editingPhoto.hue = v),
                    onContrastChanged: (v) =>
                        setState(() => editingPhoto.contrast = v),
                    onOpacityChanged: (v) =>
                        setState(() => editingPhoto.opacity = v),
                  ),
                )
              else if (!_drawingMode &&
                  _draggingIndex == null &&
                  _draggingTextItemId == null &&
                  !_movingDrawingSelection) ...[
                if (isMobile)
                  ...buildIOSCollageControlsOverlay(
                    context: context,
                    isFullscreen: _isFullscreen,
                    controlsExpanded: _iosCollageControlsExpanded,
                    bottomInset: bottomInset,
                    sliderValue: _scaleToSliderValue(
                      _collageScale.clamp(_minCollageScale, _maxCollageScale),
                    ),
                    onSliderChanged: _handleCollageZoomSliderChanged,
                    joystick: _buildMobileCanvasJoystick(),
                    actions: _collageControlActions(
                      includeViewZones: false,
                      includeCancel: false,
                    ),
                    onToggleControls: () {
                      setState(() {
                        _iosCollageControlsExpanded =
                            !_iosCollageControlsExpanded;
                      });
                    },
                    onCollapseControls: () {
                      setState(() => _iosCollageControlsExpanded = false);
                    },
                  )
                else if (isDesktopPlatform)
                  ...buildMacOSCollageControlsOverlay(
                    isFullscreen: _isFullscreen,
                    zoomControl: _buildFloatingZoomControl(),
                    actionButtons: _buildFloatingActionButtons(),
                    leftHover: _fullscreenBottomHoverLeft,
                    rightHover: _fullscreenBottomHoverRight,
                    onLeftHoverChanged: (value) {
                      setState(() => _fullscreenBottomHoverLeft = value);
                    },
                    onRightHoverChanged: (value) {
                      setState(() => _fullscreenBottomHoverRight = value);
                    },
                  )
                else
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: _buildFloatingActionButtons(),
                  ),
              ],
              if (_isFullscreen &&
                  _draggingIndex == null &&
                  _draggingTextItemId == null &&
                  !_movingDrawingSelection)
                Positioned(
                  top: 0,
                  right: 0,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: IconButton(
                        icon: const Icon(Icons.fullscreen_exit,
                            color: Colors.white),
                        onPressed: _toggleFullscreen,
                      ),
                    ),
                  ),
                ),
              if (!_isFullscreen &&
                  !_showDesktopTopBar &&
                  (!widget.embeddedInConcept || isMobilePlatform) &&
                  _draggingIndex == null &&
                  _draggingTextItemId == null &&
                  !_movingDrawingSelection) ...[
                Positioned(
                  left: 12,
                  top: 12,
                  child: SafeArea(
                    bottom: false,
                    child: _buildFloatingHeader(),
                  ),
                ),
                Positioned(
                  right: 12,
                  top: 12,
                  child: SafeArea(
                    bottom: false,
                    child: _buildTopRightActions(),
                  ),
                ),
              ],
              if (_incomingDragActive)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: (widget.embeddedInConcept
                                ? context.appThemeColors.text
                                : context.appThemeColors.accent)
                            .withValues(alpha: .08),
                        border: Border.all(
                          color: widget.embeddedInConcept
                              ? context.appThemeColors.text
                              : context.appThemeColors.accent,
                          width: 3,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ----------------------------
  // Panels
  // ----------------------------

  void _handleCollageZoomSliderChanged(double t) {
    final next = _sliderValueToScale(t);
    final focal = _canvasViewportSize == Size.zero
        ? Offset.zero
        : _canvasViewportSize.center(Offset.zero);
    _zoomToScale(next, focal);
    _saveCollageScale(next);
  }

  Widget _buildFloatingZoomControl() {
    final sliderTheme = SliderTheme.of(context).copyWith(
      trackHeight: 4,
      activeTrackColor: Colors.redAccent,
      inactiveTrackColor: Colors.white,
      thumbColor: Colors.transparent,
      overlayColor: Colors.transparent,
      thumbShape: SliderComponentShape.noThumb,
      overlayShape: SliderComponentShape.noOverlay,
    );

    return SizedBox(
      width: 100,
      child: _HoverAware(
        builder: (hovered) {
          return AnimatedOpacity(
            opacity: hovered ? 1.0 : 0.5,
            duration: const Duration(milliseconds: 150),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.35),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hovered)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 4),
                      child: Text(
                        'Zoom',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  SliderTheme(
                    data: sliderTheme,
                    child: Slider(
                      min: 0.0,
                      max: 1.0,
                      value: _scaleToSliderValue(
                        _collageScale.clamp(_minCollageScale, _maxCollageScale),
                      ),
                      onChanged: _handleCollageZoomSliderChanged,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMobileCanvasJoystick() {
    const double size = 56;
    const double knobSize = 22;
    const double maxRadius = 14;
    const iconShadow = [
      Shadow(
        color: Colors.black54,
        blurRadius: 6,
        offset: Offset(0, 2),
      ),
    ];

    Offset clampToRadius(Offset delta) {
      if (delta.distance <= maxRadius) return delta;
      return delta / delta.distance * maxRadius;
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.28),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withOpacity(0.14),
          width: 1,
        ),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (details) {
          final center = const Offset(size / 2, size / 2);
          final delta = clampToRadius(details.localPosition - center);
          setState(() {
            _mobileCanvasJoystickOffset = delta / maxRadius;
          });
          _startMobileCanvasJoystick();
        },
        onPanUpdate: (details) {
          final center = const Offset(size / 2, size / 2);
          final delta = clampToRadius(details.localPosition - center);
          setState(() {
            _mobileCanvasJoystickOffset = delta / maxRadius;
          });
        },
        onPanEnd: (_) => _stopMobileCanvasJoystick(),
        onPanCancel: _stopMobileCanvasJoystick,
        child: Stack(
          children: [
            const Center(
              child: Icon(
                Icons.open_with,
                size: 18,
                color: Colors.white70,
                shadows: iconShadow,
              ),
            ),
            Positioned(
              left: (size - knobSize) / 2 +
                  _mobileCanvasJoystickOffset.dx * maxRadius,
              top: (size - knobSize) / 2 +
                  _mobileCanvasJoystickOffset.dy * maxRadius,
              child: Container(
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.92),
                  shape: BoxShape.circle,
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMobileVerticalToolSlider({
    required double top,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    final colors = context.appThemeColors;
    return Positioned(
      left: 12,
      top: top,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 38,
          height: 152,
          decoration: BoxDecoration(
            color: colors.surface.withValues(alpha: 0.76),
            borderRadius: BorderRadius.circular(999),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: RotatedBox(
            quarterTurns: 3,
            child: SizedBox(
              width: 128,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  activeTrackColor: colors.text,
                  inactiveTrackColor: colors.border,
                  thumbColor: colors.text,
                  overlayColor: colors.text.withValues(alpha: 0.12),
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 8),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 16),
                ),
                child: Slider(
                  min: min,
                  max: max,
                  divisions: divisions,
                  value: value.clamp(min, max),
                  onChanged: onChanged,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<CollageControlAction> _collageControlActions({
    required bool includeViewZones,
    required bool includeCancel,
  }) {
    return [
      CollageControlAction(
        icon: Iconsax.add,
        tooltip: widget.embeddedInConcept
            ? 'Add from Concept Gallery (A)'
            : 'Add photo (A)',
        onPressed: () => _showAllPhotosSheet(),
      ),
      CollageControlAction(
        icon: Icons.brush,
        tooltip: 'Draw on collage',
        color: _drawingMode ? Colors.amberAccent : Colors.white,
        active: _drawingMode,
        onPressed: _toggleDrawingMode,
      ),
      CollageControlAction(
        icon: Icons.text_fields,
        tooltip: 'Add text',
        color: _activeTextItemId != null ? Colors.amberAccent : Colors.white,
        active: _activeTextItemId != null,
        onPressed: _addTextItem,
      ),
      if (includeViewZones)
        CollageControlAction(
          icon: Icons.crop_free,
          tooltip: 'Add view zone (Z, hold for list)',
          onPressed: _addViewZone,
          onLongPress: _showViewZonePanel,
        ),
      CollageControlAction(
        icon: Icons.grid_view,
        tooltip: 'Overview mode (O)',
        onPressed: _toggleOverviewMode,
      ),
      CollageControlAction(
        icon: Iconsax.colorfilter,
        tooltip: 'Background color & texture (B)',
        onPressed: _showColorPickerDialog,
      ),
      if (!widget.embeddedInConcept) ...[
        CollageControlAction(
          icon: Iconsax.save_2,
          tooltip: 'Save collage (S, hold for Save As)',
          onPressed: _onSaveCollageToDb,
          onLongPress: _onSaveAsCollageToDb,
        ),
        CollageControlAction(
          icon: _isPrivate ? Icons.lock : Icons.lock_open,
          tooltip: _isPrivate ? 'Private collage (P)' : 'Public collage (P)',
          color: _isPrivate ? Colors.amber : Colors.white,
          onPressed: () => setState(() => _isPrivate = !_isPrivate),
        ),
      ],
      // Exporting is useful for both standalone collages and a Concept's
      // embedded Canvas. Only persistence/public visibility belong to the
      // standalone collage controls above.
      CollageControlAction(
        icon: Iconsax.image,
        tooltip: 'Save collage as image (I)',
        color: Colors.white,
        onPressed: _onGenerateCollage,
      ),
      CollageControlAction(
        icon: Icons.view_carousel_outlined,
        tooltip: 'Select Instagram carousel area',
        color: _instaSelectionMode ? Colors.amberAccent : Colors.white,
        onPressed: _toggleInstaSelectionMode,
      ),
      if (includeCancel && !widget.embeddedInConcept)
        CollageControlAction(
          icon: Icons.close,
          tooltip: 'Cancel collage',
          color: Colors.red,
          onPressed: _confirmCancelCollage,
        ),
    ];
  }

  Widget _buildFloatingActionButtons() {
    return CollageActionButtons(
      actions: _collageControlActions(
        includeViewZones: !isMobilePlatform,
        includeCancel: true,
      ),
      horizontal: isMobilePlatform || isDesktopPlatform,
    );
  }

  Widget _buildFloatingHeader() {
    const textShadow = [
      Shadow(
        color: Colors.black54,
        blurRadius: 6,
        offset: Offset(0, 2),
      ),
    ];

    final title = _currentCollage?.title ?? "Collage";

    final embedded = widget.embeddedInConcept;
    final headerColor = embedded ? context.appThemeColors.text : Colors.white;
    final titleStyle = embedded
        ? Theme.of(context).appBarTheme.titleTextStyle?.copyWith(
              color: headerColor,
            )
        : const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            shadows: textShadow,
          );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: const Key('collage-back-button'),
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
          ),
          icon: Icon(
            Icons.arrow_back,
            color: headerColor,
            shadows: embedded ? null : textShadow,
          ),
          tooltip: 'Back',
          onPressed: _popCollageRoute,
        ),
        const SizedBox(width: 4),
        Text(
          title,
          style: titleStyle,
        ),
      ],
    );
  }

  Widget _buildTopRightActions() {
    const iconShadow = [
      Shadow(
        color: Colors.black54,
        blurRadius: 6,
        offset: Offset(0, 2),
      ),
    ];

    final embedded = widget.embeddedInConcept;
    final headerColor = embedded ? context.appThemeColors.text : Colors.white;
    final shadows = embedded ? null : iconShadow;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
          ),
          tooltip: 'Help / Info',
          icon: Icon(
            Icons.info_outline,
            color: headerColor,
            shadows: shadows,
          ),
          onPressed: _showHelp,
        ),
        const SizedBox(width: 6),
        if (!isMobilePlatform) ...[
          IconButton(
            style: IconButton.styleFrom(
              backgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
            ),
            tooltip: 'Open New Window',
            icon: Icon(
              Icons.window,
              color: headerColor,
              shadows: shadows,
            ),
            onPressed: () {
              WindowService.openWindow(
                route: '/my_collages',
                args: {},
                title: 'Refma — Collage',
              );
            },
          ),
          const SizedBox(width: 6),
        ],
        if (isMobilePlatform) ...[
          IconButton(
            style: IconButton.styleFrom(
              backgroundColor: Colors.transparent,
              shadowColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
            ),
            tooltip: _isIOSLandscape ? 'Portrait' : 'Landscape',
            icon: Icon(
              Icons.rotate_90_degrees_cw,
              color: _isIOSLandscape ? Colors.amberAccent : headerColor,
              shadows: shadows,
            ),
            onPressed: _toggleIOSOrientation,
          ),
          const SizedBox(width: 6),
        ],
        IconButton(
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
          ),
          tooltip: 'Toggle Fullscreen',
          icon: Icon(
            Icons.fullscreen,
            color: headerColor,
            shadows: shadows,
          ),
          onPressed: _toggleFullscreen,
        ),
      ],
    );
  }

  // ----------------------------
  // Item building
  // ----------------------------

  Widget _buildTextItem(CollageTextItem item) {
    final isActive = item.id == _activeTextItemId;
    final style = _textStyleForItem(item);
    final align = _textAlignForItem(item);

    return Positioned(
      key: ValueKey('text-${item.id}'),
      left: item.offsetX,
      top: item.offsetY,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _selectTextItem(item),
        onPanStart: (_) {
          setState(() {
            _draggingTextItemId = item.id;
            _deleteHover = false;
            _maxZIndex++;
            item.zIndex = _maxZIndex;
            _controller.maxZIndex = _maxZIndex;
          });
          _scheduleDeleteRectUpdate();
        },
        onPanUpdate: (details) => _dragTextItem(
          item,
          details.delta,
          globalPosition: details.globalPosition,
        ),
        onPanEnd: (_) => _endTextDrag(item),
        onPanCancel: () => _endTextDrag(item),
        child: MouseRegion(
          cursor: SystemMouseCursors.move,
          child: Stack(
            key: _textItemKeys.putIfAbsent(item.id, GlobalKey.new),
            clipBehavior: Clip.none,
            children: [
              SizedBox(
                width: item.width,
                child: isActive
                    ? Material(
                        color: Colors.transparent,
                        child: IgnorePointer(
                          child: TextField(
                            controller: _textEditingController,
                            focusNode: _textFocusNode,
                            minLines: 1,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            textAlign: align,
                            style: style,
                            cursorColor: style.color,
                            cursorWidth: 0.8,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Text',
                              hintStyle: style.copyWith(
                                color: style.color?.withValues(alpha: 0.55),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 3,
                                vertical: 2,
                              ),
                              filled: true,
                              fillColor: Colors.black.withValues(alpha: 0.10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(3),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                  width: 0.6,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(3),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.22),
                                  width: 0.6,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(3),
                                borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.56),
                                  width: 0.8,
                                ),
                              ),
                            ),
                            onChanged: (value) {
                              item.text = value;
                            },
                          ),
                        ),
                      )
                    : Text(
                        item.text,
                        textAlign: align,
                        softWrap: true,
                        style: style,
                      ),
              ),
              if (isActive)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.30),
                          width: 0.8 / (_collageScale == 0 ? 1 : _collageScale),
                        ),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _startTrackpadPhotoGesture(
    CollagePhotoState item,
    PointerPanZoomStartEvent event,
  ) {
    if (_overviewMode || _drawingMode || _controlsHover[item.id] == true) {
      return;
    }
    _trackpadPhotoGestureItemId = item.id;
    _trackpadPhotoGestureStartScale = item.scale;
    _trackpadPhotoGestureStartOffset = item.offset;
    _trackpadPhotoGestureCanvasFocal = _globalToCanvasPoint(event.position);
    _trackpadPhotoPinchActive = false;
  }

  void _updateTrackpadPhotoGesture(
    CollagePhotoState item,
    PointerPanZoomUpdateEvent event,
  ) {
    if (_trackpadPhotoGestureItemId != item.id ||
        _isCropHandleGestureActive ||
        _controlsHover[item.id] == true) {
      return;
    }

    const scaleEpsilon = .002;
    if (!_trackpadPhotoPinchActive && (event.scale - 1).abs() <= scaleEpsilon) {
      // A pure two-finger swipe belongs to the Canvas.
      return;
    }

    final startScale = _trackpadPhotoGestureStartScale ?? item.scale;
    final startOffset = _trackpadPhotoGestureStartOffset ?? item.offset;
    final startFocal = _trackpadPhotoGestureCanvasFocal;
    final currentFocal = _globalToCanvasPoint(event.position);
    if (startFocal == null || currentFocal == null) return;

    setState(() {
      _trackpadPhotoPinchActive = true;
      _isItemScaleGestureActive = true;
      _draggingIndex = null;
      _deleteHover = false;
      _activeItemIndex = _items.indexOf(item);

      final transform = TransformMath.photoScaleAroundFocal(
        startScale: startScale,
        startOffset: startOffset,
        startCanvasFocalPoint: startFocal,
        currentCanvasFocalPoint: currentFocal,
        gestureScale: event.scale,
        minScale: math.min(.05, startScale),
        maxScale: math.max(12, startScale),
      );
      item.scale = transform.scale;
      item.offset = transform.offset;
      _clampItemOffset(item);
    });
  }

  void _endTrackpadPhotoGesture(
    CollagePhotoState item,
    PointerPanZoomEndEvent _,
  ) {
    if (_trackpadPhotoGestureItemId != item.id) return;
    final wasPinching = _trackpadPhotoPinchActive;
    _trackpadPhotoGestureItemId = null;
    _trackpadPhotoGestureStartScale = null;
    _trackpadPhotoGestureStartOffset = null;
    _trackpadPhotoGestureCanvasFocal = null;
    _trackpadPhotoPinchActive = false;
    if (!wasPinching) return;

    setState(() {
      _isItemScaleGestureActive = false;
      _clampItemOffset(item);
    });
  }

  Widget _buildPhotoItem(CollagePhotoState item) {
    final w = item.baseWidth * item.scale;
    final h = item.baseHeight * item.scale;
    final visualTransform = photoVisualTransform(
      width: w,
      height: h,
      rotation: item.rotation,
      flipX: item.flipX,
    );

    return Positioned(
      key: ValueKey('collage-photo-${item.photo.id}-${item.id}'),
      left: item.offset.dx,
      top: item.offset.dy,
      child: Transform(
        transform: visualTransform,
        child: Builder(
          builder: (_) {
            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerPanZoomStart: (event) =>
                  _startTrackpadPhotoGesture(item, event),
              onPointerPanZoomUpdate: (event) =>
                  _updateTrackpadPhotoGesture(item, event),
              onPointerPanZoomEnd: (event) =>
                  _endTrackpadPhotoGesture(item, event),
              onPointerDown: (e) => _tapDrag.pointerDown(item.id, e.position),
              onPointerMove: (e) => _tapDrag.pointerMove(item.id, e.position),
              onPointerUp: (_) {
                final isTap = _tapDrag.pointerUp(item.id);
                if (_deleteHover && _draggingIndex != null) {
                  setState(() {
                    _controller.removeAt(_draggingIndex!);
                    _draggingIndex = null;
                    _deleteHover = false;
                    _isItemScaleGestureActive = false;
                    item.baseScaleOnGesture = null;
                    item.baseOffsetOnGesture = null;
                    item.baseCanvasFocalOnGesture = null;
                  });
                  return;
                }
                if (_isItemScaleGestureActive || _draggingIndex != null) {
                  setState(() {
                    _isItemScaleGestureActive = false;
                    _draggingIndex = null;
                    _deleteHover = false;
                    item.baseScaleOnGesture = null;
                    item.baseOffsetOnGesture = null;
                    item.baseCanvasFocalOnGesture = null;
                  });
                }
                if (isTap) {
                  _bringToFront(item);
                }
              },
              child: GestureDetector(
                onTap: () {
                  if (_overviewMode) {
                    final tappedIndex = _items.indexOf(item);
                    _exitOverviewLayout(bringToFrontIndex: tappedIndex);
                  } else {
                    setState(() {
                      _clearActiveTextItem();
                      _controller.clearEditing();
                      _controller.bringToFront(item);
                      _maxZIndex = _controller.maxZIndex;
                      _activeItemIndex = _items.indexOf(item);
                    });
                  }
                },
                onLongPress: () {
                  setState(() {
                    vibrate();
                    _controller.setEditing(item, true);
                  });
                },
                child: PhotoTransformGestureDetector(
                  behavior: HitTestBehavior.translucent,
                  // Trackpad two-finger gestures always belong to the Canvas,
                  // including embedded Concept collages. Photos move only via
                  // direct pointer drag/press gestures, matching Collages.
                  allowPointerPanZoom: false,
                  onScaleStart: (details) {
                    _itemDragLastGlobalFocalPoint = details.focalPoint;
                    final canvasFocalPoint =
                        _globalToCanvasPoint(details.focalPoint);
                    setState(() {
                      _isItemScaleGestureActive = true;
                      item.baseScaleOnGesture = item.scale;
                      item.baseOffsetOnGesture = item.offset;
                      item.baseCanvasFocalOnGesture = canvasFocalPoint;
                    });
                  },
                  onScaleUpdate: (details) {
                    if (_controlsHover[item.id] == true) return;
                    if (_isCropHandleGestureActive) {
                      return;
                    }

                    const double scaleEps = 0.002;
                    final bool isScaling =
                        (details.scale - 1.0).abs() > scaleEps ||
                            details.pointerCount >= 2;
                    final previousGlobalFocalPoint =
                        _itemDragLastGlobalFocalPoint;
                    final viewportDelta = previousGlobalFocalPoint == null
                        ? Offset.zero
                        : details.focalPoint - previousGlobalFocalPoint;
                    final canvasDragDelta = localDeltaFromViewportDelta(
                      viewportDelta: viewportDelta,
                      localToViewport: _transformationController.value,
                    );
                    final photoLocalToViewport = _transformationController.value
                        .clone()
                      ..multiply(visualTransform);
                    final photoLocalDragDelta = localDeltaFromViewportDelta(
                      viewportDelta: viewportDelta,
                      localToViewport: photoLocalToViewport,
                    );
                    _itemDragLastGlobalFocalPoint = details.focalPoint;

                    setState(() {
                      if (isScaling) {
                        _draggingIndex = null;
                        _deleteHover = false;

                        final baseScale = item.baseScaleOnGesture ?? item.scale;
                        final baseOffset =
                            item.baseOffsetOnGesture ?? item.offset;
                        final currentCanvasFocalPoint =
                            _globalToCanvasPoint(details.focalPoint);
                        final startCanvasFocalPoint =
                            item.baseCanvasFocalOnGesture ??
                                currentCanvasFocalPoint;
                        if (currentCanvasFocalPoint == null ||
                            startCanvasFocalPoint == null) {
                          return;
                        }
                        item.baseCanvasFocalOnGesture ??= startCanvasFocalPoint;
                        final transform = TransformMath.photoScaleAroundFocal(
                          startScale: baseScale,
                          startOffset: baseOffset,
                          startCanvasFocalPoint: startCanvasFocalPoint,
                          currentCanvasFocalPoint: currentCanvasFocalPoint,
                          gestureScale: details.scale,
                          minScale: math.min(0.05, baseScale),
                          maxScale: math.max(12.0, baseScale),
                        );

                        item.scale = transform.scale;
                        item.offset = transform.offset;
                        _clampItemOffset(item);
                        return;
                      }

                      if (_draggingIndex == null) {
                        _draggingIndex = _items.indexOf(item);
                        _scheduleDeleteRectUpdate();
                      }

                      if (item.isEditing) {
                        item.internalOffset += photoLocalDragDelta;
                        _normalizeEditingCropState(item);
                      } else {
                        item.offset += canvasDragDelta;
                        _clampItemOffset(item);
                      }

                      final pointer = details.focalPoint;
                      final wasHover = _deleteHover;
                      _deleteHover = _deleteRect.contains(pointer);
                      if (_deleteHover && !wasHover) {
                        vibrate(5);
                      }
                    });
                  },
                  onScaleEnd: (_) {
                    _itemDragLastGlobalFocalPoint = null;
                    if (_isCropHandleGestureActive) {
                      _isItemScaleGestureActive = false;
                      return;
                    }
                    setState(() {
                      if (_deleteHover && _draggingIndex != null) {
                        _controller.removeAt(_draggingIndex!);
                      }
                      _draggingIndex = null;
                      _deleteHover = false;
                      _isItemScaleGestureActive = false;
                      item.baseScaleOnGesture = null;
                      item.baseOffsetOnGesture = null;
                      item.baseCanvasFocalOnGesture = null;
                      _clampItemOffset(item);
                    });
                    _tapDrag.clear(item.id);
                  },
                  child: _buildEditableContent(item, w, h),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _bringToFront(CollagePhotoState item) {
    if (_overviewMode) return;
    setState(() {
      _clearActiveTextItem();
      _controller.bringToFront(item);
      _maxZIndex = _controller.maxZIndex;
      _activeItemIndex = _items.indexOf(item);
    });
  }

  void _sendItemBackward(CollagePhotoState item) {
    if (_overviewMode) return;
    setState(() {
      _controller.sendBackward(item);
    });
  }

  void _sendItemForward(CollagePhotoState item) {
    if (_overviewMode) return;
    setState(() {
      _controller.sendForward(item);
    });
  }

  void _normalizeEditingCropState(CollagePhotoState item) {
    final rect = Rect.fromLTRB(
      item.cropRect.left.clamp(0.0, 1.0),
      item.cropRect.top.clamp(0.0, 1.0),
      item.cropRect.right.clamp(0.0, 1.0),
      item.cropRect.bottom.clamp(0.0, 1.0),
    );

    final normalizedRect = Rect.fromLTRB(
      math.min(rect.left, rect.right),
      math.min(rect.top, rect.bottom),
      math.max(rect.left, rect.right),
      math.max(rect.top, rect.bottom),
    );

    item.cropRect = normalizedRect;

    final effectiveWidth = item.baseWidth * item.scale;
    final effectiveHeight = item.baseHeight * item.scale;
    if (effectiveWidth <= 0 || effectiveHeight <= 0) return;

    final minDx = -((1 - normalizedRect.right) * effectiveWidth);
    final maxDx = normalizedRect.left * effectiveWidth;
    final minDy = -((1 - normalizedRect.bottom) * effectiveHeight);
    final maxDy = normalizedRect.top * effectiveHeight;

    item.internalOffset = Offset(
      item.internalOffset.dx.clamp(minDx, maxDx),
      item.internalOffset.dy.clamp(minDy, maxDy),
    );
  }

  void _toggleEditingFlipX(CollagePhotoState item) {
    setState(() {
      final oldRect = item.cropRect;
      item.flipX = !item.flipX;
      item.cropRect = Rect.fromLTRB(
        1 - oldRect.right,
        oldRect.top,
        1 - oldRect.left,
        oldRect.bottom,
      );
      item.internalOffset = Offset(
        -item.internalOffset.dx,
        item.internalOffset.dy,
      );
      _normalizeEditingCropState(item);
    });
  }

  void _resetPhotoEditSettings(CollagePhotoState item) {
    setState(() {
      item.rotation = 0.0;
      item.flipX = false;
      item.internalOffset = Offset.zero;
      item.cropRect = const Rect.fromLTWH(0, 0, 1, 1);
      item.brightness = 1.0;
      item.saturation = 1.0;
      item.temp = 0.0;
      item.hue = 0.0;
      item.contrast = 1.0;
      item.opacity = 1.0;
    });
  }

  Widget _buildEditableContent(
    CollagePhotoState item,
    double effectiveWidth,
    double effectiveHeight,
  ) {
    final cropLeft = item.cropRect.left * effectiveWidth;
    final cropTop = item.cropRect.top * effectiveHeight;

    final filter = combinedColorFilter(
      item.brightness,
      item.saturation,
      item.contrast,
      item.temp,
      item.hue,
    );

    final fullPath = _resolvePhotoPath(item.photo);
    final isVideo = item.photo.mediaType == 'video';

    // ВАЖНО: здесь НЕ создаём state в build “на лету” для не-видео.
    // Для видео VideoUi должен быть создан при init/add.
    final VideoUi? uiState = isVideo ? _videoStates[item.id] : null;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRect(
          child: Align(
            alignment: Alignment.topLeft,
            widthFactor: item.cropRect.width,
            heightFactor: item.cropRect.height,
            child: Transform.translate(
              offset: Offset(-cropLeft, -cropTop) + item.internalOffset,
              child: Opacity(
                opacity: item.opacity.clamp(0.0, 1.0),
                child: ColorFiltered(
                  colorFilter: filter,
                  child: SizedBox(
                    width: effectiveWidth,
                    height: effectiveHeight,
                    child: isVideo
                        ? MouseRegion(
                            onEnter: (_) =>
                                setState(() => _videoHover[item.id] = true),
                            onExit: (_) =>
                                setState(() => _videoHover[item.id] = false),
                            child: VideoSurface(
                              key: ValueKey(
                                  'vs-${item.id}-${(uiState?.duration.inMilliseconds ?? 0)}'),
                              filePath: fullPath,
                              startTime: fracToTime(
                                  uiState?.duration ?? Duration.zero,
                                  uiState?.startFrac ?? 0.0),
                              endTime: (uiState == null ||
                                      uiState.duration == Duration.zero)
                                  ? null
                                  : fracToTime(
                                      uiState.duration, uiState.endFrac),
                              volume: uiState?.volume ?? 0.0,
                              speed: uiState?.speed ?? 1.0,
                              autoplay: uiState != null &&
                                  uiState.duration != Duration.zero,
                              onDuration: (d) {
                                final ui = _videoStates[item.id];
                                if (ui == null) return;
                                setState(() => ui.duration = d);
                              },
                              onPosition: (p) {
                                final ui = _videoStates[item.id];
                                if (ui == null) return;
                                setState(() =>
                                    ui.posFrac = timeToFrac(ui.duration, p));
                              },
                              externalPositionFrac: uiState?.posFrac ?? 0.0,
                              externalSeekId: uiState?.seekRequestId ?? 0,
                              onControllerReady: (c) {
                                final ui = _videoStates[item.id];
                                if (ui == null) return;
                                setState(() {
                                  ui.controller = c;
                                  ui.controllerOwnedBySurface = true;
                                });
                              },
                              onPlaybackStarted: () {
                                _controller.clearApproximateFrameStepping();
                                _cancelApproximateFrameRepeat();
                              },
                            ),
                          )
                        : Image.file(
                            File(fullPath),
                            width: effectiveWidth,
                            height: effectiveHeight,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.high,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (item.isEditing)
          Positioned.fill(
            child: CustomPaint(
              painter: _CropBorderPainter(
                strokeWidth: 2 / (_collageScale == 0 ? 1 : _collageScale),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildOverviewGrid(List<CollagePhotoState> items) {
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final viewport = Size(constraints.maxWidth, constraints.maxHeight);
          const padding = 12.0;
          const spacing = 10.0;
          const targetCell = 180.0;

          final availableWidth = viewport.width - padding * 2;
          final rawColumns =
              ((availableWidth + spacing) / (targetCell + spacing)).floor();
          final columns = rawColumns.clamp(1, 6);
          final cellWidth =
              (availableWidth - spacing * (columns - 1)) / columns;
          final cellSize = cellWidth;
          final rows = (items.length / columns).ceil();
          final totalHeight =
              padding * 2 + rows * cellSize + spacing * (rows - 1);

          final children = <Widget>[];
          for (int i = 0; i < items.length; i++) {
            final item = items[i];
            final col = i % columns;
            final row = i ~/ columns;
            final dx = padding + col * (cellSize + spacing);
            final dy = padding + row * (cellSize + spacing);

            final baseW = item.baseWidth * item.scale;
            final baseH = item.baseHeight * item.scale;
            final fitScale = baseW <= 0 || baseH <= 0
                ? 1.0
                : math.min(cellSize / baseW, cellSize / baseH);
            final overviewScale = item.scale * fitScale;
            final w = item.baseWidth * overviewScale;
            final h = item.baseHeight * overviewScale;
            final offset =
                Offset(dx + (cellSize - w) / 2, dy + (cellSize - h) / 2);

            children.add(
              Positioned(
                left: offset.dx,
                top: offset.dy,
                child: Transform(
                  transform: photoVisualTransform(
                    width: w,
                    height: h,
                    rotation: item.rotation,
                    flipX: item.flipX,
                  ),
                  child: GestureDetector(
                    onTap: () {
                      final indexInItems = _items.indexOf(item);
                      setState(() {
                        _activeItemIndex = indexInItems;
                      });
                      _exitOverviewLayout(bringToFrontIndex: indexInItems);
                    },
                    child: _buildEditableContent(item, w, h),
                  ),
                ),
              ),
            );
          }

          return Container(
            color: Colors.black,
            child: Scrollbar(
              controller: _overviewScrollController,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _overviewScrollController,
                primary: false,
                child: SizedBox(
                  height: totalHeight,
                  width: viewport.width,
                  child: Stack(children: children),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Iterable<Widget> _buildCropHandlesViewportOverlay(
    CollagePhotoState item,
  ) {
    final width = item.baseWidth * item.scale;
    final height = item.baseHeight * item.scale;
    final photoTransform = photoVisualTransform(
      width: width,
      height: height,
      rotation: item.rotation,
      flipX: item.flipX,
    );
    final topInset = isMobilePlatform && !_isFullscreen
        ? MediaQuery.of(context).padding.top
        : 0.0;
    final centers = cropHandleViewportCenters(
      croppedSize: Size(
        width * item.cropRect.width,
        height * item.cropRect.height,
      ),
      photoCanvasOffset: item.offset,
      photoLocalTransform: photoTransform,
      canvasToViewport: _transformationController.value,
      viewportOffset: Offset(0, topInset),
    );

    return cropHandlePaintOrder.map((position) {
      final center = centers[position]!;
      return Positioned(
        key: ValueKey('crop-handle-overlay-${item.id}-${position.name}'),
        left: center.dx - cropHandleHitTargetSize / 2,
        top: center.dy - cropHandleHitTargetSize / 2,
        child: ScreenSpaceCropHandle(
          position: position,
          rotation: item.rotation,
          flipX: item.flipX,
          onPanStart: (_) {
            _isCropHandleGestureActive = true;
            _isItemScaleGestureActive = false;
            _draggingIndex = null;
            _deleteHover = false;
          },
          onPanUpdate: (details) {
            final photoLocalToViewport = _transformationController.value.clone()
              ..multiply(photoTransform);
            final localDelta = localDeltaFromViewportDelta(
              viewportDelta: details.delta,
              localToViewport: photoLocalToViewport,
            );
            final newRect = calcCropRect(
              localDelta,
              position.isLeft,
              position.isTop,
              item.cropRect,
              width,
              height,
              adjustHorizontal: position.adjustsHorizontal,
              adjustVertical: position.adjustsVertical,
            );
            setState(() {
              item.cropRect = newRect;
              _normalizeEditingCropState(item);
            });
          },
          onPanEnd: (_) => _isCropHandleGestureActive = false,
          onPanCancel: () => _isCropHandleGestureActive = false,
        ),
      );
    });
  }

  List<Widget> _buildTextResizeViewportOverlay(CollageTextItem item) {
    final viewportBox =
        _viewportStackKey.currentContext?.findRenderObject() as RenderBox?;
    final textBox = _textItemKeys[item.id]?.currentContext?.findRenderObject()
        as RenderBox?;
    if (viewportBox == null || textBox == null || !textBox.hasSize) {
      return const <Widget>[];
    }

    final topLeft = textBox.localToGlobal(Offset.zero, ancestor: viewportBox);
    final bottomRight = textBox.localToGlobal(
        textBox.size.bottomRight(Offset.zero),
        ancestor: viewportBox);
    final rect = Rect.fromPoints(topLeft, bottomRight);

    Widget handle({required bool isLeft}) {
      final center = isLeft ? rect.centerLeft : rect.centerRight;
      return Positioned(
        key: ValueKey(
            'text-resize-handle-${item.id}-${isLeft ? 'left' : 'right'}'),
        left: center.dx - cropHandleHitTargetSize / 2,
        top: center.dy - cropHandleHitTargetSize / 2,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (details) {
              final canvasDelta = localDeltaFromViewportDelta(
                viewportDelta: details.delta,
                localToViewport: _transformationController.value,
              );
              if (isLeft) {
                _resizeTextItemFromLeft(item, canvasDelta.dx);
              } else {
                _resizeTextItemFromRight(item, canvasDelta.dx);
              }
              _scheduleTextResizeOverlayRefresh();
            },
            child: SizedBox.square(
              dimension: cropHandleHitTargetSize,
              child: Center(
                child: Container(
                  width: 3,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(2),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(color: Colors.black54, blurRadius: 2),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return <Widget>[
      handle(isLeft: true),
      handle(isLeft: false),
    ];
  }

  double _rotationToSliderValue(double rotation) {
    const min = -math.pi / 2;
    const max = math.pi / 2;
    return rotation.clamp(min, max);
  }

  double _scaleToSliderValue(double scale) {
    return CollageZoomMath.sliderForScale(
      scale: scale,
      minScale: _minCollageScale,
      maxScale: _maxCollageScale,
    );
  }

  double _sliderValueToScale(double t) {
    return CollageZoomMath.scaleForSlider(
      position: t,
      minScale: _minCollageScale,
      maxScale: _maxCollageScale,
    );
  }

  bool _handleViewZoneHotkeys(KeyDownEvent event) {
    final label = event.logicalKey.keyLabel;
    final digit = int.tryParse(label);
    if (digit == null) return false;
    final index = digit == 0 ? 9 : digit - 1;
    if (index < 0 || index >= _maxViewZones) return false;
    if (HardwareKeyboard.instance.isShiftPressed) {
      if (_showViewZoneOverlay) {
        _setZoneAtIndex(index);
        _closeViewZoneOverlay();
      } else {
        _setZoneAtIndex(index);
      }
      return true;
    }
    if (_viewZones[index] == null) return false;
    if (_showViewZoneOverlay) {
      _closeViewZoneOverlay(applyZoneIndex: index);
    } else {
      _applyViewZone(index);
    }
    return true;
  }

  void _ensureDefaultViewZone() {
    if (_viewZones.any((z) => z != null)) return;
    _setZoneAtIndex(0);
  }

  _ViewZone _captureCurrentViewZone() {
    final translation =
        TransformMath.getTranslation(_transformationController.value);
    final scale = TransformMath.getScale(_transformationController.value);
    return _ViewZone(translation: translation, scale: scale);
  }

  Rect? _currentViewZoneCropRect() {
    _ensureViewZoneState();
    _ViewZone? zone;

    final activeIndex = _activeViewZoneIndex;
    if (activeIndex != null &&
        activeIndex >= 0 &&
        activeIndex < _viewZones.length) {
      zone = _viewZones[activeIndex];
    }

    zone ??= _viewZones.isNotEmpty ? _viewZones.first : null;
    zone ??= _captureCurrentViewZone();

    final rect = _zoneCanvasRect(zone);
    return rect.isEmpty ? null : rect;
  }

  void _addViewZone() {
    final index = _viewZones.indexWhere((z) => z == null);
    if (index == -1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Maximum view zones reached')),
      );
      return;
    }
    _setZoneAtIndex(index);
  }

  void _setZoneAtIndex(int index) {
    if (index < 0 || index >= _maxViewZones) return;
    final zone = _captureCurrentViewZone();
    setState(() {
      _viewZones[index] = zone;
      _activeViewZoneIndex = index;
    });
  }

  void _applyViewZone(int index) {
    if (index < 0 || index >= _viewZones.length) return;
    final zone = _viewZones[index];
    if (zone == null) return;
    _setTransform(
      TransformMath.matrixFromOffsetScale(zone.translation, zone.scale),
    );
    setState(() {
      _activeViewZoneIndex = index;
    });
  }

  void _showViewZonePanel() {
    _ensureDefaultViewZone();
    if (_viewZones.every((z) => z == null)) return;
    _ensureViewZoneState();
    _preViewZoneMatrix = _transformationController.value.clone();
    setState(() => _showViewZoneOverlay = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showViewZoneOverlay) return;
      final containScale = _containScaleForCanvas();
      final focal = _viewportSize().center(Offset.zero);
      if (containScale >= _minCollageScale) {
        _setTransform(_fitCanvasToViewportMatrix());
      } else {
        _zoomToScale(_minCollageScale, focal);
      }
    });
    final state = _scaffoldKey.currentState;
    if (state == null) return;
    final controller = state.showBottomSheet(
      (sheetContext) {
        return StatefulBuilder(
          builder: (context, sheetSetState) {
            return Container(
              color: Colors.black87,
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (int i = 0; i < _maxViewZones; i++)
                    _ViewZoneChip(
                      index: i,
                      isActive: i == _activeViewZoneIndex,
                      color: _viewZoneColors[i % _viewZoneColors.length],
                      isSet: _viewZones[i] != null,
                      onTap: () {
                        if (_viewZones[i] == null) return;
                        _closeViewZoneOverlay(applyZoneIndex: i);
                      },
                      onDelete: () {
                        setState(() {
                          _viewZones[i] = null;
                          if (_activeViewZoneIndex == i) {
                            _activeViewZoneIndex = null;
                          }
                        });
                        sheetSetState(() {});
                      },
                    ),
                ],
              ),
            );
          },
        );
      },
      backgroundColor: Colors.transparent,
      elevation: 0,
    );
    controller.closed.whenComplete(() {
      if (!mounted) return;
      final pendingZoneIndex = _pendingViewZoneIndex;
      final pendingZoom = _pendingZoomMultiplier;
      final shouldApplyZone = _skipViewZoneRestore && pendingZoneIndex != null;
      final restoreMatrix = _preViewZoneMatrix;
      setState(() {
        _showViewZoneOverlay = false;
        _preViewZoneMatrix = null;
        _skipViewZoneRestore = false;
        _pendingViewZoneIndex = null;
        _pendingZoomMultiplier = null;
        _viewZoneSheetController = null;
      });
      if (shouldApplyZone) {
        _applyViewZone(pendingZoneIndex);
      } else {
        if (restoreMatrix != null) {
          _setTransform(restoreMatrix);
        }
        if (pendingZoom != null) {
          _zoomByStep(pendingZoom);
        }
      }
    });
    _viewZoneSheetController = controller;
  }

  void _closeViewZoneOverlay({
    int? applyZoneIndex,
    double? zoomMultiplier,
  }) {
    if (!_showViewZoneOverlay) {
      if (applyZoneIndex != null) {
        _applyViewZone(applyZoneIndex);
      } else if (zoomMultiplier != null) {
        _zoomByStep(zoomMultiplier);
      }
      return;
    }
    setState(() {
      _pendingViewZoneIndex = applyZoneIndex;
      _pendingZoomMultiplier = zoomMultiplier;
      _skipViewZoneRestore = applyZoneIndex != null;
    });
    _viewZoneSheetController?.close();
  }

  void _exitViewZoneOverlay() {
    if (!_showViewZoneOverlay) return;
    _closeViewZoneOverlay();
  }

  Rect _zoneCanvasRect(_ViewZone zone) {
    final viewport = _viewportSize();
    if (viewport.width <= 0 || viewport.height <= 0) return Rect.zero;
    final matrix =
        TransformMath.matrixFromOffsetScale(zone.translation, zone.scale);
    final inv = Matrix4.inverted(matrix);
    final topLeft = inv.transform3(Vector3(0, 0, 0));
    final bottomRight =
        inv.transform3(Vector3(viewport.width, viewport.height, 0));
    return Rect.fromPoints(
      Offset(topLeft.x, topLeft.y),
      Offset(bottomRight.x, bottomRight.y),
    );
  }

  Rect _zoneScreenRect(_ViewZone zone) {
    final canvasRect = _zoneCanvasRect(zone);
    if (canvasRect.isEmpty) return Rect.zero;
    final topLeft = MatrixUtils.transformPoint(
      _transformationController.value,
      canvasRect.topLeft,
    );
    final bottomRight = MatrixUtils.transformPoint(
      _transformationController.value,
      canvasRect.bottomRight,
    );
    return Rect.fromPoints(topLeft, bottomRight);
  }

  void _startViewZoneDrag(int index, Offset screenPos) {
    _draggingViewZoneIndex = index;
    _viewZoneDragLastScreen = screenPos;
  }

  void _updateViewZoneDrag(Offset screenPos) {
    if (_draggingViewZoneIndex == null) return;
    final last = _viewZoneDragLastScreen;
    if (last == null) return;
    final deltaScreen = screenPos - last;
    if (deltaScreen == Offset.zero) return;

    final index = _draggingViewZoneIndex!;
    final zone = _viewZones[index];
    if (zone == null) return;
    final nextTranslation = zone.translation - deltaScreen;

    setState(() {
      _viewZones[index] = _ViewZone(
        translation: nextTranslation,
        scale: zone.scale,
      );
      _viewZoneDragLastScreen = screenPos;
    });
  }

  void _endViewZoneDrag() {
    _draggingViewZoneIndex = null;
    _viewZoneDragLastScreen = null;
  }

  void _startViewZoneResize(int index, Offset screenPos) {
    final zone = _viewZones[index];
    if (zone == null) return;
    _resizingViewZoneIndex = index;
    _viewZoneResizeStartScreenPos = screenPos;
    _viewZoneResizeStartScreenRect = _zoneScreenRect(zone);
    _viewZoneResizeAnchorTopLeft = _zoneCanvasRect(zone).topLeft;
    _viewZoneResizeStartScale = zone.scale;
  }

  void _updateViewZoneResize(Offset screenPos) {
    final index = _resizingViewZoneIndex;
    final startPos = _viewZoneResizeStartScreenPos;
    final startRect = _viewZoneResizeStartScreenRect;
    final anchor = _viewZoneResizeAnchorTopLeft;
    final startScale = _viewZoneResizeStartScale;
    if (index == null ||
        startPos == null ||
        startRect == null ||
        anchor == null ||
        startScale == null) {
      return;
    }
    final delta = screenPos - startPos;
    if (delta == Offset.zero) return;

    final nextWidth = math.max(40.0, startRect.width + delta.dx);
    final nextHeight = math.max(40.0, startRect.height + delta.dy);
    final factorW = nextWidth / startRect.width;
    final factorH = nextHeight / startRect.height;
    final factor = math.max(factorW, factorH);
    if (factor <= 0) return;

    final nextScale = (startScale / factor).clamp(0.001, _maxCollageScale);
    final nextTranslation = Offset(
      -anchor.dx * nextScale,
      -anchor.dy * nextScale,
    );

    setState(() {
      _viewZones[index] = _ViewZone(
        translation: nextTranslation,
        scale: nextScale,
      );
    });
  }

  void _endViewZoneResize() {
    _resizingViewZoneIndex = null;
    _viewZoneResizeStartScreenPos = null;
    _viewZoneResizeStartScreenRect = null;
    _viewZoneResizeAnchorTopLeft = null;
    _viewZoneResizeStartScale = null;
  }

  Rect _getItemScreenRect(CollagePhotoState item) {
    final canvasBounds = _itemVisualLocalBounds(item).shift(item.offset);
    final screenBounds = MatrixUtils.transformRect(
      _transformationController.value,
      canvasBounds,
    );
    final topInset = isMobilePlatform && !_isFullscreen
        ? MediaQuery.of(context).padding.top
        : 0.0;
    return screenBounds.shift(Offset(0, topInset));
  }

  Rect _itemVisualLocalBounds(CollagePhotoState item) {
    return photoVisualBounds(
      width: item.baseWidth * item.scale,
      height: item.baseHeight * item.scale,
      cropRect: item.cropRect,
      rotation: item.rotation,
      flipX: item.flipX,
    );
  }

  List<Widget> _buildViewZoneHandles() {
    const double visualSize = 18;
    const double hitTargetSize = 44;
    final widgets = <Widget>[];
    for (int i = 0; i < _viewZones.length; i++) {
      final zone = _viewZones[i];
      if (zone == null) continue;
      final rect = _canvasRectToScreen(_zoneCanvasRect(zone));
      if (rect.isEmpty) continue;
      final color = _viewZoneColors.isEmpty
          ? Colors.white
          : _viewZoneColors[i % _viewZoneColors.length];
      widgets.add(
        Positioned(
          left: rect.right - hitTargetSize / 2,
          top: rect.top - hitTargetSize / 2,
          child: GestureDetector(
            key: ValueKey('view-zone-move-handle-$i'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) => _startViewZoneDrag(i, d.globalPosition),
            onPanUpdate: (d) => _updateViewZoneDrag(d.globalPosition),
            onPanEnd: (_) => _endViewZoneDrag(),
            child: SizedBox.square(
              dimension: hitTargetSize,
              child: Center(
                child: Container(
                  width: visualSize,
                  height: visualSize,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1),
                  ),
                  child: const Icon(
                    Icons.drag_indicator,
                    size: 12,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      widgets.add(
        Positioned(
          left: rect.center.dx - hitTargetSize / 2,
          top: rect.bottom - hitTargetSize / 2,
          child: GestureDetector(
            key: ValueKey('view-zone-resize-handle-$i'),
            behavior: HitTestBehavior.opaque,
            onPanStart: (d) => _startViewZoneResize(i, d.globalPosition),
            onPanUpdate: (d) => _updateViewZoneResize(d.globalPosition),
            onPanEnd: (_) => _endViewZoneResize(),
            child: SizedBox.square(
              dimension: hitTargetSize,
              child: Center(
                child: Container(
                  width: visualSize,
                  height: visualSize,
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.9),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1),
                  ),
                  child: const Icon(
                    Icons.open_in_full,
                    size: 12,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return widgets;
  }

  String _resolvePhotoPath(Photo photo) {
    if (photo.path.isNotEmpty) {
      final direct = File(photo.path);
      if (direct.existsSync()) return photo.path;
    }
    return PhotoPathHelper().getFullPath(photo.fileName);
  }

  Widget _buildVideoControlsViewportOverlay(
    CollagePhotoState item,
    VideoUi uiState,
  ) {
    final rect = _getItemScreenRect(item);
    if (rect.isEmpty) return const SizedBox.shrink();

    final isActive =
        _activeItemIndex != null && _items.indexOf(item) == _activeItemIndex;
    final visible = (_videoHover[item.id] == true) ||
        (_controlsHover[item.id] == true) ||
        item.isEditing ||
        isActive;

    return Positioned(
      left: rect.left,
      top: rect.bottom - _videoControlsHeight,
      width: rect.width,
      child: Builder(
        builder: (context) {
          final baseVisible = (_videoHover[item.id] == true) ||
              (_controlsHover[item.id] == true) ||
              item.isEditing ||
              isActive;
          final controlsHover = _controlsHover[item.id] == true;
          final show = baseVisible || controlsHover;

          return MouseRegion(
            onEnter: (_) => setState(() => _controlsHover[item.id] = true),
            onExit: (_) => setState(() => _controlsHover[item.id] = false),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 150),
              opacity: show ? 1.0 : 0.0,
              child: IgnorePointer(
                ignoring: !show,
                child: Material(
                  type: MaterialType.transparency,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black45, Colors.transparent],
                      ),
                    ),
                    child: VideoControls(
                      startFrac: uiState.startFrac,
                      endFrac: uiState.endFrac,
                      positionFrac: uiState.posFrac,
                      volume: uiState.volume,
                      speed: uiState.speed,
                      onSeekFrac: (f) => setState(() {
                        uiState.posFrac = f.clamp(0.0, 1.0);
                        uiState.seekRequestId++;
                      }),
                      onChangeRange: (rv) => setState(() {
                        uiState.startFrac = rv.start;
                        uiState.endFrac = rv.end;
                      }),
                      onChangeVolume: (v) => setState(() => uiState.volume = v),
                      onChangeSpeed: (s) => setState(() => uiState.speed = s),
                      totalDuration: uiState.duration,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRotationSliderViewportOverlay(CollagePhotoState item) {
    final rect = _getItemScreenRect(item);
    if (rect.isEmpty) return const SizedBox.shrink();

    final sliderWidth = (rect.width * 0.9).clamp(80.0, 160.0);

    return Positioned(
      left: rect.left + (rect.width - sliderWidth) / 2,
      top: rect.bottom + 6,
      width: sliderWidth,
      child: _RotationSlider(
        width: sliderWidth,
        value: _rotationToSliderValue(item.rotation),
        onChanged: (v) => setState(() => item.rotation = v),
      ),
    );
  }

  @override
  void dispose() {
    _embeddedSaveDebounce?.cancel();
    // Leaving a fullscreen collage by navigation/disposal must restore the
    // shared macOS window chrome. Otherwise the next screen inherits hidden
    // traffic-light buttons until the whole process is restarted.
    unawaited(_restoreDesktopWindowChrome());
    if (_embeddedAutosaveGate.canSave &&
        widget.embeddedInConcept &&
        widget.onEmbeddedChanged != null) {
      unawaited(widget.onEmbeddedChanged!(_buildEmbeddedSnapshot()));
    }
    if (isMobilePlatform && _isFullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      WakelockPlus.disable();
    }
    if (isMobilePlatform && _isIOSLandscape) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
    }
    _importService?.unregisterCollageHandler(_handleImportedPhotos);
    _importService?.unregisterCollageTextHandler(_handlePastedText);
    _cancelArrowRepeat();
    _cancelApproximateFrameRepeat();
    _mobileCanvasJoystickTimer?.cancel();
    _transformationController.removeListener(_handleTransformChanged);
    _transformationController.dispose();
    _overviewScrollController.dispose();
    _textEditingController.dispose();
    _textFocusNode.dispose();
    _focusNode.removeListener(_handleCollageFocusChanged);
    _focusNode.dispose();

    // Dispose video controllers safely
    for (final ui in _videoStates.values) {
      ui.disposeControllerIfAny(force: true);
    }

    super.dispose();
  }
}

////////////////////////////////////////////////////////////////
/// SECTION: Painters
////////////////////////////////////////////////////////////////

class _CropBorderPainter extends CustomPainter {
  final double strokeWidth;

  const _CropBorderPainter({required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawRect(r, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _DrawingSelectionPainter extends CustomPainter {
  final Rect rect;
  final bool hasSelection;
  final double strokeWidth;

  const _DrawingSelectionPainter({
    required this.rect,
    required this.hasSelection,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final normalized = Rect.fromLTRB(
      math.min(rect.left, rect.right),
      math.min(rect.top, rect.bottom),
      math.max(rect.left, rect.right),
      math.max(rect.top, rect.bottom),
    );
    if (normalized.width < 1 || normalized.height < 1) return;

    final color = hasSelection ? Colors.lightBlueAccent : Colors.white;
    canvas.drawRect(
      normalized,
      Paint()
        ..color = color.withValues(alpha: 0.08)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      normalized,
      Paint()
        ..color = color.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
  }

  @override
  bool shouldRepaint(covariant _DrawingSelectionPainter oldDelegate) {
    return oldDelegate.rect != rect ||
        oldDelegate.hasSelection != hasSelection ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _ViewZonesPainter extends CustomPainter {
  final List<_ViewZone?> zones;
  final List<Color> colors;
  final Size viewportSize;
  final double strokeWidth;

  const _ViewZonesPainter({
    required this.zones,
    required this.colors,
    required this.viewportSize,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (zones.isEmpty) return;
    for (int i = 0; i < zones.length; i++) {
      final zone = zones[i];
      if (zone == null) continue;
      final color = colors.isEmpty ? Colors.white : colors[i % colors.length];
      final rect = _canvasRectForZone(zone, viewportSize);
      if (rect.isEmpty) continue;
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawRect(rect, paint);
    }
  }

  Rect _canvasRectForZone(_ViewZone zone, Size viewport) {
    if (viewport.width <= 0 || viewport.height <= 0) return Rect.zero;
    final matrix =
        TransformMath.matrixFromOffsetScale(zone.translation, zone.scale);
    final inv = Matrix4.inverted(matrix);
    final topLeft = inv.transform3(Vector3(0, 0, 0));
    final bottomRight =
        inv.transform3(Vector3(viewport.width, viewport.height, 0));
    return Rect.fromPoints(
      Offset(topLeft.x, topLeft.y),
      Offset(bottomRight.x, bottomRight.y),
    );
  }

  @override
  bool shouldRepaint(covariant _ViewZonesPainter oldDelegate) {
    return oldDelegate.zones != zones ||
        oldDelegate.colors != colors ||
        oldDelegate.viewportSize != viewportSize ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}

class _RotationSlider extends StatefulWidget {
  static const double _min = -math.pi / 2;
  static const double _max = math.pi / 2;

  final double value;
  final double width;
  final ValueChanged<double> onChanged;

  const _RotationSlider({
    super.key,
    required this.width,
    required this.value,
    required this.onChanged,
  });

  @override
  State<_RotationSlider> createState() => _RotationSliderState();
}

class _RotationSliderState extends State<_RotationSlider> {
  bool _isDragging = false;
  double _lastValue = 0.0;

  @override
  void didUpdateWidget(covariant _RotationSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    _lastValue = widget.value;
  }

  @override
  Widget build(BuildContext context) {
    final sliderTheme = SliderTheme.of(context).copyWith(
      trackHeight: 2,
      activeTrackColor: Colors.white,
      inactiveTrackColor: Colors.white,
      thumbColor: Colors.white70,
      overlayColor: Colors.transparent,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
      overlayShape: SliderComponentShape.noOverlay,
    );

    final angleDeg = (_lastValue * 180 / math.pi).round();

    return SizedBox(
      width: widget.width,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          if (_isDragging)
            Positioned(
              top: -16,
              child: Text(
                '$angleDeg°',
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.35),
              borderRadius: BorderRadius.circular(999),
            ),
            child: SliderTheme(
              data: sliderTheme,
              child: Slider(
                min: _RotationSlider._min,
                max: _RotationSlider._max,
                value: widget.value
                    .clamp(_RotationSlider._min, _RotationSlider._max),
                onChangeStart: (v) => setState(() => _isDragging = true),
                onChangeEnd: (v) => setState(() => _isDragging = false),
                onChanged: (v) {
                  setState(() => _lastValue = v);
                  widget.onChanged(v);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewZone {
  final Offset translation;
  final double scale;

  const _ViewZone({
    required this.translation,
    required this.scale,
  });
}

class _DrawingBrushPoint {
  final Offset offset;
  final double width;

  const _DrawingBrushPoint(this.offset, this.width);
}

enum _DrawingUndoType {
  addStroke,
  moveStrokes,
  restoreStrokes,
}

class _DrawingUndoEntry {
  const _DrawingUndoEntry._({
    required this.type,
    this.strokeId,
    this.pointValuesByStrokeId = const <String, List<double>>{},
    this.strokes = const <CollageDrawingStroke>[],
  });

  final _DrawingUndoType type;
  final String? strokeId;
  final Map<String, List<double>> pointValuesByStrokeId;
  final List<CollageDrawingStroke> strokes;

  factory _DrawingUndoEntry.addStroke(String strokeId) {
    return _DrawingUndoEntry._(
      type: _DrawingUndoType.addStroke,
      strokeId: strokeId,
    );
  }

  factory _DrawingUndoEntry.moveStrokes(
    Map<String, List<double>> pointValuesByStrokeId,
  ) {
    return _DrawingUndoEntry._(
      type: _DrawingUndoType.moveStrokes,
      pointValuesByStrokeId: {
        for (final entry in pointValuesByStrokeId.entries)
          entry.key: List<double>.of(entry.value),
      },
    );
  }

  factory _DrawingUndoEntry.restoreStrokes(
    List<CollageDrawingStroke> strokes,
  ) {
    return _DrawingUndoEntry._(
      type: _DrawingUndoType.restoreStrokes,
      strokes: strokes,
    );
  }
}

class _ViewZoneChip extends StatelessWidget {
  final int index;
  final bool isActive;
  final Color color;
  final bool isSet;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _ViewZoneChip({
    required this.index,
    required this.isActive,
    required this.color,
    required this.isSet,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final label = index == 9 ? '0' : '${index + 1}';
    return InkWell(
      onTap: isSet ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: Tooltip(
        message: isSet ? '' : 'Shift+$label to add',
        preferBelow: false,
        waitDuration: const Duration(milliseconds: 300),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: isSet
                ? ((isActive && isSet)
                    ? color.withOpacity(0.35)
                    : Colors.white10)
                : Colors.grey.shade800,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSet
                  ? ((isActive && isSet) ? color : Colors.white24)
                  : Colors.white12,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: isSet ? Colors.white : Colors.white54,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (isSet) ...[
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onDelete,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child:
                        const Icon(Icons.close, size: 12, color: Colors.white),
                  ),
                ),
              ],
            ],
          ),
          foregroundDecoration: isSet
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: color, width: 2),
                )
              : null,
        ),
      ),
    );
  }
}

class _ViewZoneAddChip extends StatelessWidget {
  final int nextIndex;
  final VoidCallback onTap;

  const _ViewZoneAddChip({
    required this.nextIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final label = '+${nextIndex + 1}';
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white12,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white24),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _InstaCarouselSelectionPainter extends CustomPainter {
  const _InstaCarouselSelectionPainter({
    required this.screenRect,
    required this.sliceCount,
  });

  final Rect screenRect;
  final int sliceCount;

  @override
  void paint(Canvas canvas, Size size) {
    if (screenRect.isEmpty) {
      final textPainter = TextPainter(
        text: const TextSpan(
          text: 'Drag to select carousel area',
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      textPainter.paint(canvas, const Offset(18, 18));
      return;
    }

    final overlayPaint = Paint()..color = Colors.black.withValues(alpha: 0.32);
    final selectionPath = Path()..addRect(screenRect);
    final overlayPath = Path()
      ..addRect(Offset.zero & size)
      ..addPath(selectionPath, Offset.zero)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(overlayPath, overlayPaint);

    final fillPaint = Paint()..color = Colors.white.withValues(alpha: 0.045);
    canvas.drawRect(screenRect, fillPaint);

    final borderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.86)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRect(screenRect, borderPaint);

    final handlePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    final handleShadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;
    const handleLength = 22.0;
    final handleCorner = screenRect.bottomRight;
    final handleHorizontalStart = Offset(
      handleCorner.dx - handleLength,
      handleCorner.dy,
    );
    final handleVerticalStart = Offset(
      handleCorner.dx,
      handleCorner.dy - handleLength,
    );
    canvas.drawLine(handleHorizontalStart, handleCorner, handleShadowPaint);
    canvas.drawLine(handleVerticalStart, handleCorner, handleShadowPaint);
    canvas.drawLine(handleHorizontalStart, handleCorner, handlePaint);
    canvas.drawLine(handleVerticalStart, handleCorner, handlePaint);

    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.52)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    const targetSliceAspect = 4 / 5;
    final sliceWidth = screenRect.height * targetSliceAspect;
    for (var i = 1; i <= sliceCount; i++) {
      final x = screenRect.left + sliceWidth * i;
      if (x <= screenRect.left || x > screenRect.right) continue;
      canvas.drawLine(
        Offset(x, screenRect.top),
        Offset(x, screenRect.bottom),
        gridPaint,
      );
    }

    final label = '$sliceCount frames';
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelRect = Rect.fromLTWH(
      screenRect.left + 8,
      screenRect.top + 8,
      textPainter.width + 14,
      textPainter.height + 8,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(labelRect, const Radius.circular(999)),
      Paint()..color = Colors.black.withValues(alpha: 0.62),
    );
    textPainter.paint(
      canvas,
      Offset(labelRect.left + 7, labelRect.top + 4),
    );
  }

  @override
  bool shouldRepaint(covariant _InstaCarouselSelectionPainter oldDelegate) {
    return oldDelegate.screenRect != screenRect ||
        oldDelegate.sliceCount != sliceCount;
  }
}

class _HoverAware extends StatefulWidget {
  final Widget Function(bool hovered) builder;

  const _HoverAware({required this.builder});

  @override
  State<_HoverAware> createState() => _HoverAwareState();
}

class _HoverAwareState extends State<_HoverAware> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: widget.builder(_hovered),
    );
  }
}
