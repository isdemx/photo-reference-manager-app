import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/services/camera/camera_viewfinder_controls.dart';
import 'package:photographers_reference_app/src/services/camera/hive_camera_viewfinder_preferences.dart';

void main() {
  const calibration = CameraFovCalibration.calibrated(
    horizontalDegrees: 70,
    verticalDegrees: 50,
    minimumEquivalentFocalLengthMm: 24,
    maximumEquivalentFocalLengthMm: 85,
    deviceModel: 'Test phone',
    source: 'Native test data',
  );

  test('reachable lens strip never promises a wider-than-hardware lens', () {
    expect(
      reachableFilmFocalLengths(
        calibration: calibration,
        preferred: const <double>[16, 18, 24, 35, 50, 85, 105],
      ),
      <double>[24, 35, 50, 85],
    );
  });

  test('uncalibrated module exposes no film lens marks', () {
    expect(
      reachableFilmFocalLengths(
        calibration: const CameraFovCalibration.unavailable(),
        preferred: const <double>[16, 35, 85],
      ),
      isEmpty,
    );
  });

  test('film focal length maps to physical preview zoom only in range', () {
    expect(
      zoomForFilmFocalLength(
        calibration: calibration,
        focalLengthMm: 50,
        minimumZoom: 1,
        maximumZoom: 4,
      ),
      closeTo(50 / 24, .0001),
    );
    expect(
      zoomForFilmFocalLength(
        calibration: calibration,
        focalLengthMm: 18,
        minimumZoom: 1,
        maximumZoom: 4,
      ),
      isNull,
    );
  });

  test('digital zoom does not turn one optical module into a lens rack', () {
    const oneOpticalFocal = CameraFovCalibration.calibrated(
      horizontalDegrees: 73,
      verticalDegrees: 53,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 24,
      deviceModel: 'Single-module phone',
      source: 'Measured module metadata',
    );
    expect(
      reachableFilmFocalLengths(
        calibration: oneOpticalFocal,
        preferred: const <double>[24, 35, 50, 85],
      ),
      <double>[24],
    );
    expect(
      zoomForFilmFocalLength(
        calibration: oneOpticalFocal,
        focalLengthMm: 50,
        minimumZoom: 1,
        maximumZoom: 8,
      ),
      isNull,
    );
  });

  test('session selector excludes an optical mark it would have to clamp', () {
    const opticalRange = CameraFovCalibration.calibrated(
      horizontalDegrees: 70,
      verticalDegrees: 50,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 85,
      deviceModel: 'Zoom-limited phone',
      source: 'Measured module metadata',
    );
    expect(
      selectableFilmFocalLengths(
        calibration: opticalRange,
        minimumZoom: 1,
        maximumZoom: 3,
        preferred: const <double>[24, 35, 50, 85],
      ),
      <double>[24, 35, 50],
    );
    expect(
      zoomForFilmFocalLength(
        calibration: opticalRange,
        focalLengthMm: 85,
        minimumZoom: 1,
        maximumZoom: 3,
      ),
      isNull,
    );
  });

  test('film-window geometry fits and preserves each physical aspect', () {
    final wide = fittedFilmWindow(
      availableWidth: 300,
      availableHeight: 400,
      aspectRatio: FilmWindowFormat.format135.aspectRatio(),
    );
    expect(wide.width, 300);
    expect(wide.height, closeTo(200, .0001));

    final square = fittedFilmWindow(
      availableWidth: 300,
      availableHeight: 400,
      aspectRatio: FilmWindowFormat.format1x1.aspectRatio(),
    );
    expect(square.width, 300);
    expect(square.height, 300);

    final custom = const CameraFilmWindow(widthMm: 65, heightMm: 24);
    expect(FilmWindowFormat.custom.aspectRatio(customWindow: custom),
        closeTo(65 / 24, .0001));
  });

  test('lens preferences de-duplicate and retain no invalid focal lengths', () {
    const prefs = CameraViewfinderPreferences(
      quickLenses: <double>[35, -1, 35, 50],
      customLenses: <double>[55, 50, 0],
    );
    expect(prefs.requestedLenses, <double>[35, 50, 55]);
  });

  test('camera format and lens rack restore from the dedicated preference box',
      () async {
    final root = await Directory.systemTemp.createTemp('refma-camera-prefs-');
    try {
      Hive.init(root.path);
      final box = await Hive.openBox<dynamic>('camera-preferences-test');
      final store =
          HiveCameraViewfinderPreferencesStore(boxResolver: () => box);
      const value = CameraViewfinderPreferences(
        format: FilmWindowFormat.custom,
        portraitGuide: true,
        customWindow: CameraFilmWindow(widthMm: 65, heightMm: 24),
        quickLenses: <double>[35, 55],
        customLenses: <double>[55],
        selectedLensMm: 55,
      );

      await store.save(value);
      final restored = await store.load();

      expect(restored.format, FilmWindowFormat.custom);
      expect(restored.portraitGuide, isTrue);
      expect(restored.customWindow!.aspectRatio, closeTo(65 / 24, .0001));
      expect(restored.quickLenses, <double>[35, 55]);
      expect(restored.customLenses, <double>[55]);
      expect(restored.selectedLensMm, 55);
    } finally {
      await Hive.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });

  test('legacy camera preferences default to landscape guide orientation',
      () async {
    final root = await Directory.systemTemp.createTemp('refma-camera-prefs-');
    try {
      Hive.init(root.path);
      final box = await Hive.openBox<dynamic>('legacy-camera-prefs-test');
      await box.put('viewfinder.format', FilmWindowFormat.format4x5.name);
      final store =
          HiveCameraViewfinderPreferencesStore(boxResolver: () => box);

      final restored = await store.load();

      expect(restored.format, FilmWindowFormat.format4x5);
      expect(restored.portraitGuide, isFalse);
    } finally {
      await Hive.close();
      if (await root.exists()) await root.delete(recursive: true);
    }
  });
}
