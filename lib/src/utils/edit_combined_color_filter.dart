import 'dart:math' as math;
import 'dart:ui';

import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';

/// Builds the GPU preview matrix used by the collage editor.
///
/// [brightness] is retained for collage compatibility. Still-image Edit uses
/// [exposure] in stops. A ColorFilter matrix cannot perform the sRGB transfer
/// curve, so preview exposure uses a clipping-aware display-space
/// approximation and white balance uses the same Bradford-derived 3x3 matrix
/// in display space; export and histogram use the exact per-pixel linear-light
/// transform. HSV hue and selective highlight/shadow curves are also preview
/// approximations.
ColorFilter combinedColorFilter(
  double brightness,
  double saturation,
  double contrast,
  double temp,
  double hue, {
  double? exposure,
  double highlights = 0.0,
  double shadows = 0.0,
  double whites = 0.0,
  double blacks = 0.0,
  List<double>? whiteBalanceMatrix,
}) {
  return ColorFilter.matrix(
    combinedColorMatrix(
      brightness,
      saturation,
      contrast,
      temp,
      hue,
      exposure: exposure,
      highlights: highlights,
      shadows: shadows,
      whites: whites,
      blacks: blacks,
      whiteBalanceMatrix: whiteBalanceMatrix,
    ),
  );
}

/// Legacy ColorFilter entry point for contexts that cannot host a runtime
/// shader. The still-image editor intentionally does not use this path: its
/// runtime shader decodes sRGB, applies the same linear matrix as export and
/// histogram, and encodes once per pixel.
ColorFilter editPreviewColorFilter(EditAdjustments adjustments) {
  return ColorFilter.matrix(editPreviewColorMatrix(adjustments));
}

List<double> editPreviewColorMatrix(EditAdjustments adjustments) {
  return combinedColorMatrix(
    1.0,
    adjustments.saturation,
    adjustments.contrast,
    adjustments.temperature,
    adjustments.hueDegrees * math.pi / 180.0,
    exposure: adjustments.exposure,
    highlights: adjustments.highlights,
    shadows: adjustments.shadows,
    whites: adjustments.whites,
    blacks: adjustments.blacks,
    whiteBalanceMatrix: editPreviewWhiteBalanceMatrix(
      temperature: adjustments.temperature,
      tint: adjustments.tint,
    ),
  );
}

/// Returns the matrix behind [combinedColorFilter]. Exposed separately so the
/// preview math can be regression-tested without needing a raster surface.
List<double> combinedColorMatrix(
  double brightness,
  double saturation,
  double contrast,
  double temp,
  double hue, {
  double? exposure,
  double highlights = 0.0,
  double shadows = 0.0,
  double whites = 0.0,
  double blacks = 0.0,
  List<double>? whiteBalanceMatrix,
}) {
  final brightnessFactor =
      exposure == null ? brightness : previewExposureGain(exposure);
  final brightnessMatrix = <double>[
    brightnessFactor,
    0,
    0,
    0,
    0,
    0,
    brightnessFactor,
    0,
    0,
    0,
    0,
    0,
    brightnessFactor,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  // Collage keeps its legacy additive temperature behavior. Supplying a
  // [whiteBalanceMatrix] retains the old display-space compatibility path for
  // callers that cannot use a runtime shader; it remains an approximation
  // because ColorFilter cannot decode/encode sRGB per pixel.
  final temperatureMatrix = whiteBalanceMatrix == null
      ? <double>[
          1,
          0,
          0,
          0,
          temp / 5.0 * 0.04 * 255.0,
          0,
          1,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
          -temp / 5.0 * 0.04 * 255.0,
          0,
          0,
          0,
          1,
          0,
        ]
      : <double>[
          whiteBalanceMatrix[0],
          whiteBalanceMatrix[1],
          whiteBalanceMatrix[2],
          0,
          0,
          whiteBalanceMatrix[3],
          whiteBalanceMatrix[4],
          whiteBalanceMatrix[5],
          0,
          0,
          whiteBalanceMatrix[6],
          whiteBalanceMatrix[7],
          whiteBalanceMatrix[8],
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ];

  final s = saturation.clamp(0.0, 2.0).toDouble();
  // Rec. 709 coefficients match the luminance used by export.
  const lumR = 0.2126;
  const lumG = 0.7152;
  const lumB = 0.0722;
  final sr = (1 - s) * lumR;
  final sg = (1 - s) * lumG;
  final sb = (1 - s) * lumB;
  final saturationMatrix = <double>[
    sr + s,
    sg,
    sb,
    0,
    0,
    sr,
    sg + s,
    sb,
    0,
    0,
    sr,
    sg,
    sb + s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  final c = contrast.clamp(0.0, 2.0).toDouble();
  final contrastOffset = 128.0 * (1.0 - c);
  final contrastMatrix = <double>[
    c,
    0,
    0,
    0,
    contrastOffset,
    0,
    c,
    0,
    0,
    contrastOffset,
    0,
    0,
    c,
    0,
    contrastOffset,
    0,
    0,
    0,
    1,
    0,
  ];

  final cosA = math.cos(hue);
  final sinA = math.sin(hue);
  final hueMatrix = <double>[
    0.213 + cosA * 0.787 - sinA * 0.213,
    0.715 - cosA * 0.715 - sinA * 0.715,
    0.072 - cosA * 0.072 + sinA * 0.928,
    0,
    0,
    0.213 - cosA * 0.213 + sinA * 0.143,
    0.715 + cosA * 0.285 + sinA * 0.140,
    0.072 - cosA * 0.072 - sinA * 0.283,
    0,
    0,
    0.213 - cosA * 0.213 - sinA * 0.787,
    0.715 - cosA * 0.715 + sinA * 0.715,
    0.072 + cosA * 0.928 + sinA * 0.072,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];

  // A single matrix cannot reproduce the luminance masks used by export and
  // histogram. Keep this preview response deliberately low-amplitude and
  // offset-free so selective controls do not masquerade as global exposure;
  // the exact per-pixel path remains applyEditAdjustments in export/histogram.
  final previewToneAmount =
      highlights * 0.04 + shadows * 0.04 + whites * 0.03 + blacks * 0.03;
  final tonalGain = 1.0 + previewToneAmount / 100.0;
  const tonalOffset = 0.0;
  final tonalMatrix = <double>[
    tonalGain,
    0,
    0,
    0,
    tonalOffset,
    0,
    tonalGain,
    0,
    0,
    tonalOffset,
    0,
    0,
    tonalGain,
    0,
    tonalOffset,
    0,
    0,
    0,
    1,
    0,
  ];

  var matrix = brightnessMatrix;
  matrix = _composeAfter(temperatureMatrix, matrix);
  matrix = _composeAfter(saturationMatrix, matrix);
  matrix = _composeAfter(contrastMatrix, matrix);
  if (highlights != 0.0 || shadows != 0.0 || whites != 0.0 || blacks != 0.0) {
    matrix = _composeAfter(tonalMatrix, matrix);
  }
  return _composeAfter(hueMatrix, matrix);
}

/// Returns [next] * [current], i.e. applies [next] after [current].
List<double> _composeAfter(List<double> next, List<double> current) {
  final result = List<double>.filled(20, 0.0);
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 5; col++) {
      var sum = 0.0;
      for (var k = 0; k < 4; k++) {
        sum += next[row * 5 + k] * current[k * 5 + col];
      }
      if (col == 4) sum += next[row * 5 + 4];
      result[row * 5 + col] = sum;
    }
  }
  return result;
}
