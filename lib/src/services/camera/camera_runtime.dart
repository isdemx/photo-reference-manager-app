import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:permission_handler/permission_handler.dart';

/// The optional Concept reference passed from the shared photo viewer.
///
/// It deliberately contains no rendered overlay state. C14 owns overlay
/// rendering and frozen-frame transforms; C12 only carries a stable identity
/// into the live camera session.
class CameraReferenceContext {
  const CameraReferenceContext({
    required this.conceptId,
    required this.referenceId,
    required this.photoId,
    this.sourcePath,
    this.initialFrame,
  });

  final String conceptId;
  final String referenceId;
  final String photoId;

  /// The source is carried as context rather than copied into a camera cache.
  /// C14 resolves and draws it transiently; C13 never writes or transforms the
  /// original Photo.
  final String? sourcePath;

  /// Presentation metadata captured from the Concept reference. It is kept
  /// camera-domain shaped to avoid coupling the runtime layer to Hive/domain
  /// objects and gives the overlay an exact starting composition in C14.
  final CameraReferenceFrame? initialFrame;
}

class CameraReferenceFrame {
  const CameraReferenceFrame({
    required this.cropLeft,
    required this.cropTop,
    required this.cropRight,
    required this.cropBottom,
    required this.scale,
    required this.offsetX,
    required this.offsetY,
  });

  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final double scale;
  final double offsetX;
  final double offsetY;
}

enum CameraAccessStatus {
  granted,
  denied,
  permanentlyDenied,
  restricted,
  unsupported,
  noCamera,
  interrupted,
  error,
}

/// FOV values are intentionally optional.
///
/// Flutter's cross-platform camera API exposes actual modules and zoom ranges,
/// but not calibrated physical focal length/FOV. Inventing a universal iPhone
/// or Android focal length here would make a false promise to photographers.
/// C13 can enable a lens only after a platform calibration provider supplies a
/// measured value for this specific module.
class CameraFovCalibration {
  const CameraFovCalibration.unavailable([
    String unavailableReason =
        'This camera module has no calibrated field-of-view data.',
  ])  : horizontalDegrees = null,
        verticalDegrees = null,
        minimumEquivalentFocalLengthMm = null,
        maximumEquivalentFocalLengthMm = null,
        deviceModel = null,
        source = null,
        reason = unavailableReason;

  const CameraFovCalibration.calibrated({
    required double this.horizontalDegrees,
    required double this.verticalDegrees,
    required double this.minimumEquivalentFocalLengthMm,
    required double this.maximumEquivalentFocalLengthMm,
    required String this.deviceModel,
    required String this.source,
  })  : assert(horizontalDegrees > 0 && horizontalDegrees < 180),
        assert(verticalDegrees > 0 && verticalDegrees < 180),
        assert(minimumEquivalentFocalLengthMm > 0),
        assert(
            maximumEquivalentFocalLengthMm >= minimumEquivalentFocalLengthMm),
        reason = null;

  final double? horizontalDegrees;
  final double? verticalDegrees;

  /// Measured 35 mm full-frame-equivalent *optical module* range.
  ///
  /// Controller zoom is deliberately not folded into this range. A digital
  /// crop can be useful, but it is not a second calibrated optical focal
  /// length and C13 must not present it as one.
  final double? minimumEquivalentFocalLengthMm;
  final double? maximumEquivalentFocalLengthMm;
  final String? deviceModel;
  final String? source;
  final String? reason;

  bool get isCalibrated =>
      horizontalDegrees != null &&
      verticalDegrees != null &&
      minimumEquivalentFocalLengthMm != null &&
      maximumEquivalentFocalLengthMm != null;

  /// C13 must only expose a film focal length when this physical module can
  /// frame it using the calibrated optical module. The lower bound prevents
  /// promising a view wider than hardware and the upper bound never expands
  /// from digital preview zoom.
  bool supportsFilmFocalLength(double focalLengthMm) =>
      isCalibrated &&
      focalLengthMm >= minimumEquivalentFocalLengthMm! &&
      focalLengthMm <= maximumEquivalentFocalLengthMm!;

