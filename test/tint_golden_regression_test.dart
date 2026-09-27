import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';

List<int> _render(List<int> source, EditAdjustments adjustments) {
  final image = img.Image(width: 1, height: 1)
    ..setPixelRgb(0, 0, source[0], source[1], source[2]);
  applyEditAdjustments(image, adjustments);
  final pixel = image.getPixel(0, 0);
  return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
}

List<double> _multiplyMatrixVector(List<double> matrix, List<double> value) => [
      matrix[0] * value[0] + matrix[1] * value[1] + matrix[2] * value[2],
      matrix[3] * value[0] + matrix[4] * value[1] + matrix[5] * value[2],
      matrix[6] * value[0] + matrix[7] * value[1] + matrix[8] * value[2],
    ];

List<double> _multiplyMatrices(List<double> left, List<double> right) {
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

double _srgbToLinear(double value) => value <= 0.04045
    ? value / 12.92
    : math.pow((value + 0.055) / 1.055, 2.4).toDouble();

double _linearToSrgb(double value) {
  final clamped = value.clamp(0.0, 1.0).toDouble();
  return clamped <= 0.0031308
      ? clamped * 12.92
      : 1.055 * math.pow(clamped, 1.0 / 2.4).toDouble() - 0.055;
}

List<int> _renderStaged(List<int> source, EditAdjustments adjustments) {
  final stages = editWhiteBalanceStages(
    temperature: adjustments.temperature,
    tint: adjustments.tint,
  );
  final sourceLinear = [
    _srgbToLinear(source[0] / 255.0),
    _srgbToLinear(source[1] / 255.0),
    _srgbToLinear(source[2] / 255.0),
  ];
  var linear = _multiplyMatrixVector(stages.temperatureMatrix, sourceLinear);
  if (adjustments.temperature != 0.0) {
    linear = editTemperatureBlueSkyProtectLinear(
      sourceLinear,
      linear,
      adjustments.temperature,
    );
  }
  linear = _multiplyMatrixVector(stages.tintMatrix, linear);
  if (adjustments.temperature != 0.0 || adjustments.tint != 0.0) {
    linear = editTintSoftGamutMapLinear(linear);
  }
  return [
    for (final value in linear)
      (_linearToSrgb(value) * 255.0).round().clamp(0, 255).toInt(),
  ];
}

void main() {
  test('approved Tint-only response is numerically golden', () {
    const points = [-100.0, -75.0, -50.0, -25.0, 0.0, 25.0, 50.0, 75.0, 100.0];
    const expectedMatrices = [
      [
        0.802490931281788,
        -0.425570464940615,
        -0.001549471473397,
        0.021641856530295,
        1.195417720549154,
        0.013744843197493,
        -0.006208663082548,
        -0.043555569478686,
        0.602739372575660
      ],
      [
        0.850887688718141,
        -0.322546462790518,
        -0.000761351421785,
        0.016460965041157,
        1.148705907733062,
        0.010658133895157,
        -0.004935054982611,
        -0.033994821448502,
        0.688327022000651
      ],
      [
        0.900098978660640,
        -0.216993489055627,
        -0.000232468553576,
        0.011148185481531,
        1.100443269599221,
        0.007340321385948,
        -0.003475276041177,
        -0.023564285326560,
        0.782734702579381
      ],
      [
        0.968745415475507,
        -0.068347205134218,
        0.000023041978928,
        0.003658124168550,
        1.031766936580199,
        0.002395149613328,
        -0.001147450308671,
        -0.007759889749463,
        0.927486665622738
      ],
      [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
      [
        1.031453364722398,
        0.069087412299647,
        -0.000308221900009,
        -0.003276594292029,
        0.967447187222944,
        -0.002493459803199,
        0.001320360087176,
        0.008146212511426,
        1.075008125020681
      ],
      [
        1.100041425395323,
        0.221451691342711,
        -0.001370595739559,
        -0.010976392289369,
        0.895131824979526,
        -0.008300711125783,
        0.004442776974929,
        0.027364910381245,
        1.255320500633913
      ],
      [
        1.149342386307073,
        0.332398181862316,
        -0.002623451933548,
        -0.016591227681551,
        0.841778903460489,
        -0.012796586385345,
        0.006982915107785,
        0.042451925576284,
        1.398177263941454
      ],
      [
        1.197730785597440,
        0.442644921651792,
        -0.004317156293066,
        -0.022178237777872,
        0.788111433185418,
        -0.017514319656255,
        0.009756560970680,
        0.058466816732665,
        1.550956291678868
      ],
    ];
    const expectedGains = [
      [0.375370994867776, 1.230804420276942, 0.552975140014426],
      [0.527579874505838, 1.175825006669376, 0.649397145569538],
      [0.682873021051437, 1.118931776466700, 0.755695141211644],
      [0.900421252320217, 1.037820210362077, 0.918579325564604],
      [1.0, 1.0, 1.0],
      [1.100232555122037, 0.961677133127717, 1.084474697619283],
      [1.320122520998475, 0.875854721564374, 1.287128187990087],
      [1.479117116235841, 0.812391089393593, 1.447612104625523],
      [1.636058550956165, 0.748418875751291, 1.619179669382213],
    ];
    const sources = [
      [128, 128, 128], // neutral gray
      [205, 150, 125], // skin-like
      [90, 140, 210], // sky-like
      [92, 130, 68], // foliage-like
      [16, 20, 28], // near-black
    ];
    const expectedPixels = [
      [
        [80, 140, 96],
        [161, 165, 91],
        [1, 152, 162],
        [0, 141, 50],
        [3, 23, 19]
      ],
      [
        [94, 137, 104],
        [173, 162, 100],
        [6, 151, 176],
        [37, 139, 49],
        [7, 22, 21]
      ],
      [
        [107, 134, 112],
        [184, 158, 108],
        [52, 147, 187],
        [61, 136, 56],
        [10, 21, 23]
      ],
      [
        [121, 130, 123],
        [198, 152, 119],
        [80, 142, 202],
        [83, 132, 64],
        [14, 20, 26]
      ],
      [
        [128, 128, 128],
        [205, 150, 125],
        [90, 140, 210],
        [92, 130, 68],
        [16, 20, 28]
      ],
      [
        [133, 125, 132],
        [210, 147, 130],
        [98, 137, 217],
        [99, 127, 71],
        [17, 19, 29]
      ],
      [
        [145, 120, 143],
        [223, 140, 141],
        [114, 131, 233],
        [113, 123, 79],
        [20, 18, 32]
      ],
      [
        [153, 116, 151],
        [231, 135, 149],
        [124, 126, 244],
        [122, 119, 85],
        [22, 17, 34]
      ],
      [
        [160, 111, 159],
        [239, 130, 157],
        [133, 121, 254],
        [130, 115, 90],
        [24, 16, 36]
      ],
    ];

    for (var pointIndex = 0; pointIndex < points.length; pointIndex++) {
      final adjustment = EditAdjustments.fromUi(tint: points[pointIndex]);
      final matrix = editWhiteBalanceMatrix(
        temperature: 0.0,
        tint: adjustment.tint,
      );
      final gains = editWhiteBalanceGains(
        temperature: 0.0,
        tint: adjustment.tint,
      );
      final shader = editPreviewShaderParameters(adjustment);

      for (var coefficient = 0; coefficient < 9; coefficient++) {
        expect(
          matrix[coefficient],
          closeTo(expectedMatrices[pointIndex][coefficient], 1e-12),
        );
      }
      for (var channel = 0; channel < 3; channel++) {
        expect(
            gains[channel], closeTo(expectedGains[pointIndex][channel], 1e-12));
      }
      expect(shader.whiteBalanceMatrix, orderedEquals(matrix));
      expect(shader.tintSoftGamut, points[pointIndex] == 0.0 ? 0.0 : 1.0);
      expect(shader.temperatureBlueProtection, 0.0);
      expect(shader.temperatureSoftGamut, 0.0);
      expect(
          shader.temperatureMatrix,
          orderedEquals(const [
            1.0,
            0.0,
            0.0,
            0.0,
            1.0,
            0.0,
            0.0,
            0.0,
            1.0,
          ]));
      expect(shader.tintMatrix, orderedEquals(matrix));

      for (var sourceIndex = 0; sourceIndex < sources.length; sourceIndex++) {
        expect(
          _render(sources[sourceIndex], adjustment),
          expectedPixels[pointIndex][sourceIndex],
        );
      }
    }
  });

  test('Temperature plus approved Tint keeps one exact pipeline', () {
    const adjustment = EditAdjustments(temperature: 0.5, tint: 0.5);
    const sourceRgb = [205, 150, 125];
    const expectedMatrix = [
      1.267591511259525,
      0.488527660787366,
      0.032189099608464,
      -0.023847387850854,
      0.819676733795131,
      0.001250459768787,
      -0.009705904255675,
      -0.019555662898344,
      0.718100686268821,
    ];
    const expectedGains = [
      1.788308271655355,
      0.797079805713063,
      0.688839119114801,
    ];
    final source = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, sourceRgb[0], sourceRgb[1], sourceRgb[2]);
    final bytes = Uint8List.fromList(img.encodePng(source));
    final exported = img.Image.from(source);
    applyEditAdjustments(exported, adjustment);
    final exportedPixel = exported.getPixel(0, 0);
    final shader = editPreviewShaderParameters(adjustment);
    final histogram = EditHistogram.fromMap(
      editHistogramIsolate({
        'bytes': bytes,
        'adjustments': adjustment.toMap(),
      }),
    );

    expect(shader.tintSoftGamut, 1.0);
    expect(shader.temperatureBlueProtection, 0.5);
    expect(shader.temperatureSoftGamut, 1.0);
    expect(
      shader.whiteBalanceMatrix,
      orderedEquals(editWhiteBalanceMatrix(temperature: 0.5, tint: 0.5)),
    );
    final matrix = editWhiteBalanceMatrix(temperature: 0.5, tint: 0.5);
    final gains = editWhiteBalanceGains(temperature: 0.5, tint: 0.5);
    for (var coefficient = 0; coefficient < 9; coefficient++) {
      expect(matrix[coefficient], closeTo(expectedMatrix[coefficient], 1e-12));
    }
    for (var channel = 0; channel < 3; channel++) {
      expect(gains[channel], closeTo(expectedGains[channel], 1e-12));
    }
    expect(
      [
        exportedPixel.r.toInt(),
        exportedPixel.g.toInt(),
        exportedPixel.b.toInt()
      ],
      [246, 133, 108],
    );
    expect(exportedPixel.r, greaterThan(exportedPixel.g));
    expect(exportedPixel.b, lessThan(exportedPixel.g));
    expect(histogram.red[exportedPixel.r.toInt()], 1);
    expect(histogram.green[exportedPixel.g.toInt()], 1);
    expect(histogram.blue[exportedPixel.b.toInt()], 1);
  });

  test('combined Temperature and Tint preserve staged sky protection', () {
    const sky = [90, 140, 210];
    const fixtures = [
      [128, 128, 128],
      [205, 150, 125],
      [90, 140, 210],
      [92, 130, 68],
      [16, 20, 28],
      [245, 240, 225],
    ];
    const expectedRgb = [
      [
        [30, 136, 186],
        [131, 161, 186],
        [0, 148, 216],
        [4, 134, 110],
        [0, 21, 42],
        [225, 241, 253],
      ],
      [
        [121, 118, 207],
        [197, 139, 207],
        [118, 128, 245],
        [89, 122, 122],
        [13, 17, 50],
        [238, 237, 252],
      ],
      [
        [141, 128, 48],
        [218, 150, 36],
        [76, 147, 148],
        [106, 130, 0],
        [13, 21, 15],
        [254, 242, 171],
      ],
      [
        [167, 114, 108],
        [246, 133, 108],
        [114, 129, 254],
        [136, 117, 54],
        [20, 17, 35],
        [253, 237, 235],
      ],
    ];
    for (final temperature in [-0.5, 0.5]) {
      for (final tint in [-0.5, 0.5]) {
        final adjustment = EditAdjustments(
          temperature: temperature,
          tint: tint,
        );
        final stages = editWhiteBalanceStages(
          temperature: temperature,
          tint: tint,
        );
        final shader = editPreviewShaderParameters(adjustment);
        final composed = _multiplyMatrices(
          stages.tintMatrix,
          stages.temperatureMatrix,
        );
        for (var index = 0; index < 9; index++) {
          expect(
              composed[index], closeTo(stages.compositeMatrix[index], 1e-12));
        }
        expect(shader.temperatureBlueProtection, temperature);
        expect(shader.temperatureSoftGamut, 1.0);
        expect(shader.tintSoftGamut, 1.0);
        final fixtureSet = (temperature > 0.0 ? 2 : 0) + (tint > 0.0 ? 1 : 0);
        for (var fixtureIndex = 0;
            fixtureIndex < fixtures.length;
            fixtureIndex++) {
          expect(
            _render(fixtures[fixtureIndex], adjustment),
            expectedRgb[fixtureSet][fixtureIndex],
          );
        }
        final exported = _render(sky, adjustment);
        final staged = _renderStaged(sky, adjustment);
        for (var channel = 0; channel < 3; channel++) {
          // The image package retains a tiny normalized-pixel quantization
          // difference at the black boundary; the staged math is otherwise
          // identical to the export pipeline.
          expect((exported[channel] - staged[channel]).abs(),
              lessThanOrEqualTo(1));
        }

        final protectedTemperature = _multiplyMatrixVector(
          stages.temperatureMatrix,
          [
            _srgbToLinear(sky[0] / 255.0),
            _srgbToLinear(sky[1] / 255.0),
            _srgbToLinear(sky[2] / 255.0),
          ],
        );
        final sourceLinear = [
          _srgbToLinear(sky[0] / 255.0),
          _srgbToLinear(sky[1] / 255.0),
          _srgbToLinear(sky[2] / 255.0),
        ];
        expect(
          editTemperatureBlueSkyProtectLinear(
            sourceLinear,
            protectedTemperature,
            temperature,
          ),
          isNot(orderedEquals(protectedTemperature)),
        );
      }

      final green =
          _render(sky, EditAdjustments(temperature: temperature, tint: -0.5));
      final magenta =
          _render(sky, EditAdjustments(temperature: temperature, tint: 0.5));
      expect(magenta[0], greaterThan(green[0]));
      expect(magenta[2], greaterThan(green[2]));
      expect(magenta[1], lessThan(green[1]));
    }
  });
}
