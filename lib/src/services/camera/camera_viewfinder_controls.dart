import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';

/// The film windows offered by the Concept viewfinder.
///
/// A film window is a compositional guide only. It never changes the camera's
/// physical sensor, and the later frozen-still flow is responsible for saving
/// a clean image with the selected aspect metadata.
enum FilmWindowFormat {
  format135,
  format4x5,
  format16x9,
  format16x10,
  format1x1,
  format6x7,
  custom,
}

extension FilmWindowFormatX on FilmWindowFormat {
  String get label => switch (this) {
        FilmWindowFormat.format135 => '135 · 3:2',
        FilmWindowFormat.format4x5 => '4:5',
        FilmWindowFormat.format16x9 => '16:9',
        FilmWindowFormat.format16x10 => '16:10',
        FilmWindowFormat.format1x1 => '1:1',
        FilmWindowFormat.format6x7 => '6:7',
        FilmWindowFormat.custom => 'Custom',
      };

  double aspectRatio({CameraFilmWindow? customWindow}) => switch (this) {
        FilmWindowFormat.format135 => 36 / 24,
        FilmWindowFormat.format4x5 => 4 / 5,
        FilmWindowFormat.format16x9 => 16 / 9,
        FilmWindowFormat.format16x10 => 16 / 10,
        FilmWindowFormat.format1x1 => 1,
        FilmWindowFormat.format6x7 => 6 / 7,
        FilmWindowFormat.custom => customWindow?.aspectRatio ?? 36 / 24,
      };
}

/// A real-width/height custom film gate. Keeping the dimensions, rather than
/// only an aspect ratio, lets the later save metadata identify the intent.
class CameraFilmWindow {
  const CameraFilmWindow({required this.widthMm, required this.heightMm})
      : assert(widthMm > 0),
        assert(heightMm > 0);

  final double widthMm;
  final double heightMm;

  double get aspectRatio => widthMm / heightMm;

  String get label => '${_formatMm(widthMm)}×${_formatMm(heightMm)} mm';
}