  List<double> supportedFilmFocalLengths(Iterable<double> focalLengths) =>
      focalLengths.where(supportsFilmFocalLength).toList(growable: false);

  CameraFovCalibration withZoomRange({
    required double minimumZoom,
    required double maximumZoom,
  }) {
    // Kept as a compatibility seam for the C12 runtime construction path.
    // Zoom capability remains on [CameraModuleCapabilities], where callers
    // can label any later approximation explicitly instead of widening this
    // measured calibration.
    return this;
  }
}

/// Raw calibration measured by the native camera stack for one exact module.
/// The `moduleName` is the same stable native identifier exposed by `camera`:
/// Android Camera2 camera ID or iOS AVCaptureDevice unique ID.
class CameraModuleCalibrationRecord {
  const CameraModuleCalibrationRecord({
    required this.moduleName,
    required this.calibration,
  });

  final String moduleName;
  final CameraFovCalibration calibration;

  factory CameraModuleCalibrationRecord.fromPlatformMap(
    Map<Object?, Object?> value,
  ) {
    final moduleName = value['moduleName'];
    final horizontalDegrees = _asDouble(value['horizontalDegrees']);
    final verticalDegrees = _asDouble(value['verticalDegrees']);
    final minimumEquivalent =
        _asDouble(value['minimumEquivalentFocalLengthMm']);
    final maximumEquivalent =
        _asDouble(value['maximumEquivalentFocalLengthMm']);
    final deviceModel = value['deviceModel'];
    final source = value['source'];
    if (moduleName is! String ||
        horizontalDegrees == null ||
        verticalDegrees == null ||
        minimumEquivalent == null ||
        maximumEquivalent == null ||
        deviceModel is! String ||
        source is! String) {
      throw const FormatException('Invalid native camera calibration record.');
    }
    return CameraModuleCalibrationRecord(
      moduleName: moduleName,
      calibration: CameraFovCalibration.calibrated(
        horizontalDegrees: horizontalDegrees,
        verticalDegrees: verticalDegrees,
        minimumEquivalentFocalLengthMm: minimumEquivalent,
        maximumEquivalentFocalLengthMm: maximumEquivalent,
        deviceModel: deviceModel,
        source: source,
      ),
    );
  }

