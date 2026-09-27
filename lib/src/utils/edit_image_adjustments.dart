import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// The values used by the still-image editor.
///
/// Exposure is deliberately expressed in stops (rather than as the old
/// 0..4 brightness multiplier), which makes the neutral value unambiguous.
class EditAdjustments {
  final double exposure;
  final double saturation;
  final double temperature;
  final double tint;
  final double hueDegrees;
  final double contrast;
  final double highlights;
  final double shadows;
  final double whites;
  final double blacks;

  const EditAdjustments({
    this.exposure = 0.0,
    this.saturation = 1.0,
    this.temperature = 0.0,
    this.tint = 0.0,
    this.hueDegrees = 0.0,
    this.contrast = 1.0,
    this.highlights = 0.0,
    this.shadows = 0.0,
    this.whites = 0.0,
    this.blacks = 0.0,
  });

  /// Converts the Edit panel's Lightroom-style UI values to the normalized
  /// values used by preview, export, and histogram generation.
  ///
  /// Exposure is measured in stops. The remaining controls use -100..+100
  /// UI points with zero as neutral. Temperature and tint become normalized
  /// white-balance points, while hue maps to the editor's historical +/-45°
  /// range.
  factory EditAdjustments.fromUi({
    double exposure = 0.0,
    double saturation = 0.0,
    double temperature = 0.0,
    double tint = 0.0,
    double hue = 0.0,
    double contrast = 0.0,
    double highlights = 0.0,
    double shadows = 0.0,
    double whites = 0.0,
    double blacks = 0.0,
  }) {
    double uiPoint(double value) => value.clamp(-100.0, 100.0).toDouble();

    return EditAdjustments(
      exposure: exposure.clamp(-5.0, 5.0).toDouble(),
      saturation: 1.0 + uiPoint(saturation) / 100.0,
      // Edit UI points are normalized to -1..+1. The calibrated channel gains
      // in [editWhiteBalanceGains] are shared by preview/export.
      temperature: uiPoint(temperature) / 100.0,
      tint: uiPoint(tint) / 100.0,
      hueDegrees: uiPoint(hue) * 0.45,
      // The old +/-50 range is now the midpoint of the new +/-100 range.
      contrast: 1.0 + uiPoint(contrast) / 200.0,
      highlights: uiPoint(highlights),
      shadows: uiPoint(shadows),
      whites: uiPoint(whites),
      blacks: uiPoint(blacks),
    );
  }

  bool get isNeutral =>
      exposure == 0.0 &&
      saturation == 1.0 &&
      temperature == 0.0 &&
      tint == 0.0 &&
      hueDegrees == 0.0 &&
      contrast == 1.0 &&
      highlights == 0.0 &&
      shadows == 0.0 &&
      whites == 0.0 &&
      blacks == 0.0;

  Map<String, double> toMap() => {
        'exposure': exposure,
        'saturation': saturation,
        'temperature': temperature,
        'tint': tint,
        'hueDegrees': hueDegrees,
        'contrast': contrast,
        'highlights': highlights,
        'shadows': shadows,
        'whites': whites,
        'blacks': blacks,
      };

  factory EditAdjustments.fromMap(Map<String, dynamic> map) => EditAdjustments(
        exposure: (map['exposure'] as num?)?.toDouble() ?? 0.0,
        saturation: (map['saturation'] as num?)?.toDouble() ?? 1.0,
        temperature: (map['temperature'] as num?)?.toDouble() ?? 0.0,
        tint: (map['tint'] as num?)?.toDouble() ?? 0.0,
        hueDegrees: (map['hueDegrees'] as num?)?.toDouble() ?? 0.0,
        contrast: (map['contrast'] as num?)?.toDouble() ?? 1.0,
        highlights: (map['highlights'] as num?)?.toDouble() ?? 0.0,
        shadows: (map['shadows'] as num?)?.toDouble() ?? 0.0,
        whites: (map['whites'] as num?)?.toDouble() ?? 0.0,
        blacks: (map['blacks'] as num?)?.toDouble() ?? 0.0,
      );
}

double _clamp01(double value) => value.clamp(0.0, 1.0).toDouble();

double _srgbToLinear(double value) {
  final encoded = _clamp01(value);
  return encoded <= 0.04045
      ? encoded / 12.92
      : math.pow((encoded + 0.055) / 1.055, 2.4).toDouble();
}

double _linearToSrgb(double value) {
  final linear = _clamp01(value);
  return linear <= 0.0031308
      ? linear * 12.92
      : 1.055 * math.pow(linear, 1.0 / 2.4).toDouble() - 0.055;
}

/// The highlight OKLab transform can briefly leave the sRGB cube. Keep that
/// information until its highlight-only gamut map has reduced chroma;
/// clipping first was the source of the previous pastel/yellow highlight edge.
double _linearToSrgbExtended(double value) {
  if (value <= 0.0031308) return value * 12.92;
  return 1.055 * math.pow(value, 1.0 / 2.4).toDouble() - 0.055;
}

/// Returns a calibrated sRGB-domain gain for the GPU preview.
///
/// A ColorFilter matrix cannot perform the per-pixel sRGB transfer curve. At
/// low EV values this follows middle gray; at high positive EV it gradually
/// favors the exact linear-light clipping threshold so +5 visibly reaches
/// highlight clipping like export. Dark-tone rolloff can still differ from
/// exact export. Export and histogram use [applyEditAdjustments] for exact
/// per-pixel EV.
double previewExposureGain(double stops) {
  const middleGray = 0.5;
  final linear = _srgbToLinear(middleGray);
  final middleGrayGain =
      _linearToSrgb(linear * exposureFactor(stops)) / middleGray;
  if (stops <= 1.0) return middleGrayGain;

  final clippingInput = _linearToSrgb(1.0 / exposureFactor(stops));
  final clippingGain = 1.0 / clippingInput;
  final blend = ((stops - 1.0) / 4.0).clamp(0.0, 1.0).toDouble();
  return middleGrayGain + (clippingGain - middleGrayGain) * blend;
}

/// Exact linear-light exposure multiplier for an EV value.
double exposureFactor(double stops) => math.pow(2.0, stops).toDouble();

