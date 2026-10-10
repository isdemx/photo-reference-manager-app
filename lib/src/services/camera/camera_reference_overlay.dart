import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as image;
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';

/// Display-only treatments for a Concept reference in the camera viewfinder.
///
/// The variants are deliberately generated once when the user changes a mode,
/// rather than executing image work from the preview build loop. None of them
/// mutate the source Photo or are ever written into a captured still.
enum CameraReferenceOverlayMode { color, blackAndWhite, contrast, edges }

extension CameraReferenceOverlayModeX on CameraReferenceOverlayMode {
  String get label => switch (this) {
        CameraReferenceOverlayMode.color => 'Color',
        CameraReferenceOverlayMode.blackAndWhite => 'B&W',
        CameraReferenceOverlayMode.contrast => 'Contrast',
        CameraReferenceOverlayMode.edges => 'Edges',
      };
}

/// Normalised user adjustment applied on top of a Concept reference frame.
///
/// Offset is relative to the visible guide: 1.0 moves by one guide width or
/// height. That keeps the adjustment stable across camera resolutions and
/// lets C14 use one coordinate space for a frozen clean still and its overlay.
class CameraOverlayTransform {
  const CameraOverlayTransform({
    this.scale = 1,
    this.offsetX = 0,
    this.offsetY = 0,
  }) : assert(scale > 0);

  final double scale;
  final double offsetX;
  final double offsetY;

  CameraOverlayTransform copyWith({
    double? scale,
    double? offsetX,
    double? offsetY,
  }) =>
      CameraOverlayTransform(
        scale: scale ?? this.scale,
        offsetX: offsetX ?? this.offsetX,
        offsetY: offsetY ?? this.offsetY,
      );
}

/// Exact presentation geometry shared with the Concept reference gallery.
///
/// Keep this calculation here rather than approximating frame crop/alignment
/// in the camera. The persisted frame is applied as:
/// `translate((offset + cropCenter) * extent * .25)` then
/// `scale(frame.scale * cropScale)`, exactly as `_FramedReferenceImage` does.
/// C14's extra [CameraOverlayTransform] is deliberately applied on top.
class CameraReferenceFrameGeometry {
  const CameraReferenceFrameGeometry({
    required this.scale,
    required this.translationFactorX,
    required this.translationFactorY,
  });

  final double scale;
  final double translationFactorX;
  final double translationFactorY;

  factory CameraReferenceFrameGeometry.fromFrame(CameraReferenceFrame? frame) {
    if (frame == null) {
      return const CameraReferenceFrameGeometry(
        scale: 1,
        translationFactorX: 0,
        translationFactorY: 0,
      );
    }
    final cropWidth = frame.cropRight - frame.cropLeft;
    final cropHeight = frame.cropBottom - frame.cropTop;
    final cropScale = 1 / (cropWidth < cropHeight ? cropWidth : cropHeight);
    final cropCenterX = (frame.cropLeft + frame.cropRight - 1) * .5;
    final cropCenterY = (frame.cropTop + frame.cropBottom - 1) * .5;
    return CameraReferenceFrameGeometry(
      scale: frame.scale * cropScale,
      translationFactorX: (frame.offsetX + cropCenterX) * .25,
      translationFactorY: (frame.offsetY + cropCenterY) * .25,
    );
  }
}

/// A decoded display image. The object is transient and belongs to the
/// viewfinder only; it is never a persistence model.
class CameraReferenceOverlayImage {
  const CameraReferenceOverlayImage(this.provider);

  final ImageProvider<Object> provider;
}

typedef CameraReferenceOverlayLoader = Future<CameraReferenceOverlayImage?>
    Function(CameraReferenceContext context, CameraReferenceOverlayMode mode);

/// A per-viewfinder cache. A source is decoded/prepared once per mode; callers
/// invalidate its small context namespace if that source is replaced.
class CameraReferenceOverlayCache {
  CameraReferenceOverlayCache({CameraReferenceOverlayLoader? loader})
      : _loader = loader ?? loadCameraReferenceOverlay;

  final CameraReferenceOverlayLoader _loader;
  final Map<String, Future<CameraReferenceOverlayImage?>> _entries =
      <String, Future<CameraReferenceOverlayImage?>>{};