  static double? _asDouble(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}

abstract class CameraCalibrationProvider {
  Future<Map<String, CameraFovCalibration>> readCalibrations();
}

/// Native Camera2/AVFoundation measurements. A missing channel, an old OS, or
/// incomplete metadata deliberately yields no calibration rather than guessed
/// focal lengths.
class NativeCameraCalibrationProvider implements CameraCalibrationProvider {
  const NativeCameraCalibrationProvider({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('refma/camera_capabilities');

  final MethodChannel _channel;

  @override
  Future<Map<String, CameraFovCalibration>> readCalibrations() async {
    try {
      final records = await _channel.invokeMethod<List<Object?>>(
        'getModuleCalibrations',
      );
      if (records == null) return const <String, CameraFovCalibration>{};
      final result = <String, CameraFovCalibration>{};
      for (final value in records) {
        if (value is! Map<Object?, Object?>) continue;
        try {
          final record = CameraModuleCalibrationRecord.fromPlatformMap(value);
          result[record.moduleName] = record.calibration;
        } on FormatException {
          // A single malformed device record must not turn unknown hardware
          // into a fabricated calibration or block the remaining modules.
        }
      }
      return result;
    } on MissingPluginException {
      return const <String, CameraFovCalibration>{};
    } on PlatformException {
      return const <String, CameraFovCalibration>{};
    }
  }
}

class CameraModuleCapabilities {
  const CameraModuleCapabilities({
    required this.id,
    required this.label,
    required this.lensDirection,
    required this.sensorOrientation,
    this.minZoom,
    this.maxZoom,
    this.fovCalibration = const CameraFovCalibration.unavailable(),
  });

  /// Stable only for the lifetime of the current device session.
  final String id;
  final String label;
  final CameraLensDirection lensDirection;
  final int sensorOrientation;
  final double? minZoom;
  final double? maxZoom;
  final CameraFovCalibration fovCalibration;

  CameraModuleCapabilities copyWith({
    double? minZoom,
    double? maxZoom,
    CameraFovCalibration? fovCalibration,
  }) =>
      CameraModuleCapabilities(
        id: id,
        label: label,
        lensDirection: lensDirection,
        sensorOrientation: sensorOrientation,
        minZoom: minZoom ?? this.minZoom,
        maxZoom: maxZoom ?? this.maxZoom,
        fovCalibration: fovCalibration ?? this.fovCalibration,
      );
}

abstract class CameraPreviewSession {
  CameraModuleCapabilities get capabilities;
  Widget buildPreview();
  Future<void> dispose();
}

/// Optional capability exposed by camera sessions that can apply a calibrated
/// C13 film-lens choice to the live preview. Keeping this separate preserves
/// the small fake sessions used by lifecycle tests and makes an unavailable
/// zoom implementation a graceful UI limitation rather than a fake FOV.
abstract class CameraZoomPreviewSession implements CameraPreviewSession {
  Future<void> setZoomLevel(double zoomLevel);
}

/// A clean, temporary still produced by the active preview session.
///
/// This is intentionally only a file path. C14 may paint it while the
/// viewfinder is frozen, but it must not add it to Refma or the system gallery;
/// C15 owns those explicit persistence paths.
class CameraCapturedStill {
  const CameraCapturedStill({required this.path, this.previewImage});

  final String path;

  /// Test/runtime preview seam. Production capture leaves this null and C14
  /// decodes [path]; callers that already own an in-memory preview can avoid a
  /// redundant file decode without changing what C15 eventually persists.
  final ImageProvider? previewImage;
}

/// Optional capture capability. Keeping it separate from [CameraPreviewSession]
/// preserves C12's lightweight lifecycle fakes and makes an unavailable shutter
/// an honest UI state rather than a fake screenshot.
abstract class CameraStillCaptureSession implements CameraPreviewSession {
  Future<CameraCapturedStill> captureCleanStill();
}

abstract class CameraRuntime {
  Future<CameraAccessStatus> requestAccess();
  Future<List<CameraModuleCapabilities>> discoverModules();
  Future<CameraPreviewSession> start(CameraModuleCapabilities module);
}

class CameraRuntimeException implements Exception {
  const CameraRuntimeException(this.status, this.message);

  final CameraAccessStatus status;
  final String message;

  @override
  String toString() => message;
}

/// Production adapter around the camera plugin. Tests and unsupported desktop
/// surfaces can inject a small fake [CameraRuntime] instead.
class CameraPluginRuntime implements CameraRuntime {
  CameraPluginRuntime({CameraCalibrationProvider? calibrationProvider})
      : _calibrationProvider =
            calibrationProvider ?? const NativeCameraCalibrationProvider();

  final Map<String, CameraDescription> _descriptions =
      <String, CameraDescription>{};
  final CameraCalibrationProvider _calibrationProvider;

  @override
  Future<CameraAccessStatus> requestAccess() async {
    final status = await Permission.camera.status;
    final resolved =
        status.isGranted ? status : await Permission.camera.request();
    if (resolved.isGranted) return CameraAccessStatus.granted;
    if (resolved.isPermanentlyDenied) {
      return CameraAccessStatus.permanentlyDenied;
    }
    if (resolved.isRestricted) return CameraAccessStatus.restricted;
    return CameraAccessStatus.denied;
  }

  @override
  Future<List<CameraModuleCapabilities>> discoverModules() async {
    try {
      final values = await Future.wait<Object>([
        availableCameras(),
        _calibrationProvider.readCalibrations(),
      ]);
      final descriptions = values[0] as List<CameraDescription>;
      final calibrations = values[1] as Map<String, CameraFovCalibration>;
      _descriptions
        ..clear()
        ..addEntries(descriptions.map(
          (description) => MapEntry<String, CameraDescription>(
            _moduleId(description),
            description,
          ),
        ));
      return descriptions
          .map((description) => _capabilitiesFor(
                description,
                calibration: calibrations[description.name],
              ))
          .toList(growable: false);
    } on CameraException catch (error) {
      throw CameraRuntimeException(
        _statusForCameraError(error.code),
        error.description ?? error.code,
      );
    } catch (error) {
      throw CameraRuntimeException(CameraAccessStatus.error, '$error');
    }
  }

  @override
  Future<CameraPreviewSession> start(CameraModuleCapabilities module) async {
    final description = _descriptions[module.id];
    if (description == null) {
      throw const CameraRuntimeException(
        CameraAccessStatus.noCamera,
        'This camera module is no longer available.',
      );
    }
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: false,
    );
    try {
      await controller.initialize();
      final minimumZoom = await controller.getMinZoomLevel();
      final maximumZoom = await controller.getMaxZoomLevel();
      final initialized = module.copyWith(
        minZoom: minimumZoom,
        maxZoom: maximumZoom,
        fovCalibration: module.fovCalibration,
      );
      return _PluginCameraPreviewSession(controller, initialized);
    } on CameraException catch (error) {
      await controller.dispose();
      throw CameraRuntimeException(
        _statusForCameraError(error.code),
        error.description ?? error.code,
      );
    } catch (error) {
      await controller.dispose();
      throw CameraRuntimeException(CameraAccessStatus.error, '$error');
    }
  }

  static String _moduleId(CameraDescription description) =>
      '${description.name}:${description.lensDirection.name}:${description.sensorOrientation}';

  static CameraModuleCapabilities _capabilitiesFor(
    CameraDescription description, {
    CameraFovCalibration? calibration,
  }) =>
      CameraModuleCapabilities(
        id: _moduleId(description),
        label: _labelFor(description),
        lensDirection: description.lensDirection,
        sensorOrientation: description.sensorOrientation,
        fovCalibration: calibration ?? const CameraFovCalibration.unavailable(),
      );

  static String _labelFor(CameraDescription description) {
    final direction = switch (description.lensDirection) {
      CameraLensDirection.back => 'Back camera',
      CameraLensDirection.front => 'Front camera',
      CameraLensDirection.external => 'External camera',
    };
    return description.name.isEmpty
        ? direction
        : '$direction · ${description.name}';
  }

  static CameraAccessStatus _statusForCameraError(String code) {
    switch (code) {
      case 'CameraAccessDenied':
        return CameraAccessStatus.denied;
      case 'CameraAccessDeniedWithoutPrompt':
      case 'CameraAccessRestricted':
        return CameraAccessStatus.restricted;
      case 'CameraNotFound':
        return CameraAccessStatus.noCamera;
      default:
        return CameraAccessStatus.error;
    }
  }
}

class _PluginCameraPreviewSession
    implements CameraZoomPreviewSession, CameraStillCaptureSession {
  const _PluginCameraPreviewSession(this.controller, this.capabilities);

  final CameraController controller;

  @override
  final CameraModuleCapabilities capabilities;

  @override
  Widget buildPreview() => CameraPreview(controller);

  @override
  Future<void> setZoomLevel(double zoomLevel) =>
      controller.setZoomLevel(zoomLevel);

  @override
  Future<CameraCapturedStill> captureCleanStill() async {
    final image = await controller.takePicture();
    return CameraCapturedStill(path: image.path);
  }

  @override
  Future<void> dispose() => controller.dispose();
}