/// JPEGs do not carry the camera white-balance transform Lightroom has for
/// RAW files. Use a symmetric reciprocal-temperature (mired) axis around
/// D65; +100 reaches approximately 4000K and -100 has the same mired
/// distance on the cool side (approximately 17,400K).
const double editD65Mired = 153.75;
const double editTemperatureMiredDelta = 96.25;
const double editWarmWhitePointKelvin = 4000.0;
const double editCoolWhitePointKelvin =
    1e6 / (editD65Mired - editTemperatureMiredDelta);
// DNG's 3000 divisor is applied to its tint *point* value. Refma stores the
// slider as -1..+1, so using 1 / 3000 here accidentally made a full slider
// move only 0.00033 Duv. This is the geometric Duv travel; its perceptual
// response is calibrated separately in LMS cone space below.
const double editTintDuvAtFullScale = 0.012;
const double editTintChromaStrength = 4.0;
const double _tintStrengthFullAtUiPosition = 0.5;

// Temperature must not masquerade as Exposure. The white-balance matrix is
// luminance-normalized, so a neutral linear sample keeps Y=1 at every point.
// Kept public for the regression test and serialized-model compatibility.
const double editTemperatureEndpointLightnessStops = 0.0;

// Lightroom's JPEG/TIFF/PSD Temperature slider is a display-referred creative
// control, not a camera-specific RAW white balance. Empirical bracketing of
// the previous 1.04..1.25 and 4.0 versions calls for a stronger, asymmetric
// cone-ratio response: warm foliage/skin reach their target below the old 4x
// response, while cool foliage/road need to approach it. The warm branch has
// a strong golden toe, then deliberately saturates before the previous
// orange/yellow overshoot. The per-side knots are interpolated smoothly below.
// This remains independent of Tint.
const double editTemperatureChromaStrength = 3.8;
const List<double> _warmTemperatureStrengthKnots = [
  1.0,
  3.00,
  2.95,
  2.75,
  2.65,
];
const List<double> _coolTemperatureStrengthKnots = [
  1.0,
  2.80,
  3.40,
  3.70,
  3.80,
];
const double _temperatureBlueProtectionMax = 0.82;

/// Shadows retain the established calibrated response. Highlights use their
/// own perceptual shoulder below: unlike a linear RGB offset it can recover
/// bright tones without collapsing them to black or immediately filling the
/// white point.
const double editSelectiveToneStrength = 2.34;
const double editEndpointToneStrength = 0.78;
// Highlights are selected in OKLab L, not encoded RGB luminance. An encoded
// middle grey has an OKLab L of about 0.60, so this toe deliberately leaves
// road, black clothing, and most skin outside the adjustment.
const double editHighlightMaskStart = 0.50;
const double editHighlightMaskEnd = 0.92;
const double editHighlightRecoveryMaximum = 0.38;
const double editHighlightLiftMaximum = 0.30;
const double editHighlightNegativeChromaMaximum = 0.14;
const double editHighlightPositiveChromaMaximum = 0.18;

const List<double> _bradford = [
  0.8951,
  0.2664,
  -0.1614,
  -0.7502,
  1.7135,
  0.0367,
  0.0389,
  -0.0685,
  1.0296,
];

const List<double> _bradfordInverse = [
  0.9869929,
  -0.1470543,
  0.1599627,
  0.4323053,
  0.5183603,
  0.0492912,
  -0.0085287,
  0.0400428,
  0.9684867,
];

const List<double> _d65White = [0.95047, 1.0, 1.08883];

const List<double> _xyzFromLinearSrgb = [
  0.4124564,
  0.3575761,
  0.1804375,
  0.2126729,
  0.7151522,
  0.0721750,
  0.0193339,
  0.1191920,
  0.9503041,
];

const List<double> _linearSrgbFromXyz = [
  3.2406,
  -1.5372,
  -0.4986,
  -0.9689,
  1.8758,
  0.0415,
  0.0557,
  -0.2040,
  1.0570,
];

class _RobertsonEntry {
  final double mired;
  final double u;
  final double v;
  final double slope;

  const _RobertsonEntry(this.mired, this.u, this.v, this.slope);
}

// Wyszecki & Stiles / Adobe DNG SDK Robertson 1968 isotherm table.
const List<_RobertsonEntry> _robertsonTable = [
  _RobertsonEntry(0, 0.18006, 0.26352, -0.24341),
  _RobertsonEntry(10, 0.18066, 0.26589, -0.25479),
  _RobertsonEntry(20, 0.18133, 0.26846, -0.26876),
  _RobertsonEntry(30, 0.18208, 0.27119, -0.28539),
  _RobertsonEntry(40, 0.18293, 0.27407, -0.30470),
  _RobertsonEntry(50, 0.18388, 0.27709, -0.32675),
  _RobertsonEntry(60, 0.18494, 0.28021, -0.35156),
  _RobertsonEntry(70, 0.18611, 0.28342, -0.37915),
  _RobertsonEntry(80, 0.18740, 0.28668, -0.40955),
  _RobertsonEntry(90, 0.18880, 0.28997, -0.44278),
  _RobertsonEntry(100, 0.19032, 0.29326, -0.47888),
  _RobertsonEntry(125, 0.19462, 0.30141, -0.58204),
  _RobertsonEntry(150, 0.19962, 0.30921, -0.70471),
  _RobertsonEntry(175, 0.20525, 0.31647, -0.84901),
  _RobertsonEntry(200, 0.21142, 0.32312, -1.01820),
  _RobertsonEntry(225, 0.21807, 0.32909, -1.21680),
  _RobertsonEntry(250, 0.22511, 0.33439, -1.45120),
  _RobertsonEntry(275, 0.23247, 0.33904, -1.72980),
  _RobertsonEntry(300, 0.24010, 0.34308, -2.06370),
  _RobertsonEntry(325, 0.24702, 0.34655, -2.46810),
  _RobertsonEntry(350, 0.25591, 0.34951, -2.96410),
  _RobertsonEntry(375, 0.26400, 0.35200, -3.58140),
  _RobertsonEntry(400, 0.27218, 0.35407, -4.36330),
  _RobertsonEntry(425, 0.28039, 0.35577, -5.37620),
  _RobertsonEntry(450, 0.28863, 0.35714, -6.72620),
  _RobertsonEntry(475, 0.29685, 0.35823, -8.59550),
  _RobertsonEntry(500, 0.30505, 0.35907, -11.3240),
  _RobertsonEntry(525, 0.31320, 0.35968, -15.6280),
  _RobertsonEntry(550, 0.32129, 0.36011, -23.3250),
  _RobertsonEntry(575, 0.32931, 0.36038, -40.7700),
  _RobertsonEntry(600, 0.33724, 0.36051, -116.450),
];