  Future<CameraReferenceOverlayImage?> load(
    CameraReferenceContext context,
    CameraReferenceOverlayMode mode,
  ) {
    final key = _key(context, mode);
    return _entries.putIfAbsent(key, () async {
      final rendered = await _loader(context, mode);
      // Keep a successful render and a known-unavailable result. Failed
      // decodes are also represented as null; explicit invalidate/retry is
      // always available when the source later changes.
      return rendered;
    });
  }

  void invalidate(CameraReferenceContext context) {
    final prefix = _contextKey(context);
    _entries.removeWhere((key, _) => key.startsWith(prefix));
  }

  static String _key(
    CameraReferenceContext context,
    CameraReferenceOverlayMode mode,
  ) =>
      '${_contextKey(context)}|${mode.name}';

  static String _contextKey(CameraReferenceContext context) {
    final frame = context.initialFrame;
    return '${context.conceptId}\u0000${context.referenceId}\u0000${context.photoId}\u0000${context.sourcePath ?? ''}'
        '\u0000${frame?.cropLeft}\u0000${frame?.cropTop}\u0000${frame?.cropRight}\u0000${frame?.cropBottom}'
        '\u0000${frame?.scale}\u0000${frame?.offsetX}\u0000${frame?.offsetY}';
  }
}

/// Production image preparation for C14's overlay modes.
///
/// A missing or undecodable file returns null rather than leaking a broken
/// `Image.file` exception into the camera. Processed bytes stay in memory and
/// get replaced only on a source/mode change.
Future<CameraReferenceOverlayImage?> loadCameraReferenceOverlay(
  CameraReferenceContext context,
  CameraReferenceOverlayMode mode,
) async {
  final path = context.sourcePath;
  if (path == null || path.isEmpty) return null;
  final file = File(path);
  try {
    if (!await file.exists()) return null;
    if (mode == CameraReferenceOverlayMode.color) {
      return CameraReferenceOverlayImage(FileImage(file));
    }
    final bytes = await file.readAsBytes();
    final rendered = await renderCameraReferenceOverlayBytes(bytes, mode);
    if (rendered == null) return null;
    return CameraReferenceOverlayImage(
      MemoryImage(rendered),
    );
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  } catch (_) {
    // Unsupported RAW/codec data is not a camera failure. The unobtrusive
    // unavailable state leaves the live viewfinder usable.
    return null;
  }
}

/// Runs expensive decode/filter/encode work off the UI isolate. 1600 px is a
/// deliberately generous viewfinder-resolution cap: it is sharp enough for a
/// full-screen reference while avoiding a full-resolution RAW/JPEG transform
/// competing with a live camera preview.
Future<Uint8List?> renderCameraReferenceOverlayBytes(
  Uint8List bytes,
  CameraReferenceOverlayMode mode,
) =>
    compute(
        _renderCameraReferenceOverlayBytes, _OverlayRenderRequest(bytes, mode));

class _OverlayRenderRequest {
  const _OverlayRenderRequest(this.bytes, this.mode);

  final Uint8List bytes;
  final CameraReferenceOverlayMode mode;
}

Uint8List? _renderCameraReferenceOverlayBytes(_OverlayRenderRequest request) {
  final decoded = image.decodeImage(request.bytes);
  if (decoded == null) return null;
  image.Image rendered = image.Image.from(decoded);
  const maxDimension = 1600;
  final largest =
      rendered.width > rendered.height ? rendered.width : rendered.height;
  if (largest > maxDimension) {
    rendered = rendered.width >= rendered.height
        ? image.copyResize(rendered, width: maxDimension)
        : image.copyResize(rendered, height: maxDimension);
  }
  switch (request.mode) {
    case CameraReferenceOverlayMode.color:
      break;
    case CameraReferenceOverlayMode.blackAndWhite:
      image.grayscale(rendered);
    case CameraReferenceOverlayMode.contrast:
      image.contrast(rendered, contrast: 175);
    case CameraReferenceOverlayMode.edges:
      image.grayscale(rendered);
      image.sobel(rendered, amount: 1.35);
  }
  return Uint8List.fromList(image.encodePng(rendered));
}