String _formatMm(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

/// The standard 35 mm lenses available as *candidate* marks. The calibrated
/// module decides which of these are actually reachable.
const List<double> standardFilmFocalLengths = <double>[
  13,
  16,
  18,
  24,
  28,
  35,
  50,
  55,
  85,
  105,
  110,
  135,
];

/// Pure C13 FOV helpers. Keeping these separate makes the no-universal-lens
/// promise testable without a camera plugin or a physical device.
List<double> reachableFilmFocalLengths({
  required CameraFovCalibration calibration,
  Iterable<double> preferred = standardFilmFocalLengths,
}) {
  final values = <double>{...preferred}
      .where((value) => value.isFinite && value > 0)
      .toList()
    ..sort();
  return calibration.supportedFilmFocalLengths(values);
}

/// The subset that this exact live session can represent without clamping its
/// controller zoom. An optically calibrated mark is still not selectable if a
/// current session's zoom capability cannot reach it precisely.
List<double> selectableFilmFocalLengths({
  required CameraFovCalibration calibration,
  required double? minimumZoom,
  required double? maximumZoom,
  Iterable<double> preferred = standardFilmFocalLengths,
}) =>
    reachableFilmFocalLengths(
      calibration: calibration,
      preferred: preferred,
    )
        .where(
          (focalLengthMm) =>
              zoomForFilmFocalLength(
                calibration: calibration,
                focalLengthMm: focalLengthMm,
                minimumZoom: minimumZoom,
                maximumZoom: maximumZoom,
              ) !=
              null,
        )
        .toList(growable: false);

double? zoomForFilmFocalLength({
  required CameraFovCalibration calibration,
  required double focalLengthMm,
  required double? minimumZoom,
  required double? maximumZoom,
}) {
  if (!calibration.supportsFilmFocalLength(focalLengthMm) ||
      minimumZoom == null ||
      maximumZoom == null ||
      minimumZoom <= 0 ||
      maximumZoom < minimumZoom) {
    return null;
  }
  final base = calibration.minimumEquivalentFocalLengthMm;
  if (base == null || base <= 0) return null;
  final zoom = focalLengthMm / base;
  // Never clamp a lens mark: a clamped 85 mm mark on a 72 mm-capable session
  // is a false composition promise. A tiny tolerance only absorbs floating
  // point division noise at an exact endpoint.
  const epsilon = 1e-9;
  if (zoom < minimumZoom - epsilon || zoom > maximumZoom + epsilon) {
    return null;
  }
  return zoom.clamp(minimumZoom, maximumZoom).toDouble();
}

/// Best-effort zoom for a device that has not supplied an optical
/// calibration yet. This is intentionally labelled as approximate in the
/// viewfinder: it preserves the photographer's framing workflow instead of
/// making the lens rail look interactive while doing nothing. When a real
/// calibration is available, [zoomForFilmFocalLength] always wins.
double? approximateZoomForFilmFocalLength({
  required double focalLengthMm,
  required double? minimumZoom,
  required double? maximumZoom,
  double baseEquivalentFocalLengthMm = 26,
}) {
  if (focalLengthMm <= 0 ||
      baseEquivalentFocalLengthMm <= 0 ||
      minimumZoom == null ||
      maximumZoom == null ||
      minimumZoom <= 0 ||
      maximumZoom < minimumZoom) {
    return null;
  }
  return (focalLengthMm / baseEquivalentFocalLengthMm)
      .clamp(minimumZoom, maximumZoom)
      .toDouble();
}

double nearestFilmFocalLength(Iterable<double> values, double desired) {
  final available = values.toList(growable: false);
  if (available.isEmpty) {
    throw ArgumentError.value(values, 'values', 'Must not be empty');
  }
  return available.reduce(
    (best, candidate) =>
        (candidate - desired).abs() < (best - desired).abs() ? candidate : best,
  );
}

/// A serialisable in-memory representation used by the screen and by the
/// durable preference store. C13 deliberately keeps it independent of a
/// Concept or Photo.
class CameraViewfinderPreferences {
  const CameraViewfinderPreferences({
    this.format = FilmWindowFormat.format135,
    this.portraitGuide = false,
    this.customWindow,
    this.quickLenses = standardFilmFocalLengths,
    this.customLenses = const <double>[],
    this.selectedLensMm = 35,
  });

  final FilmWindowFormat format;

  /// Whether a non-square film gate is shown in its portrait orientation.
  /// This belongs to the camera workspace, not to an individual Concept.
  final bool portraitGuide;
  final CameraFilmWindow? customWindow;
  final List<double> quickLenses;
  final List<double> customLenses;
  final double selectedLensMm;

  CameraViewfinderPreferences copyWith({
    FilmWindowFormat? format,
    bool? portraitGuide,
    CameraFilmWindow? customWindow,
    bool clearCustomWindow = false,
    List<double>? quickLenses,
    List<double>? customLenses,
    double? selectedLensMm,
  }) =>
      CameraViewfinderPreferences(
        format: format ?? this.format,
        portraitGuide: portraitGuide ?? this.portraitGuide,
        customWindow:
            clearCustomWindow ? null : (customWindow ?? this.customWindow),
        quickLenses: quickLenses ?? this.quickLenses,
        customLenses: customLenses ?? this.customLenses,
        selectedLensMm: selectedLensMm ?? this.selectedLensMm,
      );

  /// Lens candidates before calibration. The UI filters this list with the
  /// active module so a preference cannot manufacture a physical FOV.
  List<double> get requestedLenses {
    final candidates = <double>{...quickLenses, ...customLenses}
        .where((value) => value.isFinite && value > 0)
        .toList()
      ..sort();
    return candidates;
  }
}

abstract class CameraViewfinderPreferencesStore {
  Future<CameraViewfinderPreferences> load();
  Future<void> save(CameraViewfinderPreferences preferences);
}

/// Useful for tests and for an unavailable backing store: controls remain
/// functional for the session without introducing an accidental global model.
class MemoryCameraViewfinderPreferencesStore
    implements CameraViewfinderPreferencesStore {
  MemoryCameraViewfinderPreferencesStore([
    CameraViewfinderPreferences initial = const CameraViewfinderPreferences(),
  ]) : _value = initial;

  CameraViewfinderPreferences _value;

  @override
  Future<CameraViewfinderPreferences> load() async => _value;

  @override
  Future<void> save(CameraViewfinderPreferences preferences) async {
    _value = preferences;
  }
}

/// Maps a source point into a centred aspect-ratio guide. Kept here rather
/// than in a widget so physical-window geometry has direct unit coverage.
///
/// The returned dimensions always fit inside [size] and retain [aspectRatio].
({double width, double height}) fittedFilmWindow({
  required double availableWidth,
  required double availableHeight,
  required double aspectRatio,
}) {
  if (availableWidth <= 0 || availableHeight <= 0 || aspectRatio <= 0) {
    throw ArgumentError('Dimensions and aspect ratio must be positive.');
  }
  final widthFromHeight = availableHeight * aspectRatio;
  if (widthFromHeight <= availableWidth) {
    return (width: widthFromHeight, height: availableHeight);
  }
  return (width: availableWidth, height: availableWidth / aspectRatio);
}