List<double> _multiply3x3Vector(List<double> matrix, List<double> vector) => [
      matrix[0] * vector[0] + matrix[1] * vector[1] + matrix[2] * vector[2],
      matrix[3] * vector[0] + matrix[4] * vector[1] + matrix[5] * vector[2],
      matrix[6] * vector[0] + matrix[7] * vector[1] + matrix[8] * vector[2],
    ];

List<double> _multiply3x3(List<double> left, List<double> right) {
  final result = List<double>.filled(9, 0.0);
  for (var row = 0; row < 3; row++) {
    for (var column = 0; column < 3; column++) {
      for (var index = 0; index < 3; index++) {
        result[row * 3 + column] +=
            left[row * 3 + index] * right[index * 3 + column];
      }
    }
  }
  return result;
}

List<double> _invert3x3(List<double> matrix) {
  final a = matrix[0];
  final b = matrix[1];
  final c = matrix[2];
  final d = matrix[3];
  final e = matrix[4];
  final f = matrix[5];
  final g = matrix[6];
  final h = matrix[7];
  final i = matrix[8];
  final determinant =
      a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
  if (determinant.abs() < 1e-12) {
    throw StateError('White-balance stage matrix is not invertible.');
  }
  final inverse = 1.0 / determinant;
  return [
    (e * i - f * h) * inverse,
    (c * h - b * i) * inverse,
    (b * f - c * e) * inverse,
    (f * g - d * i) * inverse,
    (a * i - c * g) * inverse,
    (c * d - a * f) * inverse,
    (d * h - e * g) * inverse,
    (b * g - a * h) * inverse,
    (a * e - b * d) * inverse,
  ];
}

const List<double> _identity3x3 = [
  1.0,
  0.0,
  0.0,
  0.0,
  1.0,
  0.0,
  0.0,
  0.0,
  1.0,
];

List<double> _robertsonLocus(double mired) {
  final reciprocalTemperature = mired.clamp(0.0, 600.0).toDouble();
  for (var index = 1; index < _robertsonTable.length; index++) {
    final previous = _robertsonTable[index - 1];
    final next = _robertsonTable[index];
    if (reciprocalTemperature <= next.mired ||
        index == _robertsonTable.length - 1) {
      final fraction = ((reciprocalTemperature - previous.mired) /
              (next.mired - previous.mired))
          .clamp(0.0, 1.0)
          .toDouble();
      final u = previous.u + (next.u - previous.u) * fraction;
      final v = previous.v + (next.v - previous.v) * fraction;
      final slope = previous.slope + (next.slope - previous.slope) * fraction;
      return [u, v, slope];
    }
  }
  final last = _robertsonTable.last;
  return [last.u, last.v, last.slope];
}

List<double> _uvToXyz(double u, double v) {
  final denominator = u - 4.0 * v + 2.0;
  final x = 1.5 * u / denominator;
  final y = v / denominator;
  return [x / y, 1.0, (1.0 - x - y) / y];
}

List<double> _xyzToUv(List<double> xyz) {
  final denominator = xyz[0] + 15.0 * xyz[1] + 3.0 * xyz[2];
  return [4.0 * xyz[0] / denominator, 6.0 * xyz[1] / denominator];
}

List<double> _whiteBalanceMatrixBetweenWhites(
  List<double> sourceWhite,
  List<double> targetWhite, {
  double chromaStrength = 1.0,
}) {
  final sourceCone = _multiply3x3Vector(_bradford, sourceWhite);
  final targetCone = _multiply3x3Vector(_bradford, targetWhite);
  final strength = chromaStrength.clamp(
      1.0, math.max(editTemperatureChromaStrength, editTintChromaStrength));
  final adaptation = _multiply3x3(
    _bradfordInverse,
    _multiply3x3(
      [
        math.pow(targetCone[0] / sourceCone[0], strength).toDouble(),
        0,
        0,
        0,
        math.pow(targetCone[1] / sourceCone[1], strength).toDouble(),
        0,
        0,
        0,
        math.pow(targetCone[2] / sourceCone[2], strength).toDouble(),
      ],
      _bradford,
    ),
  );
  return _multiply3x3(
    _linearSrgbFromXyz,
    _multiply3x3(adaptation, _xyzFromLinearSrgb),
  );
}

List<double> _whiteBalanceMatrixFromWhite(
  List<double> targetWhite, {
  double chromaStrength = 1.0,
}) {
  var matrix = _whiteBalanceMatrixBetweenWhites(
    _d65White,
    targetWhite,
    chromaStrength: chromaStrength,
  );
  return _normalizeWhiteBalanceLightness(matrix);
}

List<double> _normalizeWhiteBalanceLightness(List<double> matrix) {
  final neutral = _multiply3x3Vector(matrix, [1.0, 1.0, 1.0]);
  final luminance =
      0.2126 * neutral[0] + 0.7152 * neutral[1] + 0.0722 * neutral[2];
  if (luminance > 0.0 && (luminance - 1.0).abs() > 1e-12) {
    return [for (final value in matrix) value / luminance];
  }
  return matrix;
}

double _temperatureConeStrength(double temperaturePosition) {
  final amount = temperaturePosition.abs().clamp(0.0, 1.0).toDouble();
  final knots = temperaturePosition >= 0.0
      ? _warmTemperatureStrengthKnots
      : _coolTemperatureStrengthKnots;
  final scaled = amount * (knots.length - 1);
  final index = math.min(scaled.floor(), knots.length - 2);
  final fraction = scaled - index;
  return knots[index] +
      (knots[index + 1] - knots[index]) * _smoothStep(0.0, 1.0, fraction);
}

double _tintConeStrength(double tintPosition) {
  final amount = tintPosition.abs().clamp(0.0, 1.0).toDouble();
  // A smooth toe makes ±1..±25 controllable. From ±50 onward the slider has
  // the calibrated creative response observed in the Lightroom comparisons.
  final blend = _smoothStep(0.0, _tintStrengthFullAtUiPosition, amount);
  return 1.0 + (editTintChromaStrength - 1.0) * blend;
}

/// Full 3x3 linear-sRGB white-balance transform for Edit Temperature/Tint.
/// Temperature follows the Robertson Planckian locus in reciprocal Kelvin;
/// Tint is a separate perpendicular CIE 1960 uv displacement.
List<double> editWhiteBalanceMatrix({
  required double temperature,
  required double tint,
}) {
  if (temperature == 0.0 && tint == 0.0) {
    return [
      1.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
      0.0,
      0.0,
      1.0,
    ];
  }
  final temperaturePosition = temperature.clamp(-1.0, 1.0).toDouble();
  final mired = editD65Mired + temperaturePosition * editTemperatureMiredDelta;
  final sourceUv = _xyzToUv(_d65White);
  final locus = _robertsonLocus(mired);
  final d65Locus = _robertsonLocus(editD65Mired);
  // The sRGB D65 white is daylight, not exactly a Planckian radiator. Anchor
  // the Robertson trajectory at the real source white so zero is continuous
  // and neutral, while the full slider still follows the tabulated locus.
  final baseU = sourceUv[0] + locus[0] - d65Locus[0];
  final baseV = sourceUv[1] + locus[1] - d65Locus[1];
  final tintPosition = tint.clamp(-1.0, 1.0).toDouble();
  final slope = locus[2];
  final length = math.sqrt(1.0 + slope * slope);
  // Move perpendicular to the Planckian locus in CIE 1960 uv. Centering this
  // on the actual D65 source white keeps positive and negative Tint symmetric
  // for sRGB JPEGs, whose D65 white is not exactly Planckian. The sign here
  // preserves Refma's established positive-Tint-as-magenta convention.
  final offset = tintPosition * editTintDuvAtFullScale;
  final temperatureWhite = _uvToXyz(baseU, baseV);
  final intensifiedTemperatureMatrix = _whiteBalanceMatrixFromWhite(
    temperatureWhite,
    chromaStrength: _temperatureConeStrength(temperaturePosition),
  );
  if (tintPosition == 0.0) return intensifiedTemperatureMatrix;

  // Temperature's calibrated strength can put its effective white outside a
  // physical Planckian point. Apply Tint from that *actual* adapted white,
  // along the same uv-normal direction, so the two controls stay distinct and
  // Temperature remains numerically unchanged when Tint is zero.
  final intensifiedTemperatureWhite = _multiply3x3Vector(
    _xyzFromLinearSrgb,
    _multiply3x3Vector(intensifiedTemperatureMatrix, [1.0, 1.0, 1.0]),
  );
  final intensifiedUv = _xyzToUv(intensifiedTemperatureWhite);
  final tintTargetWhite = _uvToXyz(
    intensifiedUv[0] + offset / length,
    intensifiedUv[1] + offset * slope / length,
  );
  final tintMatrix = _whiteBalanceMatrixBetweenWhites(
    intensifiedTemperatureWhite,
    tintTargetWhite,
    chromaStrength: _tintConeStrength(tintPosition),
  );
  return _normalizeWhiteBalanceLightness(
    _multiply3x3(tintMatrix, intensifiedTemperatureMatrix),
  );
}

/// Splits the established composite white-balance matrix into a calibrated
/// Temperature stage followed by the approved Tint contribution. This lets
/// blue-sky protection operate on Temperature alone, before Tint is applied.
/// The product is the exact [editWhiteBalanceMatrix] result for every pixel
/// which does not need sky protection.
class EditWhiteBalanceStages {
  final List<double> compositeMatrix;
  final List<double> temperatureMatrix;
  final List<double> tintMatrix;

  const EditWhiteBalanceStages({
    required this.compositeMatrix,
    required this.temperatureMatrix,
    required this.tintMatrix,
  });
}

EditWhiteBalanceStages editWhiteBalanceStages({
  required double temperature,
  required double tint,
}) {
  final composite = editWhiteBalanceMatrix(
    temperature: temperature,
    tint: tint,
  );
  if (temperature == 0.0) {
    return EditWhiteBalanceStages(
      compositeMatrix: composite,
      temperatureMatrix: _identity3x3,
      tintMatrix: composite,
    );
  }
  if (tint == 0.0) {
    return EditWhiteBalanceStages(
      compositeMatrix: composite,
      temperatureMatrix: composite,
      tintMatrix: _identity3x3,
    );
  }
  final temperatureMatrix = editWhiteBalanceMatrix(
    temperature: temperature,
    tint: 0.0,
  );
  return EditWhiteBalanceStages(
    compositeMatrix: composite,
    temperatureMatrix: temperatureMatrix,
    tintMatrix: _multiply3x3(composite, _invert3x3(temperatureMatrix)),
  );
}

/// Effective gains seen by a neutral linear-sRGB sample. Kept as a compact
/// diagnostic/test API; the actual transform used by every path is the full
/// matrix returned by [editWhiteBalanceMatrix].
List<double> editWhiteBalanceGains({
  required double temperature,
  required double tint,
}) {
  return _multiply3x3Vector(
    editWhiteBalanceMatrix(temperature: temperature, tint: tint),
    [1.0, 1.0, 1.0],
  );
}

/// Exact per-pixel inputs passed to the editor's runtime fragment shader.
/// The shader receives these values rather than an encoded RGB ColorFilter
/// approximation, so preview has the same adjustment boundary and
/// linear-light white-balance matrix as export and histogram generation.
class EditPreviewShaderParameters {
  final double exposure;
  final List<double> whiteBalanceMatrix;
  final List<double> temperatureMatrix;
  final List<double> tintMatrix;
  final double saturation;
  final double contrast;
  final double highlights;
  final double shadows;
  final double whites;
  final double blacks;
  final double hueTurns;
  final double tintSoftGamut;
  final double temperatureBlueProtection;
  final double temperatureSoftGamut;

  const EditPreviewShaderParameters({
    required this.exposure,
    required this.whiteBalanceMatrix,
    required this.temperatureMatrix,
    required this.tintMatrix,
    required this.saturation,
    required this.contrast,
    required this.highlights,
    required this.shadows,
    required this.whites,
    required this.blacks,
    required this.hueTurns,
    required this.tintSoftGamut,
    required this.temperatureBlueProtection,
    required this.temperatureSoftGamut,
  });
}

EditPreviewShaderParameters editPreviewShaderParameters(
  EditAdjustments adjustments,
) {
  final stages = editWhiteBalanceStages(
    temperature: adjustments.temperature,
    tint: adjustments.tint,
  );
  return EditPreviewShaderParameters(
    exposure: exposureFactor(adjustments.exposure),
    whiteBalanceMatrix: stages.compositeMatrix,
    temperatureMatrix: stages.temperatureMatrix,
    tintMatrix: stages.tintMatrix,
    saturation: adjustments.saturation.clamp(0.0, 2.0).toDouble(),
    contrast: adjustments.contrast.clamp(0.0, 2.0).toDouble(),
    highlights: adjustments.highlights,
    shadows: adjustments.shadows,
    whites: adjustments.whites,
    blacks: adjustments.blacks,
    hueTurns: adjustments.hueDegrees / 360.0,
    tintSoftGamut: adjustments.tint == 0.0 ? 0.0 : 1.0,
    // Pure Tint has an identity Temperature stage, preserving its approved
    // byte-for-byte path. In a combined edit protection happens before Tint,
    // so Tint never disables the calibrated Temperature safeguards.
    temperatureBlueProtection: adjustments.temperature,
    temperatureSoftGamut: adjustments.temperature == 0.0 ? 0.0 : 1.0,
  );
}

/// Reduces only the Temperature contribution on already-blue, chromatic
/// scene pixels. This is a display-referred chroma-preservation step, not an
/// RGB overlay: the result remains a convex interpolation in linear light
/// between the source and its Bradford-adapted counterpart. It prevents a blue
/// sky from becoming yellow on the warm side or electric cyan on the cool side,
/// while foliage, skin, road, and neutrals receive the full Temperature curve.
/// Tint deliberately does not call it.
List<double> editTemperatureBlueSkyProtectLinear(
  List<double> sourceLinearRgb,
  List<double> adaptedLinearRgb,
  double temperature,
) {
  final amount = temperature.abs().clamp(0.0, 1.0).toDouble();
  if (amount == 0.0) return adaptedLinearRgb;

  final blueSceneWeight = _temperatureBlueSceneWeight(sourceLinearRgb);
  final protection = _temperatureBlueProtectionMax *
      blueSceneWeight *
      _smoothStep(0.0, 0.25, amount);
  return [
    adaptedLinearRgb[0] +
        (sourceLinearRgb[0] - adaptedLinearRgb[0]) * protection,
    adaptedLinearRgb[1] +
        (sourceLinearRgb[1] - adaptedLinearRgb[1]) * protection,
    adaptedLinearRgb[2] +
        (sourceLinearRgb[2] - adaptedLinearRgb[2]) * protection,
  ];
}

double _temperatureBlueSceneWeight(List<double> sourceLinearRgb) {
  final high = math.max(
    sourceLinearRgb[0],
    math.max(sourceLinearRgb[1], sourceLinearRgb[2]),
  );
  final low = math.min(
    sourceLinearRgb[0],
    math.min(sourceLinearRgb[1], sourceLinearRgb[2]),
  );
  final blueDominance = math.max(
    0.0,
    sourceLinearRgb[2] - math.max(sourceLinearRgb[0], sourceLinearRgb[1]),
  );
  return _smoothStep(0.015, 0.12, blueDominance) *
      _smoothStep(0.025, 0.25, high - low);
}

double _signedCubeRoot(double value) => value < 0.0
    ? -math.pow(-value, 1.0 / 3.0).toDouble()
    : math.pow(value, 1.0 / 3.0).toDouble();

List<double> _linearSrgbToOklab(List<double> value) {
  final l = _signedCubeRoot(
    0.4122214708 * value[0] + 0.5363325363 * value[1] + 0.0514459929 * value[2],
  );
  final m = _signedCubeRoot(
    0.2119034982 * value[0] + 0.6806995451 * value[1] + 0.1073969566 * value[2],
  );
  final s = _signedCubeRoot(
    0.0883024619 * value[0] + 0.2817188376 * value[1] + 0.6299787005 * value[2],
  );
  return [
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
    0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
  ];
}

List<double> _oklabToLinearSrgb(List<double> value) {
  final l = value[0] + 0.3963377774 * value[1] + 0.2158037573 * value[2];
  final m = value[0] - 0.1055613458 * value[1] - 0.0638541728 * value[2];
  final s = value[0] - 0.0894841775 * value[1] - 1.2914855480 * value[2];
  final l3 = l * l * l;
  final m3 = m * m * m;
  final s3 = s * s * s;
  return [
    4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
    -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
    -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3,
  ];
}

/// Shapes only the warm Temperature contribution in OKLab. A positive
/// Temperature has a more golden toe at +25, then rotates away from red-orange
/// and compresses the Temperature delta in bright yellow foliage as the slider
/// rises. The source-blue mask bypasses this shaping, and a source-luminance
/// toe prevents the former brown cast in near-black clothing and motorcycles.
/// Tint is intentionally applied after this stage.
List<double> editWarmTemperatureShapeLinear(
  List<double> sourceLinearRgb,
  List<double> adaptedLinearRgb,
  double temperature,
) {
  if (temperature <= 0.0) return adaptedLinearRgb;

  final sourceLuminance = math.max(
    0.0,
    0.2126 * sourceLinearRgb[0] +
        0.7152 * sourceLinearRgb[1] +
        0.0722 * sourceLinearRgb[2],
  );
  final blueBypass = _temperatureBlueSceneWeight(sourceLinearRgb);
  if (blueBypass >= 1.0) return adaptedLinearRgb;
  // Preserve a small, natural warm shift in deep shadows while preventing the
  // old brown cast from taking over black clothing and motorcycles.
  final shadowWeight = 0.22 + 0.78 * _smoothStep(0.005, 0.10, sourceLuminance);
  final shapeWeight = shadowWeight * (1.0 - blueBypass);

  final source = _linearSrgbToOklab(sourceLinearRgb);
  final adapted = _linearSrgbToOklab(adaptedLinearRgb);
  final deltaA = adapted[1] - source[1];
  final deltaB = adapted[2] - source[2];
  final goldenToe = _smoothStep(0.0, 0.25, temperature) *
      (1.0 - _smoothStep(0.30, 0.65, temperature));
  final highWarm = _smoothStep(0.40, 0.85, temperature);
  final rotation = (-7.0 * goldenToe + 11.0 * highWarm) * math.pi / 180.0;
  final rotatedA = deltaA * math.cos(rotation) - deltaB * math.sin(rotation);
  final rotatedB = deltaA * math.sin(rotation) + deltaB * math.cos(rotation);
  final highlightWeight = _smoothStep(0.16, 0.62, sourceLuminance);
  final chromaScale =
      1.0 - 0.40 * highlightWeight * _smoothStep(0.30, 0.80, temperature);

  return _oklabToLinearSrgb([
    source[0] + (adapted[0] - source[0]) * shapeWeight,
    source[1] + rotatedA * shapeWeight * chromaScale,
    source[2] + rotatedB * shapeWeight * chromaScale,
  ]);
}

/// Compresses only out-of-gamut linear RGB by reducing chroma around the
/// pixel's luminance. Unlike independent channel clipping this keeps the hue
/// direction stable, including the green/cyan and magenta/purple endpoints of
/// the creative Tint control. The knee leaves all in-gamut values unchanged.
List<double> editTintSoftGamutMapLinear(List<double> linearRgb) {
  final r = linearRgb[0];
  final g = linearRgb[1];
  final b = linearRgb[2];
  if (r >= 0.0 && r <= 1.0 && g >= 0.0 && g <= 1.0 && b >= 0.0 && b <= 1.0) {
    return [r, g, b];
  }

  final luminance = _clamp01(0.2126 * r + 0.7152 * g + 0.0722 * b);
  final chroma = [r - luminance, g - luminance, b - luminance];
  var boundaryScale = 1.0;
  for (final component in chroma) {
    if (component > 0.0) {
      boundaryScale = math.min(boundaryScale, (1.0 - luminance) / component);
    } else if (component < 0.0) {
      boundaryScale = math.min(boundaryScale, -luminance / component);
    }
  }
  boundaryScale = boundaryScale.clamp(0.0, 1.0).toDouble();
  // A small continuous knee avoids a hard hue-preserving wall at the gamut
  // boundary while keeping near-boundary values visually unchanged.
  final scale = boundaryScale *
      (1.0 - 0.16 * math.pow(1.0 - boundaryScale, 2.0).toDouble());
  return [
    _clamp01(luminance + chroma[0] * scale),
    _clamp01(luminance + chroma[1] * scale),
    _clamp01(luminance + chroma[2] * scale),
  ];
}

/// A display-space approximation of [editWhiteBalanceMatrix] for Flutter's
/// [ColorFilter.matrix]. Each 3x3 row keeps the Bradford CAT cross-talk, then
/// is calibrated at encoded middle gray after the exact sRGB decode/CAT/encode
/// path. Applying the linear matrix directly to gamma-encoded pixels makes
/// warm settings orange/brown and cool settings unnecessarily dark.
List<double> editPreviewWhiteBalanceMatrix({
  required double temperature,
  required double tint,
}) {
  final linearMatrix = editWhiteBalanceMatrix(
    temperature: temperature,
    tint: tint,
  );
  const middleGray = 0.5;
  final linearGray = _srgbToLinear(middleGray);
  final displayMatrix = List<double>.from(linearMatrix);

  for (var row = 0; row < 3; row++) {
    final index = row * 3;
    final linearGain =
        linearMatrix[index] + linearMatrix[index + 1] + linearMatrix[index + 2];
    if (linearGain <= 1e-9) continue;
    final displayGain = _linearToSrgb(linearGray * linearGain) / middleGray;
    final scale = displayGain / linearGain;
    displayMatrix[index] *= scale;
    displayMatrix[index + 1] *= scale;
    displayMatrix[index + 2] *= scale;
  }
  return displayMatrix;
}

double _smoothStep(double edge0, double edge1, double value) {
  final t = _clamp01((value - edge0) / (edge1 - edge0));
  return t * t * (3.0 - 2.0 * t);
}

class EditTonalWeights {
  final double highlights;
  final double shadows;
  final double whites;
  final double blacks;

  const EditTonalWeights({
    required this.highlights,
    required this.shadows,
    required this.whites,
    required this.blacks,
  });
}

/// Smooth selection for the perceptual upper tonal range.
///
/// The input is OKLab L rather than encoded RGB luminance. This is important:
/// selecting in gamma-space RGB made ordinary yellow foliage behave like a
/// near-white highlight, while the real bright blue sky received too little
/// adjustment.
double editHighlightToneWeight(double perceptualLightness) => _smoothStep(
      editHighlightMaskStart,
      editHighlightMaskEnd,
      _clamp01(perceptualLightness),
    );

/// Returns smooth luminance masks for selective and endpoint tonal controls.
/// Highlights and shadows overlap only lightly around the midtones; outside
/// their luminance ranges the masks are exactly zero, so they do not behave
/// like a global exposure control.
EditTonalWeights editTonalWeights(double luminance) {
  final tone = _clamp01(luminance);
  return EditTonalWeights(
    highlights: editHighlightToneWeight(tone),
    shadows: 1.0 - _smoothStep(0.15, 0.55, tone),
    whites: _smoothStep(0.82, 1.0, tone),
    blacks: 1.0 - _smoothStep(0.0, 0.18, tone),
  );
}

double _tone(
  double value,
  double weight,
  double amount,
  double strength,
) {
  final a = (amount / 100.0).clamp(-1.0, 1.0).toDouble();
  // Keep the curve monotonic and leave a small headroom above absolute
  // black for negative settings. This prevents selective controls from
  // crushing every non-zero channel while still preserving the 3x positive
  // calibration for Highlights/Shadows.
  final delta = (a * strength * weight).clamp(-0.95, 1.0).toDouble();
  if (delta >= 0.0) return value + (1.0 - value) * delta;
  return value + value * delta;
}

List<double> _applyLuminanceTone(
  double r,
  double g,
  double b,
  double weight,
  double amount, {
  required double strength,
}) {
  if (amount == 0.0 || weight == 0.0) return [r, g, b];

  final baseR = _clamp01(r);
  final baseG = _clamp01(g);
  final baseB = _clamp01(b);
  final luminance = _clamp01(0.2126 * baseR + 0.7152 * baseG + 0.0722 * baseB);
  final adjustedLuminance = _clamp01(
    _tone(luminance, weight, amount, strength),
  );
  if (luminance <= 1e-6) return [baseR, baseG, baseB];

  // Scale all channels together to preserve chroma/channel ratios. Final
  // gamut clipping happens once after hue, keeping this curve halo-free.
  final scale = adjustedLuminance / luminance;
  return [baseR * scale, baseG * scale, baseB * scale];
}

/// Highlight tone mapping reserves one encoded code value at each gamut edge.
/// This is deliberately separate from the white-balance gamut map: changing
/// that map would alter the approved Temperature and Tint regressions. The
/// small guard prevents a recovered yellow/blue highlight from becoming a
/// clipped single-channel primary when it is quantized to an 8-bit export.
List<double> _softHighlightGamutMapAtLuminance(
  double r,
  double g,
  double b,
  double luminance,
) {
  const gamutFloor = 1.0 / 255.0;
  const gamutCeiling = 254.0 / 255.0;
  if (r >= gamutFloor &&
      r <= gamutCeiling &&
      g >= gamutFloor &&
      g <= gamutCeiling &&
      b >= gamutFloor &&
      b <= gamutCeiling) {
    return [r, g, b];
  }

  final lightness = luminance.clamp(gamutFloor, gamutCeiling).toDouble();
  final chromaR = r - lightness;
  final chromaG = g - lightness;
  final chromaB = b - lightness;
  var boundaryScale = 1.0;

  void constrain(double chroma) {
    if (chroma > 0.0) {
      boundaryScale = math.min(
        boundaryScale,
        (gamutCeiling - lightness) / chroma,
      );
    } else if (chroma < 0.0) {
      boundaryScale = math.min(
        boundaryScale,
        (gamutFloor - lightness) / chroma,
      );
    }
  }

  constrain(chromaR);
  constrain(chromaG);
  constrain(chromaB);
  boundaryScale = _clamp01(boundaryScale);
  final scale = boundaryScale *
      (1.0 - 0.16 * math.pow(1.0 - boundaryScale, 2.0).toDouble());
  return [
    (lightness + chromaR * scale).clamp(gamutFloor, gamutCeiling).toDouble(),
    (lightness + chromaG * scale).clamp(gamutFloor, gamutCeiling).toDouble(),
    (lightness + chromaB * scale).clamp(gamutFloor, gamutCeiling).toDouble(),
  ];
}

/// Maps Highlights through a soft, perceptual shoulder.
///
/// The edit is display-referred, but it is made in OKLab after decoding sRGB
/// to linear light. Its smooth mask and lightness curve preserve tonal detail;
/// a small, same-hue chroma response supplies the colour density Lightroom
/// retains while pulling highlights down. The gamut map runs only after the
/// OKLab conversion, so a single channel cannot clamp before the other two.
List<double> editHighlightToneMap(
  double r,
  double g,
  double b,
  double amount,
) {
  if (amount == 0.0) return [r, g, b];

  final baseR = _clamp01(r);
  final baseG = _clamp01(g);
  final baseB = _clamp01(b);
  final normalizedAmount = (amount / 100.0).clamp(-1.0, 1.0).toDouble();
  final sourceLab = _linearSrgbToOklab([
    _srgbToLinear(baseR),
    _srgbToLinear(baseG),
    _srgbToLinear(baseB),
  ]);
  final sourceLightness = _clamp01(sourceLab[0]);
  final weight = editHighlightToneWeight(sourceLightness);
  if (weight == 0.0 || sourceLightness <= 1e-6) return [r, g, b];

  final targetLightness = normalizedAmount < 0.0
      // The rational shoulder is monotonic even through the mask's soft toe.
      // Multiplying L by (1 - strength * weight) was not: its slope could
      // briefly reverse at the transition and flatten fine foliage detail.
      ? sourceLightness /
          (1.0 - normalizedAmount * editHighlightRecoveryMaximum * weight)
      : sourceLightness +
          (1.0 - sourceLightness) *
              normalizedAmount *
              editHighlightLiftMaximum *
              weight;
  final chromaScale = normalizedAmount < 0.0
      ? 1.0 - normalizedAmount * editHighlightNegativeChromaMaximum * weight
      : 1.0 - normalizedAmount * editHighlightPositiveChromaMaximum * weight;
  final targetLinear = _oklabToLinearSrgb([
    _clamp01(targetLightness),
    sourceLab[1] * chromaScale,
    sourceLab[2] * chromaScale,
  ]);
  final targetR = _linearToSrgbExtended(targetLinear[0]);
  final targetG = _linearToSrgbExtended(targetLinear[1]);
  final targetB = _linearToSrgbExtended(targetLinear[2]);
  final targetLuminance = _clamp01(
    0.2126 * targetR + 0.7152 * targetG + 0.0722 * targetB,
  );
  return _softHighlightGamutMapAtLuminance(
    targetR,
    targetG,
    targetB,
    targetLuminance,
  );
}

List<double> _rgbToHsv(double r, double g, double b) {
  final maxValue = math.max(r, math.max(g, b));
  final minValue = math.min(r, math.min(g, b));
  final delta = maxValue - minValue;
  var h = 0.0;
  if (delta != 0.0) {
    if (maxValue == r) {
      h = ((g - b) / delta) % 6.0;
    } else if (maxValue == g) {
      h = (b - r) / delta + 2.0;
    } else {
      h = (r - g) / delta + 4.0;
    }
    h /= 6.0;
    if (h < 0.0) h += 1.0;
  }
  final s = maxValue == 0.0 ? 0.0 : delta / maxValue;
  return [h, s, maxValue];
}

List<double> _hsvToRgb(double h, double s, double v) {
  if (s == 0.0) return [v, v, v];
  final scaled = (h % 1.0) * 6.0;
  final i = scaled.floor();
  final f = scaled - i;
  final p = v * (1.0 - s);
  final q = v * (1.0 - s * f);
  final t = v * (1.0 - s * (1.0 - f));
  return switch (i % 6) {
    0 => [v, t, p],
    1 => [q, v, p],
    2 => [p, v, t],
    3 => [p, q, v],
    4 => [t, p, v],
    _ => [v, p, q],
  };
}

/// Applies the same still-image adjustment model used by export and the
/// histogram worker. The image is changed in place to avoid another full-size
/// allocation in the save isolate.
img.Image applyEditAdjustments(img.Image image, EditAdjustments adjustments) {
  if (adjustments.isNeutral) return image;

  final exposure = exposureFactor(adjustments.exposure);
  final whiteBalance = editWhiteBalanceStages(
    temperature: adjustments.temperature,
    tint: adjustments.tint,
  );
  final hue = adjustments.hueDegrees / 360.0;

  for (final pixel in image) {
    // Exposure and white balance are both scene-referred operations: decode
    // sRGB, apply EV and the full Bradford-derived CAT in linear RGB, then
    // encode once before the remaining display-space controls.
    final sourceLinearRgb = [
      _srgbToLinear(pixel.rNormalized.toDouble()) * exposure,
      _srgbToLinear(pixel.gNormalized.toDouble()) * exposure,
      _srgbToLinear(pixel.bNormalized.toDouble()) * exposure,
    ];
    var linearRgb = _multiply3x3Vector(
      whiteBalance.temperatureMatrix,
      sourceLinearRgb,
    );
    if (adjustments.temperature != 0.0) {
      linearRgb = editTemperatureBlueSkyProtectLinear(
        sourceLinearRgb,
        linearRgb,
        adjustments.temperature,
      );
      linearRgb = editWarmTemperatureShapeLinear(
        sourceLinearRgb,
        linearRgb,
        adjustments.temperature,
      );
    }
    linearRgb = _multiply3x3Vector(whiteBalance.tintMatrix, linearRgb);
    if (adjustments.temperature != 0.0 || adjustments.tint != 0.0) {
      linearRgb = editTintSoftGamutMapLinear(linearRgb);
    }
    var r = _linearToSrgb(linearRgb[0]);
    var g = _linearToSrgb(linearRgb[1]);
    var b = _linearToSrgb(linearRgb[2]);

    final luminance = _clamp01(0.2126 * r + 0.7152 * g + 0.0722 * b);
    final saturation = adjustments.saturation.clamp(0.0, 2.0).toDouble();
    r = luminance + (r - luminance) * saturation;
    g = luminance + (g - luminance) * saturation;
    b = luminance + (b - luminance) * saturation;

    r = 0.5 + (r - 0.5) * adjustments.contrast.clamp(0.0, 2.0);
    g = 0.5 + (g - 0.5) * adjustments.contrast.clamp(0.0, 2.0);
    b = 0.5 + (b - 0.5) * adjustments.contrast.clamp(0.0, 2.0);

    final weights = editTonalWeights(
      0.2126 * _clamp01(r) + 0.7152 * _clamp01(g) + 0.0722 * _clamp01(b),
    );
    var toned = editHighlightToneMap(
      r,
      g,
      b,
      adjustments.highlights,
    );
    toned = _applyLuminanceTone(
      toned[0],
      toned[1],
      toned[2],
      weights.shadows,
      adjustments.shadows,
      strength: editSelectiveToneStrength,
    );
    toned = _applyLuminanceTone(
      toned[0],
      toned[1],
      toned[2],
      weights.whites,
      adjustments.whites,
      strength: editEndpointToneStrength,
    );
    toned = _applyLuminanceTone(
      toned[0],
      toned[1],
      toned[2],
      weights.blacks,
      adjustments.blacks,
      strength: editEndpointToneStrength,
    );
    r = toned[0];
    g = toned[1];
    b = toned[2];

    if (hue != 0.0) {
      final hsv = _rgbToHsv(_clamp01(r), _clamp01(g), _clamp01(b));
      final shifted = _hsvToRgb(hsv[0] + hue, hsv[1], hsv[2]);
      r = shifted[0];
      g = shifted[1];
      b = shifted[2];
    }

    pixel
      ..rNormalized = _clamp01(r)
      ..gNormalized = _clamp01(g)
      ..bNormalized = _clamp01(b);
  }
  return image;
}

class EditHistogram {
  final List<int> red;
  final List<int> green;
  final List<int> blue;
  final List<int> luminance;
  final int clippedShadows;
  final int clippedHighlights;
  final int sampleCount;

  const EditHistogram({
    required this.red,
    required this.green,
    required this.blue,
    required this.luminance,
    required this.clippedShadows,
    required this.clippedHighlights,
    required this.sampleCount,
  });

  factory EditHistogram.fromMap(Map<String, dynamic> map) => EditHistogram(
        red: List<int>.from(map['red'] as List),
        green: List<int>.from(map['green'] as List),
        blue: List<int>.from(map['blue'] as List),
        luminance: map['luminance'] == null
            ? List<int>.filled(256, 0)
            : List<int>.from(map['luminance'] as List),
        clippedShadows: map['clippedShadows'] as int,
        clippedHighlights: map['clippedHighlights'] as int,
        sampleCount: map['sampleCount'] as int,
      );
}

/// Computes a small, post-adjustment RGB histogram off the UI isolate.
Map<String, dynamic> editHistogramIsolate(Map<String, dynamic> job) {
  final bytes = job['bytes'] as Uint8List;
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    return {
      'red': List<int>.filled(256, 0),
      'green': List<int>.filled(256, 0),
      'blue': List<int>.filled(256, 0),
      'luminance': List<int>.filled(256, 0),
      'clippedShadows': 0,
      'clippedHighlights': 0,
      'sampleCount': 0,
    };
  }

  final maxDimension = math.max(decoded.width, decoded.height);
  final sampled = maxDimension > 240
      ? img.copyResize(
          decoded,
          width: decoded.width >= decoded.height
              ? 240
              : (decoded.width * 240 / decoded.height).round(),
          height: decoded.height >= decoded.width
              ? 240
              : (decoded.height * 240 / decoded.width).round(),
        )
      : decoded;
  applyEditAdjustments(
    sampled,
    EditAdjustments.fromMap(job['adjustments'] as Map<String, dynamic>),
  );

  final red = List<int>.filled(256, 0);
  final green = List<int>.filled(256, 0);
  final blue = List<int>.filled(256, 0);
  final luminance = List<int>.filled(256, 0);
  var clippedShadows = 0;
  var clippedHighlights = 0;
  var sampleCount = 0;
  for (final pixel in sampled) {
    final r = pixel.r.round().clamp(0, 255);
    final g = pixel.g.round().clamp(0, 255);
    final b = pixel.b.round().clamp(0, 255);
    red[r]++;
    green[g]++;
    blue[b]++;
    final luma = (0.2126 * r + 0.7152 * g + 0.0722 * b).round().clamp(0, 255);
    luminance[luma]++;
    if (r == 0 || g == 0 || b == 0) clippedShadows++;
    if (r == 255 || g == 255 || b == 255) clippedHighlights++;
    sampleCount++;
  }
  return {
    'red': red,
    'green': green,
    'blue': blue,
    'luminance': luminance,
    'clippedShadows': clippedShadows,
    'clippedHighlights': clippedHighlights,
    'sampleCount': sampleCount,
  };
}
