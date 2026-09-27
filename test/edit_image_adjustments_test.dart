import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photographers_reference_app/src/presentation/widgets/photo_adjustments_panel.dart';
import 'package:photographers_reference_app/src/utils/edit_combined_color_filter.dart';
import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';

List<int> _previewRgb(EditAdjustments adjustments, List<int> rgb) {
  final matrix = editPreviewColorMatrix(adjustments);
  int channel(double value) => value.round().clamp(0, 255).toInt();
  return [
    channel(matrix[0] * rgb[0] +
        matrix[1] * rgb[1] +
        matrix[2] * rgb[2] +
        matrix[4]),
    channel(matrix[5] * rgb[0] +
        matrix[6] * rgb[1] +
        matrix[7] * rgb[2] +
        matrix[9]),
    channel(matrix[10] * rgb[0] +
        matrix[11] * rgb[1] +
        matrix[12] * rgb[2] +
        matrix[14]),
  ];
}

void main() {
  test('neutral adjustments leave pixels unchanged', () {
    final image = img.Image(width: 2, height: 1)
      ..setPixelRgb(0, 0, 32, 96, 160)
      ..setPixelRgb(1, 0, 220, 180, 40);

    applyEditAdjustments(image, const EditAdjustments());

    expect(image.getPixel(0, 0).r, 32);
    expect(image.getPixel(0, 0).g, 96);
    expect(image.getPixel(0, 0).b, 160);
    expect(image.getPixel(1, 0).r, 220);
  });

  test('exposure uses linear-light EV stops at -1, 0, and +1', () {
    img.Image render(double stops) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, 128, 128, 128);
      applyEditAdjustments(image, EditAdjustments(exposure: stops));
      return image;
    }

    expect(render(-1).getPixel(0, 0).r, closeTo(93, 1));
    expect(render(0).getPixel(0, 0).r, 128);
    expect(render(1).getPixel(0, 0).r, closeTo(176, 1));
  });

  test('exposure factors are multiplicative and +5 clips monotonically', () {
    expect(exposureFactor(-5), closeTo(1 / 32, 1e-12));
    expect(exposureFactor(-1), closeTo(0.5, 1e-12));
    expect(exposureFactor(0), 1.0);
    expect(exposureFactor(1), closeTo(2.0, 1e-12));
    expect(exposureFactor(5), closeTo(32.0, 1e-12));

    img.Image atOneStop = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 16, 16, 16);
    img.Image atFiveStops = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 16, 16, 16);
    applyEditAdjustments(atOneStop, const EditAdjustments(exposure: 1));
    applyEditAdjustments(atFiveStops, const EditAdjustments(exposure: 5));
    expect(
        atFiveStops.getPixel(0, 0).r, greaterThan(atOneStop.getPixel(0, 0).r));
    expect(atFiveStops.getPixel(0, 0).r, lessThanOrEqualTo(255));
  });

  test('exposure and tonal controls move pixels in the expected direction', () {
    final image = img.Image(width: 2, height: 1)
      ..setPixelRgb(0, 0, 30, 30, 30)
      ..setPixelRgb(1, 0, 220, 220, 220);

    applyEditAdjustments(
      image,
      const EditAdjustments(
        exposure: 1.0,
        shadows: 60.0,
        highlights: -60.0,
      ),
    );

    expect(image.getPixel(0, 0).r, greaterThan(30));
    expect(image.getPixel(1, 0).r, lessThan(255));
  });

  test('Edit UI points map consistently to normalized export values', () {
    final adjustments = EditAdjustments.fromUi(
      exposure: 1.25,
      saturation: 25,
      temperature: 40,
      tint: 50,
      hue: -100,
      contrast: -50,
    );

    expect(adjustments.exposure, 1.25);
    expect(adjustments.saturation, 1.25);
    expect(adjustments.temperature, 0.4);
    expect(adjustments.tint, 0.5);
    expect(adjustments.hueDegrees, -45.0);
    expect(adjustments.contrast, 0.75);
    expect(EditAdjustments.fromUi(contrast: -100).contrast, 0.5);
    expect(EditAdjustments.fromUi(contrast: 100).contrast, 1.5);
  });

  test('Exposure and Saturation mappings remain regression-locked', () {
    expect(EditAdjustments.fromUi(exposure: -5).exposure, -5.0);
    expect(EditAdjustments.fromUi(exposure: 0).exposure, 0.0);
    expect(EditAdjustments.fromUi(exposure: 5).exposure, 5.0);
    expect(EditAdjustments.fromUi(saturation: -100).saturation, 0.0);
    expect(EditAdjustments.fromUi(saturation: 0).saturation, 1.0);
    expect(EditAdjustments.fromUi(saturation: 100).saturation, 2.0);

    img.Image desaturated = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 220, 90, 30);
    img.Image saturated = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 220, 90, 30);
    applyEditAdjustments(
      desaturated,
      EditAdjustments.fromUi(saturation: -100),
    );
    applyEditAdjustments(
      saturated,
      EditAdjustments.fromUi(saturation: 100),
    );
    expect(
        desaturated.getPixel(0, 0).r, closeTo(desaturated.getPixel(0, 0).g, 1));
    expect(saturated.getPixel(0, 0).r, greaterThan(220));
    expect(saturated.getPixel(0, 0).b, lessThan(30));

    List<int> render(EditAdjustments adjustments) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, 220, 90, 30);
      applyEditAdjustments(image, adjustments);
      final pixel = image.getPixel(0, 0);
      return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
    }

    expect(render(const EditAdjustments(exposure: -1.0)), [161, 63, 18]);
    expect(render(const EditAdjustments(exposure: 1.0)), [254, 124, 44]);
    expect(render(EditAdjustments.fromUi(saturation: -100)), [113, 113, 113]);
    expect(render(EditAdjustments.fromUi(saturation: 100)), [255, 66, 0]);
  });

  test('approved Contrast anchors, pivot, and midpoint curve are golden', () {
    const fixtures = [
      [2, 3, 5], // near-black
      [16, 20, 28], // deep shadow
      [64, 72, 80], // lower midtone
      [128, 128, 128], // pivot neighborhood
      [180, 172, 164], // upper midtone
      [224, 216, 200], // highlight
      [250, 247, 240], // near-white
      [220, 45, 35], // saturated red
      [45, 210, 65], // saturated green
      [40, 90, 225], // saturated blue
      [205, 150, 125], // skin-like
    ];
    const anchors = [-100.0, -75.0, -50.0, -25.0, 0.0, 25.0, 50.0, 75.0, 100.0];
    const expectedAnchors = [
      [
        [64, 65, 66],
        [71, 73, 77],
        [95, 99, 103],
        [127, 127, 127],
        [153, 149, 145],
        [175, 171, 163],
        [188, 187, 183],
        [173, 86, 81],
        [86, 168, 96],
        [83, 108, 176],
        [166, 138, 126]
      ],
      [
        [49, 49, 50],
        [57, 60, 65],
        [87, 92, 97],
        [127, 127, 127],
        [160, 155, 150],
        [187, 182, 172],
        [204, 202, 197],
        [185, 75, 69],
        [75, 179, 88],
        [72, 104, 188],
        [175, 141, 125]
      ],
      [
        [33, 34, 35],
        [43, 46, 52],
        [79, 85, 91],
        [127, 127, 127],
        [166, 160, 154],
        [199, 193, 181],
        [219, 217, 211],
        [196, 65, 58],
        [65, 189, 80],
        [61, 99, 200],
        [185, 144, 125]
      ],
      [
        [17, 18, 20],
        [29, 33, 40],
        [71, 78, 85],
        [127, 127, 127],
        [173, 166, 159],
        [211, 204, 190],
        [234, 232, 225],
        [208, 55, 46],
        [55, 199, 72],
        [50, 94, 212],
        [195, 147, 125]
      ],
      [
        [2, 3, 5],
        [16, 20, 28],
        [64, 72, 80],
        [128, 128, 128],
        [180, 172, 164],
        [224, 216, 200],
        [250, 247, 240],
        [220, 45, 35],
        [45, 210, 65],
        [40, 90, 225],
        [205, 150, 125]
      ],
      [
        [0, 0, 0],
        [2, 6, 15],
        [56, 65, 74],
        [128, 128, 128],
        [186, 177, 168],
        [236, 227, 209],
        [255, 255, 254],
        [231, 34, 23],
        [34, 220, 57],
        [29, 85, 237],
        [214, 152, 124]
      ],
      [
        [0, 0, 0],
        [0, 0, 3],
        [48, 58, 68],
        [128, 128, 128],
        [193, 183, 173],
        [248, 238, 218],
        [255, 255, 255],
        [243, 24, 11],
        [24, 230, 49],
        [18, 80, 249],
        [224, 155, 124]
      ],
      [
        [0, 0, 0],
        [0, 0, 0],
        [40, 51, 62],
        [128, 128, 128],
        [199, 188, 177],
        [255, 249, 227],
        [255, 255, 255],
        [254, 14, 0],
        [14, 240, 41],
        [7, 75, 255],
        [234, 158, 124]
      ],
      [
        [0, 0, 0],
        [0, 0, 0],
        [32, 44, 56],
        [128, 128, 128],
        [206, 194, 182],
        [255, 255, 236],
        [255, 255, 255],
        [255, 3, 0],
        [3, 251, 33],
        [0, 71, 255],
        [243, 161, 123]
      ],
    ];
    const midpointContrasts = [
      -87.5,
      -62.5,
      -37.5,
      -12.5,
      12.5,
      37.5,
      62.5,
      87.5
    ];
    const midpointFixtureIndices = [1, 2, 3, 5, 7];
    const expectedMidpoints = [
      [
        [64, 67, 71],
        [91, 96, 100],
        [127, 127, 127],
        [181, 177, 168],
        [179, 81, 75]
      ],
      [
        [50, 53, 59],
        [83, 89, 94],
        [127, 127, 127],
        [193, 188, 177],
        [191, 70, 63]
      ],
      [
        [36, 40, 46],
        [75, 82, 88],
        [127, 127, 127],
        [205, 199, 186],
        [202, 60, 52]
      ],
      [
        [22, 26, 34],
        [67, 75, 82],
        [127, 127, 127],
        [217, 210, 195],
        [214, 50, 40]
      ],
      [
        [9, 13, 21],
        [60, 68, 77],
        [128, 128, 128],
        [230, 221, 204],
        [225, 39, 29]
      ],
      [
        [0, 0, 9],
        [52, 61, 71],
        [128, 128, 128],
        [242, 232, 213],
        [237, 29, 17]
      ],
      [
        [0, 0, 0],
        [44, 54, 65],
        [128, 128, 128],
        [254, 243, 222],
        [248, 19, 6]
      ],
      [
        [0, 0, 0],
        [36, 47, 59],
        [128, 128, 128],
        [255, 254, 231],
        [255, 8, 0]
      ],
    ];

    List<int> render(List<int> source, double contrast) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, source[0], source[1], source[2]);
      applyEditAdjustments(image, EditAdjustments.fromUi(contrast: contrast));
      final pixel = image.getPixel(0, 0);
      return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
    }

    for (var anchorIndex = 0; anchorIndex < anchors.length; anchorIndex++) {
      final shader = editPreviewShaderParameters(
        EditAdjustments.fromUi(contrast: anchors[anchorIndex]),
      );
      expect(
          shader.contrast, closeTo(1.0 + anchors[anchorIndex] / 200.0, 1e-12));
      for (var fixtureIndex = 0;
          fixtureIndex < fixtures.length;
          fixtureIndex++) {
        final output = render(fixtures[fixtureIndex], anchors[anchorIndex]);
        expect(output, expectedAnchors[anchorIndex][fixtureIndex]);
        for (final channel in output) {
          expect(channel, inInclusiveRange(0, 255));
        }
      }
      final neutral = expectedAnchors[anchorIndex][3];
      expect(neutral[0], neutral[1]);
      expect(neutral[1], neutral[2]);
    }

    expect(expectedAnchors[4], orderedEquals(fixtures));
    for (var midpointIndex = 0;
        midpointIndex < midpointContrasts.length;
        midpointIndex++) {
      for (var fixtureIndex = 0;
          fixtureIndex < midpointFixtureIndices.length;
          fixtureIndex++) {
        expect(
          render(
            fixtures[midpointFixtureIndices[fixtureIndex]],
            midpointContrasts[midpointIndex],
          ),
          expectedMidpoints[midpointIndex][fixtureIndex],
        );
      }
    }

    for (var fixtureIndex = 0; fixtureIndex < fixtures.length; fixtureIndex++) {
      for (var channel = 0; channel < 3; channel++) {
        final values = [
          for (var anchorIndex = 0; anchorIndex < anchors.length; anchorIndex++)
            expectedAnchors[anchorIndex][fixtureIndex][channel],
        ];
        final risesFromPivot = fixtures[fixtureIndex][channel] >= 128;
        for (var index = 1; index < values.length; index++) {
          expect(
            values[index],
            risesFromPivot
                ? greaterThanOrEqualTo(values[index - 1])
                : lessThanOrEqualTo(values[index - 1]),
          );
        }
      }
    }
    for (final anchor in expectedAnchors) {
      expect(anchor[7][0], greaterThan(anchor[7][1]));
      expect(anchor[7][1], greaterThan(anchor[7][2]));
      expect(anchor[8][1], greaterThan(anchor[8][2]));
      expect(anchor[8][2], greaterThan(anchor[8][0]));
      expect(anchor[9][2], greaterThan(anchor[9][1]));
      expect(anchor[9][1], greaterThanOrEqualTo(anchor[9][0]));
    }
  });

  test('Contrast shares approved preview, export, and histogram pipeline', () {
    const fixtures = [
      [2, 3, 5],
      [16, 20, 28],
      [64, 72, 80],
      [128, 128, 128],
      [180, 172, 164],
      [224, 216, 200],
      [250, 247, 240],
      [220, 45, 35],
      [45, 210, 65],
      [40, 90, 225],
      [205, 150, 125],
    ];
    final adjustments = [
      EditAdjustments.fromUi(
          exposure: 1,
          saturation: 35,
          temperature: 50,
          tint: -50,
          contrast: 50),
      EditAdjustments.fromUi(
          exposure: -1,
          saturation: -25,
          temperature: -50,
          tint: 50,
          contrast: -50),
    ];
    const expected = [
      [
        [0, 0, 0],
        [0, 11, 0],
        [98, 96, 0],
        [214, 191, 19],
        [255, 255, 133],
        [255, 255, 255],
        [255, 255, 255],
        [255, 113, 95],
        [255, 255, 255],
        [5, 141, 255],
        [255, 238, 180]
      ],
      [
        [32, 32, 36],
        [37, 39, 53],
        [63, 66, 94],
        [97, 96, 134],
        [125, 120, 164],
        [149, 143, 194],
        [165, 162, 208],
        [129, 56, 73],
        [76, 135, 109],
        [67, 75, 151],
        [134, 109, 138]
      ],
    ];
    for (var adjustmentIndex = 0;
        adjustmentIndex < adjustments.length;
        adjustmentIndex++) {
      final source = img.Image(width: fixtures.length, height: 1);
      for (var fixtureIndex = 0;
          fixtureIndex < fixtures.length;
          fixtureIndex++) {
        final fixture = fixtures[fixtureIndex];
        source.setPixelRgb(fixtureIndex, 0, fixture[0], fixture[1], fixture[2]);
      }
      final bytes = Uint8List.fromList(img.encodePng(source));
      final exported = img.Image.from(source);
      applyEditAdjustments(exported, adjustments[adjustmentIndex]);
      final histogram = EditHistogram.fromMap(editHistogramIsolate({
        'bytes': bytes,
        'adjustments': adjustments[adjustmentIndex].toMap(),
      }));
      final shader = editPreviewShaderParameters(adjustments[adjustmentIndex]);
      expect(shader.contrast, adjustments[adjustmentIndex].contrast);
      for (var fixtureIndex = 0;
          fixtureIndex < fixtures.length;
          fixtureIndex++) {
        final pixel = exported.getPixel(fixtureIndex, 0);
        final rgb = [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
        expect(rgb, expected[adjustmentIndex][fixtureIndex]);
        expect(histogram.red[rgb[0]], greaterThanOrEqualTo(1));
        expect(histogram.green[rgb[1]], greaterThanOrEqualTo(1));
        expect(histogram.blue[rgb[2]], greaterThanOrEqualTo(1));
      }
    }
  });

  test('tonal masks are smooth, overlapping, and calibrated', () {
    expect(editSelectiveToneStrength, closeTo(2.34, 1e-12));
    expect(editHighlightMaskStart, closeTo(0.50, 1e-12));
    expect(editHighlightMaskEnd, closeTo(0.92, 1e-12));

    final shadows = editTonalWeights(0.0);
    final midtones = editTonalWeights(0.5);
    final upperMidtones = editTonalWeights(0.7);
    final highlights = editTonalWeights(1.0);
    expect(shadows.shadows, closeTo(1.0, 1e-12));
    expect(shadows.blacks, closeTo(1.0, 1e-12));
    expect(highlights.highlights, closeTo(1.0, 1e-12));
    expect(highlights.whites, closeTo(1.0, 1e-12));
    // The public helper receives perceptual lightness. Its toe protects
    // ordinary midtones; actual image pixels first convert linear sRGB to
    // OKLab before taking this weight.
    expect(midtones.highlights, 0.0);
    expect(upperMidtones.highlights, greaterThan(0.0));
    expect(midtones.shadows, greaterThan(0.0));
    expect(midtones.whites, lessThan(upperMidtones.highlights));
    expect(midtones.blacks, lessThan(midtones.shadows));

    final justBelow = editTonalWeights(0.699);
    final justAbove = editTonalWeights(0.701);
    expect(
      (justAbove.highlights - justBelow.highlights).abs(),
      lessThan(0.01),
    );
    expect(
      (justAbove.shadows - justBelow.shadows).abs(),
      lessThan(0.01),
    );
    expect(editTonalWeights(0.2).highlights, 0.0);
    expect(editTonalWeights(0.8).shadows, 0.0);
  });

  test('Highlights use calibrated perceptual shoulder anchors', () {
    const source = 220.0 / 255.0;
    final expected = <double, double>{
      // These anchors replace the rejected gamma-RGB scale model. They are
      // calibrated against the +26/+49/+100 and -25/-50/-76/-100 comparison
      // series: positive travel is deliberately gentle, while negative travel
      // retains a dense, non-clipped shoulder.
      -100.0: 0.5608329607094122,
      -75.0: 0.6177802469084522,
      -50.0: 0.6849622698596027,
      -25.0: 0.7652661674548109,
      0.0: source,
      25.0: 0.8727969981840918,
      26.0: 0.8731995280996359,
      50.0: 0.8828707000076692,
      75.0: 0.8929660891172888,
      100.0: 0.9030830266377735,
    };

    for (final entry in expected.entries) {
      final mapped = editHighlightToneMap(source, source, source, entry.key);
      expect(mapped, hasLength(3));
      for (final channel in mapped) {
        // pow/cube-root stages are deterministic to far better than one
        // encoded 8-bit code value, but differ by a few 1e-7 between Dart
        // runtimes. Keep a tight numeric anchor without asserting false
        // platform-bit identity for transcendental functions.
        expect(channel, closeTo(entry.value, 1e-6));
      }
    }

    // Zero is a literal identity, including values that are temporarily
    // outside display gamut after a preceding saturation/contrast operation.
    expect(
      editHighlightToneMap(1.08, -0.03, 0.52, 0.0),
      orderedEquals([1.08, -0.03, 0.52]),
    );
  });

  test('Highlights are selective, monotonic, smooth, hue-safe, and bounded',
      () {
    double luminance(List<double> rgb) =>
        0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
    double chromaAngle(List<double> rgb) {
      final luma = luminance(rgb);
      return math.atan2(rgb[2] - luma, rgb[0] - luma);
    }

    for (final amount in [
      -100.0,
      -75.0,
      -50.0,
      -25.0,
      25.0,
      50.0,
      75.0,
      100.0
    ]) {
      var previous = -1.0;
      for (var index = 0; index <= 2048; index++) {
        final input = index / 2048.0;
        final output = editHighlightToneMap(input, input, input, amount)[0];
        expect(output.isFinite, isTrue);
        expect(output, inInclusiveRange(0.0, 1.0));
        expect(output + 1e-12, greaterThanOrEqualTo(previous));
        if (index > 0) {
          expect((output - previous).abs(), lessThan(0.002));
        }
        previous = output;
      }
    }

    final dark = editHighlightToneMap(0.30, 0.30, 0.30, 100.0);
    final midtone = editHighlightToneMap(0.45, 0.45, 0.45, 100.0);
    final brightDown = editHighlightToneMap(0.86, 0.86, 0.86, -100.0);
    final brightUp = editHighlightToneMap(0.86, 0.86, 0.86, 100.0);
    expect(dark, orderedEquals([0.30, 0.30, 0.30]));
    expect(midtone[0] - 0.45, lessThan(0.03));
    expect(brightDown[0], lessThan(0.60));
    expect(brightDown[0], greaterThan(0.50));
    expect(brightUp[0], greaterThan(0.89));
    expect(brightUp[0], lessThan(0.92));

    // This sample intentionally reaches the gamut boundary. The soft map
    // keeps finite, non-clipped channels and does not collapse its chroma.
    const saturated = [0.98, 0.42, 0.15];
    final mapped = editHighlightToneMap(
      saturated[0],
      saturated[1],
      saturated[2],
      100.0,
    );
    for (final channel in mapped) {
      expect(channel.isFinite, isTrue);
      expect(channel, inInclusiveRange(0.0, 1.0));
    }
    expect(mapped[0], lessThan(1.0));
    expect(mapped[0] - mapped[2], greaterThan(0.70));

    // A skin-like in-gamut colour keeps its hue direction, rather than taking
    // the saturated boundary's unavoidable gamut-compression hue change.
    const skin = [0.72, 0.62, 0.42];
    final skinDown = editHighlightToneMap(skin[0], skin[1], skin[2], -100.0);
    expect(
      (chromaAngle(skinDown) - chromaAngle(skin)).abs(),
      lessThan(0.02),
    );
  });

  test('Highlights reproduce the reference series tonal and chroma direction',
      () {
    double luminance(List<double> rgb) =>
        0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
    double chroma(List<double> rgb) =>
        math.max(rgb[0], math.max(rgb[1], rgb[2])) -
        math.min(rgb[0], math.min(rgb[1], rgb[2]));

    // Synthetic sky, light foliage, skin, black clothing, and road swatches
    // cover the stable ROIs used in the seven side-by-side screenshots. The
    // Lightroom series gains colour density in a recovered blue sky; the old
    // RGB scale instead made it greyer. Bright foliage must darken on the
    // negative side without moving the dark foreground.
    const sky = [0.28, 0.52, 0.92];
    const foliage = [0.72, 0.62, 0.42];
    const skin = [0.72, 0.62, 0.42];
    const foreground = [0.20, 0.23, 0.28];

    final skyDown = editHighlightToneMap(sky[0], sky[1], sky[2], -100.0);
    final skyUp = editHighlightToneMap(sky[0], sky[1], sky[2], 100.0);
    final foliageDown =
        editHighlightToneMap(foliage[0], foliage[1], foliage[2], -100.0);
    final skinDown = editHighlightToneMap(skin[0], skin[1], skin[2], -25.0);
    final foregroundDown = editHighlightToneMap(
      foreground[0],
      foreground[1],
      foreground[2],
      -100.0,
    );

    expect(luminance(skyDown), lessThan(luminance(sky)));
    expect(chroma(skyDown), greaterThan(chroma(sky)));
    expect(luminance(skyUp), greaterThan(luminance(sky)));
    expect(chroma(skyUp), lessThan(chroma(sky)));
    expect(luminance(foliageDown), lessThan(luminance(foliage)));
    expect(
      (luminance(skinDown) - luminance(skin)).abs(),
      lessThan(0.08),
    );
    expect(foregroundDown, orderedEquals(foreground));
  });

  test('GPU Highlights shader retains the CPU perceptual-shoulder contract',
      () {
    // The runtime effect has no software rasterizer in this test environment.
    // Lock the constants and the linear-sRGB/OKLab ordering here, while the
    // macOS build validates that the same source compiles for the GPU.
    final shader = File('shaders/edit_adjustments.frag').readAsStringSync();
    expect(shader, contains('linearSrgbToOklab(srgbToLinear(base))'));
    expect(shader, contains('smoothstep(0.50, 0.92'));
    expect(shader, contains('normalizedAmount * 0.38 * weight'));
    expect(shader, contains('normalizedAmount * 0.14 * weight'));
    expect(shader, contains('normalizedAmount * 0.30 * weight'));
    expect(shader, contains('normalizedAmount * 0.18 * weight'));
    expect(shader, contains('linearToSrgbExtended(targetLinear.r)'));

    for (final point in [-100.0, -76.0, -50.0, -25.0, 0.0, 26.0, 49.0, 100.0]) {
      final adjustment = EditAdjustments.fromUi(highlights: point);
      expect(editPreviewShaderParameters(adjustment).highlights, point);
    }
  });

  test('zero Highlights preserves frozen controls; export and histogram agree',
      () {
    final source = img.Image(width: 6, height: 1);
    const fixtures = [
      [24, 32, 48],
      [92, 110, 136],
      [150, 142, 124],
      [200, 178, 104],
      [230, 206, 116],
      [252, 236, 188],
    ];
    for (var x = 0; x < fixtures.length; x++) {
      source.setPixelRgb(x, 0, fixtures[x][0], fixtures[x][1], fixtures[x][2]);
    }
    final sourceBytes = Uint8List.fromList(img.encodePng(source));
    final frozen = EditAdjustments.fromUi(
      exposure: 0.75,
      saturation: 28.0,
      temperature: 45.0,
      tint: -35.0,
      contrast: 30.0,
    );
    final withZeroHighlights = EditAdjustments.fromUi(
      exposure: 0.75,
      saturation: 28.0,
      temperature: 45.0,
      tint: -35.0,
      contrast: 30.0,
      highlights: 0.0,
    );
    final baseline = img.Image.from(source);
    final zero = img.Image.from(source);
    applyEditAdjustments(baseline, frozen);
    applyEditAdjustments(zero, withZeroHighlights);
    for (var x = 0; x < fixtures.length; x++) {
      final before = baseline.getPixel(x, 0);
      final after = zero.getPixel(x, 0);
      expect(after.r, before.r);
      expect(after.g, before.g);
      expect(after.b, before.b);
    }

    final highlights = EditAdjustments.fromUi(
      exposure: 0.75,
      saturation: 28.0,
      temperature: 45.0,
      tint: -35.0,
      contrast: 30.0,
      highlights: -50.0,
    );
    final exported = img.Image.from(source);
    applyEditAdjustments(exported, highlights);
    final histogram = EditHistogram.fromMap(editHistogramIsolate({
      'bytes': sourceBytes,
      'adjustments': highlights.toMap(),
    }));
    for (final pixel in exported) {
      expect(histogram.red[pixel.r.toInt()], greaterThanOrEqualTo(1));
      expect(histogram.green[pixel.g.toInt()], greaterThanOrEqualTo(1));
      expect(histogram.blue[pixel.b.toInt()], greaterThanOrEqualTo(1));
    }
  });

  test('selective tones are monotonic, chroma-preserving, and clipped safely',
      () {
    final shadows = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 24, 24, 24);
    final highlights = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 220, 220, 220);
    final colored = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 220, 110, 55);

    applyEditAdjustments(
      shadows,
      const EditAdjustments(shadows: 50.0),
    );
    applyEditAdjustments(
      highlights,
      const EditAdjustments(highlights: 50.0),
    );
    applyEditAdjustments(
      colored,
      const EditAdjustments(highlights: 25.0),
    );

    expect(shadows.getPixel(0, 0).r, greaterThan(24));
    expect(highlights.getPixel(0, 0).r, greaterThan(220));
    expect(highlights.getPixel(0, 0).r, lessThanOrEqualTo(255));
    expect(colored.getPixel(0, 0).r, lessThanOrEqualTo(255));
    // Highlights now make their small documented OKLab chroma correction;
    // ensure it remains a bounded colour-density adjustment rather than an
    // RGB-channel clip or hue collapse.
    expect(
      colored.getPixel(0, 0).r / colored.getPixel(0, 0).g,
      inInclusiveRange(1.80, 2.05),
    );
    expect(
      colored.getPixel(0, 0).g / colored.getPixel(0, 0).b,
      inInclusiveRange(1.80, 2.05),
    );

    final negative = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 220, 160, 80);
    applyEditAdjustments(
      negative,
      const EditAdjustments(
        highlights: -100.0,
        shadows: -100.0,
        whites: -100.0,
        blacks: -100.0,
      ),
    );
    final negativePixel = negative.getPixel(0, 0);
    expect(negativePixel.r, greaterThan(0));
    expect(negativePixel.g, greaterThan(0));
    expect(negativePixel.b, greaterThan(0));
  });

  test('temperature and tint move channels in the expected directions', () {
    final temperatureImage = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 128, 128, 128);
    applyEditAdjustments(
      temperatureImage,
      EditAdjustments.fromUi(temperature: 100),
    );
    expect(temperatureImage.getPixel(0, 0).r,
        greaterThan(temperatureImage.getPixel(0, 0).b));

    final tintImage = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 128, 128, 128);
    applyEditAdjustments(tintImage, EditAdjustments.fromUi(tint: 100));
    expect(tintImage.getPixel(0, 0).r, greaterThan(tintImage.getPixel(0, 0).g));
    expect(tintImage.getPixel(0, 0).b, greaterThan(tintImage.getPixel(0, 0).g));

    final neutralGains = editWhiteBalanceGains(temperature: 0, tint: 0);
    final warmGains = editWhiteBalanceGains(temperature: 1, tint: 0);
    final coolGains = editWhiteBalanceGains(temperature: -1, tint: 0);
    final magentaGains = editWhiteBalanceGains(temperature: 0, tint: 1);
    final greenGains = editWhiteBalanceGains(temperature: 0, tint: -1);
    final combinedGains = editWhiteBalanceGains(temperature: 1, tint: 1);
    expect(neutralGains, [1.0, 1.0, 1.0]);
    expect(warmGains[0], greaterThan(warmGains[1]));
    expect(warmGains[1], greaterThan(warmGains[2]));
    expect(coolGains[2], greaterThan(coolGains[1]));
    expect(coolGains[1], greaterThan(coolGains[0]));
    expect(magentaGains[0], greaterThan(1.0));
    expect(magentaGains[2], greaterThan(1.0));
    expect(magentaGains[0], greaterThan(magentaGains[1]));
    expect(magentaGains[2], greaterThan(magentaGains[1]));
    expect(greenGains[1], greaterThan(greenGains[0]));
    expect(greenGains[1], greaterThan(greenGains[2]));
    expect(combinedGains[0], greaterThan(combinedGains[1]));
    expect(combinedGains[2], greaterThan(combinedGains[1]));

    final temperatureMatrix = editPreviewColorMatrix(
      EditAdjustments.fromUi(temperature: 100),
    );
    final temperatureTransform = editPreviewWhiteBalanceMatrix(
      temperature: 1,
      tint: 0,
    );
    expect(temperatureMatrix[0], closeTo(temperatureTransform[0], 1e-10));
    expect(temperatureMatrix[1], closeTo(temperatureTransform[1], 1e-10));
    expect(temperatureMatrix[2], closeTo(temperatureTransform[2], 1e-10));
    expect(temperatureMatrix[5], closeTo(temperatureTransform[3], 1e-10));
    expect(temperatureMatrix[6], closeTo(temperatureTransform[4], 1e-10));
    expect(temperatureMatrix[7], closeTo(temperatureTransform[5], 1e-10));
    expect(temperatureMatrix[10], closeTo(temperatureTransform[6], 1e-10));
    expect(temperatureMatrix[11], closeTo(temperatureTransform[7], 1e-10));
    expect(temperatureMatrix[12], closeTo(temperatureTransform[8], 1e-10));
    final tintMatrix = editPreviewColorMatrix(
      EditAdjustments.fromUi(tint: 100),
    );
    final tintTransform =
        editPreviewWhiteBalanceMatrix(temperature: 0, tint: 1);
    expect(tintMatrix[0], closeTo(tintTransform[0], 1e-10));
    expect(tintMatrix[1], closeTo(tintTransform[1], 1e-10));
    expect(tintMatrix[2], closeTo(tintTransform[2], 1e-10));
    expect(tintMatrix[5], closeTo(tintTransform[3], 1e-10));
    expect(tintMatrix[6], closeTo(tintTransform[4], 1e-10));
    expect(tintMatrix[7], closeTo(tintTransform[5], 1e-10));
    expect(tintMatrix[10], closeTo(tintTransform[6], 1e-10));
    expect(tintMatrix[11], closeTo(tintTransform[7], 1e-10));
    expect(tintMatrix[12], closeTo(tintTransform[8], 1e-10));
    final linearTemperatureTransform = editWhiteBalanceMatrix(
      temperature: 1,
      tint: 0,
    );
    expect(linearTemperatureTransform[1].abs(), greaterThan(1e-6));
    expect(linearTemperatureTransform[3].abs(), greaterThan(1e-6));
  });

  test('temperature uses symmetric mired endpoints and Bradford direction', () {
    final warmMired = editD65Mired + editTemperatureMiredDelta;
    final coolMired = editD65Mired - editTemperatureMiredDelta;
    expect(editWarmWhitePointKelvin, closeTo(1e6 / warmMired, 1e-10));
    expect(
      editCoolWhitePointKelvin,
      closeTo(1e6 / coolMired, 1e-10),
    );
    expect(warmMired - editD65Mired, closeTo(editD65Mired - coolMired, 1e-10));

    final warm = editWhiteBalanceGains(temperature: 1, tint: 0);
    final cool = editWhiteBalanceGains(temperature: -1, tint: 0);
    final combined = editWhiteBalanceGains(temperature: 1, tint: 1);
    const luma = [0.2126, 0.7152, 0.0722];
    final warmLuma = warm[0] * luma[0] + warm[1] * luma[1] + warm[2] * luma[2];
    final coolLuma = cool[0] * luma[0] + cool[1] * luma[1] + cool[2] * luma[2];
    expect(editTemperatureEndpointLightnessStops, 0.0);
    expect(editTemperatureChromaStrength, 3.8);
    expect(warm[0], greaterThan(warm[1]));
    expect(warm[2], lessThan(warm[1]));
    expect(math.log(warm[0] / warm[1]) / math.ln2, greaterThan(0.2));
    expect(cool[2], greaterThan(cool[1]));
    expect(cool[1], greaterThan(cool[0]));
    expect(warmLuma, closeTo(1.0, 1e-3));
    expect(coolLuma, closeTo(1.0, 1e-3));
    expect(combined[0], greaterThan(combined[1]));
    expect(combined[2], greaterThan(combined[1]));
  });

  test('temperature keeps Lightroom-like warm and cool color direction', () {
    final warm = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 210, 210, 210);
    final cool = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 210, 210, 210);
    applyEditAdjustments(warm, EditAdjustments.fromUi(temperature: 100));
    applyEditAdjustments(cool, EditAdjustments.fromUi(temperature: -100));

    final warmPixel = warm.getPixel(0, 0);
    final coolPixel = cool.getPixel(0, 0);
    expect(warmPixel.r, greaterThan(warmPixel.b));
    expect(warmPixel.g, greaterThan(warmPixel.b));
    expect(warmPixel.r, greaterThan(warmPixel.g));
    expect((warmPixel.r - warmPixel.g).abs(), greaterThan(20));
    expect(coolPixel.b, greaterThan(coolPixel.r));
    expect(coolPixel.b, greaterThan(coolPixel.g));
    expect(warmPixel.r, lessThanOrEqualTo(255));
    expect(warmPixel.g, lessThanOrEqualTo(255));
    expect(coolPixel.b, lessThanOrEqualTo(255));
  });

  test('temperature does not add a green cast to skin or sky colors', () {
    final skin = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 205, 150, 125);
    final sky = img.Image(width: 1, height: 1)..setPixelRgb(0, 0, 90, 140, 210);
    final neutral = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 180, 180, 180);

    applyEditAdjustments(skin, EditAdjustments.fromUi(temperature: 100));
    applyEditAdjustments(sky, EditAdjustments.fromUi(temperature: 100));
    applyEditAdjustments(neutral, const EditAdjustments());

    final skinPixel = skin.getPixel(0, 0);
    final skyPixel = sky.getPixel(0, 0);
    final neutralPixel = neutral.getPixel(0, 0);
    expect(skinPixel.r, greaterThan(skinPixel.g));
    expect(skinPixel.g, greaterThan(skinPixel.b));
    expect(skyPixel.g, lessThanOrEqualTo(math.max(skyPixel.r, skyPixel.b)));
    expect(neutralPixel.r, 180);
    expect(neutralPixel.g, 180);
    expect(neutralPixel.b, 180);
  });

  test(
      'Temperature endpoints retain range and color direction on JPEG fixtures',
      () {
    final fixtures = <List<int>>[
      [128, 128, 128], // neutral
      [205, 150, 125], // skin
      [92, 130, 68], // foliage
      [90, 140, 210], // sky
    ];
    List<int> render(List<int> rgb, double temperature) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, rgb[0], rgb[1], rgb[2]);
      applyEditAdjustments(
        image,
        EditAdjustments.fromUi(temperature: temperature),
      );
      final pixel = image.getPixel(0, 0);
      return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
    }

    for (final fixture in fixtures) {
      final warm = render(fixture, 100);
      final cool = render(fixture, -100);
      for (final pixel in [warm, cool]) {
        for (final channel in pixel) {
          expect(channel, inInclusiveRange(0, 255));
        }
      }
    }

    final skinWarm = render(fixtures[1], 100);
    final skyCool = render(fixtures[3], -100);
    expect(skinWarm[0], greaterThan(skinWarm[1]));
    expect(skinWarm[1], greaterThan(skinWarm[2]));
    expect(skyCool[2], greaterThan(skyCool[1]));
    expect(skyCool[1], greaterThan(skyCool[0]));
  });

  test('Temperature response is monotonic at Lightroom comparison points', () {
    double warmChroma(double uiPoint) {
      final gains = editWhiteBalanceGains(
        temperature: uiPoint / 100.0,
        tint: 0,
      );
      return math.log(gains[0] / gains[2]);
    }

    double coolChroma(double uiPoint) {
      final gains = editWhiteBalanceGains(
        temperature: uiPoint / 100.0,
        tint: 0,
      );
      return math.log(gains[2] / gains[0]);
    }

    final warm = [25.0, 50.0, 75.0].map(warmChroma).toList();
    final cool = [-25.0, -50.0, -75.0].map(coolChroma).toList();
    expect(warm[0], greaterThan(0));
    expect(warm[1], greaterThan(warm[0]));
    expect(warm[2], greaterThan(warm[1]));
    expect(cool[0], greaterThan(0));
    expect(cool[1], greaterThan(cool[0]));
    expect(cool[2], greaterThan(cool[1]));
    // Warm gain response remains monotonic, but its upper range now has a
    // smaller increment than its +25..+50 rise instead of accelerating into
    // neon orange/yellow.
    expect(warm[2] - warm[1], lessThan(warm[1] - warm[0]));
  });

  test('Temperature anchor interpolation and zero neighborhood are golden', () {
    const midpointPoints = [-87.5, -62.5, -37.5, -12.5, 12.5, 37.5, 62.5, 87.5];
    const midpointGains = [
      [0.035323133885194, 0.861579391576249, 5.211755136851447],
      [0.313164561308130, 0.968520865050452, 3.334281046839455],
      [0.627974802594248, 1.013181800311803, 1.964888274036856],
      [0.922170787731691, 1.007186564135008, 1.157986978654921],
      [1.086594281499486, 0.989064427266366, 0.853340406818625],
      [1.391486740907193, 0.937242899048367, 0.468889161824633],
      [1.636282019970120, 0.884071469339552, 0.274771851561005],
      [1.857492653824555, 0.830247651065252, 0.156564290235885],
    ];
    const zeroNeighborPoints = [-1.0, 0.0, 1.0];
    const zeroNeighborGains = [
      [0.996418629289813, 1.000462319292317, 1.005966047854856],
      [1.0, 1.0, 1.0],
      [1.003496680050747, 0.999604421744327, 0.993622207613139],
    ];

    for (var index = 0; index < midpointPoints.length; index++) {
      final gains = editWhiteBalanceGains(
        temperature: midpointPoints[index] / 100.0,
        tint: 0.0,
      );
      for (var channel = 0; channel < 3; channel++) {
        expect(gains[channel], closeTo(midpointGains[index][channel], 1e-12));
      }
    }
    for (var index = 0; index < zeroNeighborPoints.length; index++) {
      final gains = editWhiteBalanceGains(
        temperature: zeroNeighborPoints[index] / 100.0,
        tint: 0.0,
      );
      for (var channel = 0; channel < 3; channel++) {
        expect(
          gains[channel],
          closeTo(zeroNeighborGains[index][channel], 1e-12),
        );
      }
    }
  });

  test('Temperature keeps neutral linear lightness and finite safe pixels', () {
    const luma = [0.2126, 0.7152, 0.0722];
    for (final point in [-75.0, -50.0, -25.0, 0.0, 25.0, 50.0, 75.0]) {
      final matrix = editWhiteBalanceMatrix(
        temperature: point / 100.0,
        tint: 0,
      );
      expect(matrix.every((value) => value.isFinite), isTrue);
      final gains = editWhiteBalanceGains(
        temperature: point / 100.0,
        tint: 0,
      );
      final linearLightness =
          gains[0] * luma[0] + gains[1] * luma[1] + gains[2] * luma[2];
      expect(linearLightness, closeTo(1.0, 1e-3));

      final image = img.Image(width: 2, height: 1)
        ..setPixelRgb(0, 0, 18, 112, 228)
        ..setPixelRgb(1, 0, 220, 154, 76);
      applyEditAdjustments(image, EditAdjustments.fromUi(temperature: point));
      for (final pixel in image) {
        expect(pixel.r, inInclusiveRange(0, 255));
        expect(pixel.g, inInclusiveRange(0, 255));
        expect(pixel.b, inInclusiveRange(0, 255));
      }
    }
  });

  test('Temperature response remains calibrated at all slider reference points',
      () {
    const points = [-100.0, -75.0, -50.0, -25.0, 0.0, 25.0, 50.0, 75.0, 100.0];
    // The user-approved cool response is a locked snapshot. Keep the warm
    // entries strict as well, while allowing warm-only calibration to evolve.
    const expectedMatrices = [
      [
        0.531312583123761,
        -0.400925203497858,
        -0.212308658295223,
        0.016744869190017,
        0.878245216890938,
        -0.104620516156065,
        0.111191484227669,
        0.439533576806516,
        5.711659252467418,
      ],
      [
        0.653875047502311,
        -0.356097451591777,
        -0.136236933081588,
        0.015760375207142,
        0.967778609746007,
        -0.063741882037444,
        0.069711364875395,
        0.271116024089534,
        3.922573817091219,
      ],
      [
        0.789208190373107,
        -0.254253439983411,
        -0.070175193927963,
        0.011736740026091,
        1.016303247572260,
        -0.030397038105007,
        0.034733259802099,
        0.131798130438341,
        2.432826349629309,
      ],
      [
        0.913451161125838,
        -0.117536338265207,
        -0.024336263586676,
        0.005618260009759,
        1.019289944651917,
        -0.009521794392645,
        0.011558456408202,
        0.042412129574749,
        1.466223841634034,
      ],
      [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
      [
        1.093993890445826,
        0.144401916539437,
        0.020594766605358,
        -0.006822128346906,
        0.962787554387627,
        0.006558642639556,
        -0.009034905013008,
        -0.031095498686359,
        0.648736915257536,
      ],
      [
        1.185753462955888,
        0.297575287621375,
        0.036562069293362,
        -0.014269392962469,
        0.914794243113762,
        0.010215316404501,
        -0.015356348611515,
        -0.050591750685199,
        0.419270046316126,
      ],
      [
        1.261925717025028,
        0.431423362174083,
        0.047523085356765,
        -0.020827138736452,
        0.868515885911489,
        0.011742585057125,
        -0.019219658088408,
        -0.060810278165726,
        0.290906515242762,
      ],
      [
        1.338670471138972,
        0.570410226297788,
        0.057150350989430,
        -0.027666020980555,
        0.817915393420510,
        0.012350224567139,
        -0.022257409079576,
        -0.067422595374263,
        0.199929967405616,
      ],
    ];
    const expectedGains = [
      [-0.081921278669320, 0.790369569924890, 6.262384313501603],
      [0.161540662828946, 0.919797102915705, 4.263401206056148],
      [0.464779556461733, 0.997642949493344, 2.599357739869749],
      [0.771578559273954, 1.015386410269032, 1.520194427616985],
      [1.0, 1.0, 1.0],
      [1.258990573590621, 0.962524068680277, 0.608606511558169],
      [1.519890819870626, 0.910740166555794, 0.353321947019412],
      [1.740872164555877, 0.859431332232161, 0.210876578988628],
      [1.966231048426190, 0.802599597007094, 0.110249962951776],
    ];
    const expectedPixels = [
      [
        [67, 119, 253],
        [128, 143, 253],
        [89, 137, 254],
        [4, 119, 165],
        [0, 17, 66],
        [232, 235, 252],
      ],
      [
        [52, 123, 245],
        [140, 146, 246],
        [71, 137, 254],
        [0, 126, 144],
        [0, 18, 59],
        [233, 237, 252],
      ],
      [
        [89, 127, 197],
        [167, 151, 197],
        [79, 139, 233],
        [42, 130, 115],
        [4, 19, 47],
        [233, 239, 253],
      ],
      [
        [113, 128, 155],
        [190, 151, 153],
        [85, 139, 217],
        [74, 131, 87],
        [11, 20, 35],
        [231, 240, 254],
      ],
      [
        [128, 128, 128],
        [205, 150, 125],
        [90, 140, 210],
        [92, 130, 68],
        [16, 20, 28],
        [245, 240, 225],
      ],
      [
        [144, 124, 102],
        [221, 145, 97],
        [94, 139, 203],
        [109, 127, 49],
        [17, 19, 26],
        [254, 237, 218],
      ],
      [
        [155, 122, 78],
        [233, 142, 74],
        [98, 139, 199],
        [122, 124, 28],
        [17, 19, 25],
        [253, 238, 222],
      ],
      [
        [158, 123, 58],
        [235, 144, 61],
        [102, 138, 197],
        [129, 122, 0],
        [17, 20, 24],
        [254, 240, 222],
      ],
      [
        [165, 121, 36],
        [243, 142, 42],
        [105, 138, 195],
        [138, 119, 0],
        [18, 20, 23],
        [253, 241, 226],
      ],
    ];
    const sources = [
      [128, 128, 128],
      [205, 150, 125],
      [90, 140, 210],
      [92, 130, 68],
      [16, 20, 28],
      [245, 240, 225],
    ];

    for (var pointIndex = 0; pointIndex < points.length; pointIndex++) {
      final adjustments =
          EditAdjustments.fromUi(temperature: points[pointIndex]);
      final shader = editPreviewShaderParameters(adjustments);
      expect(shader.tintSoftGamut, 0.0);
      expect(shader.temperatureBlueProtection, adjustments.temperature);
      expect(
        shader.temperatureSoftGamut,
        points[pointIndex] == 0.0 ? 0.0 : 1.0,
      );
      expect(
        shader.whiteBalanceMatrix,
        orderedEquals(editWhiteBalanceMatrix(
          temperature: adjustments.temperature,
          tint: 0.0,
        )),
      );
      for (var coefficient = 0; coefficient < 9; coefficient++) {
        expect(
          shader.whiteBalanceMatrix[coefficient],
          closeTo(expectedMatrices[pointIndex][coefficient], 1e-12),
        );
      }

      final gains = editWhiteBalanceGains(
        temperature: adjustments.temperature,
        tint: 0.0,
      );
      for (var channel = 0; channel < 3; channel++) {
        expect(
            gains[channel], closeTo(expectedGains[pointIndex][channel], 1e-12));
      }

      for (var sourceIndex = 0; sourceIndex < sources.length; sourceIndex++) {
        final source = sources[sourceIndex];
        final image = img.Image(width: 1, height: 1)
          ..setPixelRgb(0, 0, source[0], source[1], source[2]);
        applyEditAdjustments(image, adjustments);
        final pixel = image.getPixel(0, 0);
        expect(
          [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()],
          expectedPixels[pointIndex][sourceIndex],
        );
      }
    }
  });

  test('Temperature preview, export, and histogram share the exact pipeline',
      () {
    final adjustment = EditAdjustments.fromUi(temperature: 75);
    const sourceRgb = [90, 140, 210];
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

    expect(shader.tintSoftGamut, 0.0);
    expect(shader.temperatureBlueProtection, adjustment.temperature);
    expect(shader.temperatureSoftGamut, 1.0);
    expect(
      shader.whiteBalanceMatrix,
      orderedEquals(editWhiteBalanceMatrix(
        temperature: adjustment.temperature,
        tint: 0.0,
      )),
    );
    expect(
      [exportedPixel.r, exportedPixel.g, exportedPixel.b],
      [102, 138, 197],
    );
    expect(histogram.red[exportedPixel.r.toInt()], 1);
    expect(histogram.green[exportedPixel.g.toInt()], 1);
    expect(histogram.blue[exportedPixel.b.toInt()], 1);
  });

  test('Temperature blue-sky protection preserves chroma without an RGB cast',
      () {
    const blueSky = [0.04, 0.18, 0.68];
    const adaptedSky = [0.72, 0.46, 0.15];
    final protectedSky = editTemperatureBlueSkyProtectLinear(
      blueSky,
      adaptedSky,
      0.5,
    );
    expect(protectedSky[0], lessThan(adaptedSky[0]));
    expect(protectedSky[1], lessThan(adaptedSky[1]));
    expect(protectedSky[2], greaterThan(adaptedSky[2]));
    expect(protectedSky[0], closeTo(0.1624, 1e-12));
    expect(protectedSky[1], closeTo(0.2304, 1e-12));
    expect(protectedSky[2], closeTo(0.5846, 1e-12));

    const foliage = [0.16, 0.42, 0.08];
    const adaptedFoliage = [0.58, 0.38, 0.04];
    expect(
      editTemperatureBlueSkyProtectLinear(foliage, adaptedFoliage, -0.5),
      adaptedFoliage,
    );
    expect(
      editTemperatureBlueSkyProtectLinear(blueSky, adaptedSky, 0.0),
      adaptedSky,
    );
  });

  test('warm-only shape protects blue sky and bounds dark/yellow casts', () {
    const blueSky = [0.04, 0.18, 0.68];
    const adaptedSky = [0.42, 0.31, 0.16];
    expect(
      editWarmTemperatureShapeLinear(blueSky, adaptedSky, 0.75),
      orderedEquals(adaptedSky),
    );
    expect(
      editWarmTemperatureShapeLinear([0.2, 0.3, 0.1], [0.4, 0.2, 0.04], -0.5),
      orderedEquals([0.4, 0.2, 0.04]),
    );
    const expectedWarmShape = [
      [0.808756929900010, 0.395084894776958, 0.021087557129523],
      [0.779665899258914, 0.406279461308518, 0.020524039083852],
      [0.726389887111941, 0.426125250619497, 0.024425699976461],
      [0.722592998641553, 0.427640411368228, 0.024007713679246],
    ];
    for (var index = 0; index < expectedWarmShape.length; index++) {
      final shaped = editWarmTemperatureShapeLinear(
        [0.55, 0.45, 0.10],
        [0.80, 0.40, 0.01],
        (index + 1) / 4.0,
      );
      for (var channel = 0; channel < 3; channel++) {
        expect(
            shaped[channel], closeTo(expectedWarmShape[index][channel], 1e-12));
      }
    }

    List<int> render(List<int> source, double temperature) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, source[0], source[1], source[2]);
      applyEditAdjustments(
        image,
        EditAdjustments.fromUi(temperature: temperature),
      );
      final pixel = image.getPixel(0, 0);
      return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
    }

    int chroma(List<int> rgb) =>
        [rgb[0], rgb[1], rgb[2]].reduce(math.max) -
        [rgb[0], rgb[1], rgb[2]].reduce(math.min);

    for (final point in [25.0, 50.0, 75.0, 100.0]) {
      final nearBlack = render([16, 20, 28], point);
      final skin = render([205, 150, 125], point);
      final foliage = render([92, 130, 68], point);
      expect((nearBlack[0] - nearBlack[2]).abs(), lessThanOrEqualTo(9));
      expect(chroma(skin), lessThanOrEqualTo(202));
      expect(chroma(foliage), lessThanOrEqualTo(138));
    }
  });

  test('preview shader receives the exact export and histogram parameters', () {
    final adjustment = EditAdjustments.fromUi(
      exposure: 1.5,
      saturation: 37,
      temperature: -50,
      tint: 40,
      hue: -30,
      contrast: 24,
      highlights: 16,
      shadows: -21,
      whites: 9,
      blacks: -12,
    );
    final shader = editPreviewShaderParameters(adjustment);
    expect(shader.exposure, exposureFactor(adjustment.exposure));
    expect(
      shader.whiteBalanceMatrix,
      orderedEquals(
        editWhiteBalanceMatrix(
          temperature: adjustment.temperature,
          tint: adjustment.tint,
        ),
      ),
    );
    expect(shader.saturation, adjustment.saturation);
    expect(shader.contrast, adjustment.contrast);
    expect(shader.highlights, adjustment.highlights);
    expect(shader.hueTurns, adjustment.hueDegrees / 360.0);
    expect(shader.tintSoftGamut, 1.0);
    expect(shader.temperatureBlueProtection, adjustment.temperature);
    expect(shader.temperatureSoftGamut, 1.0);
    expect(
      editPreviewShaderParameters(const EditAdjustments()).tintSoftGamut,
      0.0,
    );
  });

  test('Bradford white balance clips out-of-gamut channels safely', () {
    final image = img.Image(width: 2, height: 1)
      ..setPixelRgb(0, 0, 255, 240, 180)
      ..setPixelRgb(1, 0, 40, 60, 255);
    final matrix = editWhiteBalanceMatrix(temperature: 1, tint: 1);

    expect(matrix.every((value) => value.isFinite), isTrue);
    applyEditAdjustments(
        image, EditAdjustments.fromUi(temperature: 100, tint: 100));

    for (final pixel in image) {
      expect(pixel.r, inInclusiveRange(0, 255));
      expect(pixel.g, inInclusiveRange(0, 255));
      expect(pixel.b, inInclusiveRange(0, 255));
    }
  });

  test(
      'combined white balance uses the same transform for export and histogram',
      () {
    final adjustments = EditAdjustments.fromUi(
      temperature: 100,
      tint: 100,
    );
    final source = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, 128, 128, 128);
    final bytes = Uint8List.fromList(img.encodePng(source));
    final exported = img.Image.from(source);
    applyEditAdjustments(exported, adjustments);
    final exportedPixel = exported.getPixel(0, 0);
    final histogram = EditHistogram.fromMap(
      editHistogramIsolate({
        'bytes': bytes,
        'adjustments': adjustments.toMap(),
      }),
    );

    expect(histogram.red[exportedPixel.r.toInt()], 1);
    expect(histogram.green[exportedPixel.g.toInt()], 1);
    expect(histogram.blue[exportedPixel.b.toInt()], 1);
  });

  test('Tint ±100 changes the slider model, preview pixels, and histogram', () {
    final neutral = [128, 128, 128];
    final source = img.Image(width: 1, height: 1)
      ..setPixelRgb(0, 0, neutral[0], neutral[1], neutral[2]);
    final bytes = Uint8List.fromList(img.encodePng(source));
    final zero = EditAdjustments.fromUi(tint: 0);
    final magenta = EditAdjustments.fromUi(tint: 100);
    final green = EditAdjustments.fromUi(tint: -100);

    expect(_previewRgb(zero, neutral), neutral);
    final magentaPreview = _previewRgb(magenta, neutral);
    final greenPreview = _previewRgb(green, neutral);
    expect(magentaPreview[0], greaterThan(magentaPreview[1]));
    expect(magentaPreview[2], greaterThan(magentaPreview[1]));
    expect(greenPreview[1], greaterThan(greenPreview[0]));
    expect(greenPreview[1], greaterThan(greenPreview[2]));

    for (final adjustment in [magenta, green]) {
      final exported = img.Image.from(source);
      applyEditAdjustments(exported, adjustment);
      final pixel = exported.getPixel(0, 0);
      final preview = _previewRgb(adjustment, neutral);
      expect(preview[0], closeTo(pixel.r, 2));
      expect(preview[1], closeTo(pixel.g, 2));
      expect(preview[2], closeTo(pixel.b, 2));

      final histogram = EditHistogram.fromMap(
        editHistogramIsolate({
          'bytes': bytes,
          'adjustments': adjustment.toMap(),
        }),
      );
      expect(histogram.red[pixel.r.toInt()], 1);
      expect(histogram.green[pixel.g.toInt()], 1);
      expect(histogram.blue[pixel.b.toInt()], 1);
    }
  });

  test('Tint is identity at zero and follows a monotonic green-magenta axis',
      () {
    const identity = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0];
    expect(editWhiteBalanceMatrix(temperature: 0, tint: 0), identity);
    expect(editTintChromaStrength, 4.0);

    List<int> render(double tint) {
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, 96, 96, 96);
      applyEditAdjustments(image, EditAdjustments.fromUi(tint: tint));
      final pixel = image.getPixel(0, 0);
      return [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
    }

    double magenta(List<int> rgb) => (rgb[0] + rgb[2]) / 2.0 - rgb[1];
    double green(List<int> rgb) => rgb[1] - (rgb[0] + rgb[2]) / 2.0;

    final positive = [25.0, 50.0, 75.0, 100.0].map(render).toList();
    final negative = [-25.0, -50.0, -75.0, -100.0].map(render).toList();
    expect(magenta(positive[0]), greaterThan(0));
    expect(magenta(positive[1]), greaterThan(magenta(positive[0])));
    expect(magenta(positive[2]), greaterThan(magenta(positive[1])));
    expect(magenta(positive[3]), greaterThan(magenta(positive[2])));
    expect(green(negative[0]), greaterThan(0));
    expect(green(negative[1]), greaterThan(green(negative[0])));
    expect(green(negative[2]), greaterThan(green(negative[1])));
    expect(green(negative[3]), greaterThan(green(negative[2])));
  });

  test(
      'Tint preserves neutral linear lightness and remains orthogonal to Temperature',
      () {
    const luma = [0.2126, 0.7152, 0.0722];
    double lightness(List<double> gains) =>
        gains[0] * luma[0] + gains[1] * luma[1] + gains[2] * luma[2];
    for (final tint in [-1.0, -0.75, -0.5, -0.25, 0.25, 0.5, 0.75, 1.0]) {
      expect(
        lightness(editWhiteBalanceGains(temperature: 0, tint: tint)),
        closeTo(1.0, 0.015),
      );
    }

    final warm = editWhiteBalanceGains(temperature: 0.5, tint: 0);
    final magenta = editWhiteBalanceGains(temperature: 0, tint: 0.5);
    final temperatureVector = [warm[0] - 1, warm[1] - 1, warm[2] - 1];
    final tintVector = [magenta[0] - 1, magenta[1] - 1, magenta[2] - 1];
    final dot = temperatureVector[0] * tintVector[0] +
        temperatureVector[1] * tintVector[1] +
        temperatureVector[2] * tintVector[2];
    final lengths = math.sqrt(
          temperatureVector[0] * temperatureVector[0] +
              temperatureVector[1] * temperatureVector[1] +
              temperatureVector[2] * temperatureVector[2],
        ) *
        math.sqrt(
          tintVector[0] * tintVector[0] +
              tintVector[1] * tintVector[1] +
              tintVector[2] * tintVector[2],
        );
    expect((dot / lengths).abs(), lessThan(0.9));
  });

  test('Tint soft gamut map is finite, hue-preserving, and safe', () {
    final mapped = editTintSoftGamutMapLinear([1.8, -0.45, 0.7]);
    expect(mapped.every((value) => value.isFinite), isTrue);
    expect(mapped[0], inInclusiveRange(0.0, 1.0));
    expect(mapped[1], inInclusiveRange(0.0, 1.0));
    expect(mapped[2], inInclusiveRange(0.0, 1.0));
    expect(mapped[0], greaterThan(mapped[2]));
    expect(mapped[2], greaterThan(mapped[1]));

    for (final tint in [-1.0, -0.75, -0.5, -0.25, 0.25, 0.5, 0.75, 1.0]) {
      final matrix = editWhiteBalanceMatrix(temperature: 0.4, tint: tint);
      expect(matrix.every((value) => value.isFinite), isTrue);
      final image = img.Image(width: 1, height: 1)
        ..setPixelRgb(0, 0, 246, 184, 112);
      applyEditAdjustments(
        image,
        EditAdjustments(temperature: 0.4, tint: tint),
      );
      final pixel = image.getPixel(0, 0);
      expect(pixel.r, inInclusiveRange(0, 255));
      expect(pixel.g, inInclusiveRange(0, 255));
      expect(pixel.b, inInclusiveRange(0, 255));
    }
  });

  test('preview matrix keeps neutral identity and exposure in stops', () {
    final neutral = combinedColorMatrix(1.0, 1.0, 1.0, 0.0, 0.0);
    expect(neutral, hasLength(20));
    expect(neutral[0], 1.0);
    expect(neutral[6], 1.0);
    expect(neutral[12], 1.0);
    expect(neutral[18], 1.0);

    final oneStop = combinedColorMatrix(
      1.0,
      1.0,
      1.0,
      0.0,
      0.0,
      exposure: 1.0,
    );
    expect(oneStop[0], closeTo(previewExposureGain(1.0), 1e-10));
    expect(oneStop[6], closeTo(previewExposureGain(1.0), 1e-10));
    expect(oneStop[12], closeTo(previewExposureGain(1.0), 1e-10));
    expect(previewExposureGain(-1.0), lessThan(1.0));
    expect(previewExposureGain(1.0), greaterThan(1.0));
    expect(previewExposureGain(1.0), lessThan(2.0));
    expect(previewExposureGain(5.0), greaterThan(4.0));
    expect(previewExposureGain(5.0), lessThan(6.0));
  });

  test('exposure remains linear-light and clips monotonically at +5', () {
    img.Image render(double stops) {
      final image = img.Image(width: 4, height: 1)
        ..setPixelRgb(0, 0, 16, 16, 16)
        ..setPixelRgb(1, 0, 64, 64, 64)
        ..setPixelRgb(2, 0, 128, 128, 128)
        ..setPixelRgb(3, 0, 224, 224, 224);
      applyEditAdjustments(image, EditAdjustments(exposure: stops));
      return image;
    }

    final minusFive = render(-5);
    final neutral = render(0);
    final plusOne = render(1);
    final plusFive = render(5);
    final minusFiveValues = [
      for (var x = 0; x < 4; x++) minusFive.getPixel(x, 0).r.toInt(),
    ];
    final neutralValues = [
      for (var x = 0; x < 4; x++) neutral.getPixel(x, 0).r.toInt(),
    ];
    final plusOneValues = [
      for (var x = 0; x < 4; x++) plusOne.getPixel(x, 0).r.toInt(),
    ];
    final plusFiveValues = [
      for (var x = 0; x < 4; x++) plusFive.getPixel(x, 0).r.toInt(),
    ];

    expect(minusFiveValues, orderedEquals([0, 5, 19, 42]));
    expect(neutralValues, orderedEquals([16, 64, 128, 224]));
    expect(plusOneValues, orderedEquals([26, 90, 175, 254]));
    expect(plusFiveValues[0], lessThan(plusFiveValues[1]));
    expect(plusFiveValues[1], lessThanOrEqualTo(255));
    expect(plusFiveValues[2], greaterThanOrEqualTo(254));
    expect(plusFiveValues[3], greaterThanOrEqualTo(plusFiveValues[2]));
  });

  test('highlights and shadows stay in their luminance ranges', () {
    img.Image render({double highlights = 0.0, double shadows = 0.0}) {
      final image = img.Image(width: 3, height: 1)
        ..setPixelRgb(0, 0, 40, 40, 40)
        ..setPixelRgb(1, 0, 128, 128, 128)
        ..setPixelRgb(2, 0, 220, 220, 220);
      applyEditAdjustments(
        image,
        EditAdjustments(highlights: highlights, shadows: shadows),
      );
      return image;
    }

    final highlightsUp = render(highlights: 60.0);
    final highlightsDown = render(highlights: -60.0);
    final shadowsUp = render(shadows: 60.0);
    final shadowsDown = render(shadows: -60.0);

    expect(highlightsUp.getPixel(0, 0).r, 40);
    expect(highlightsDown.getPixel(0, 0).r, 40);
    expect(highlightsUp.getPixel(1, 0).r - 128, lessThanOrEqualTo(8));
    expect(128 - highlightsDown.getPixel(1, 0).r, lessThanOrEqualTo(10));
    expect(highlightsUp.getPixel(2, 0).r, greaterThan(220));
    expect(highlightsDown.getPixel(2, 0).r, lessThan(220));

    expect(shadowsUp.getPixel(2, 0).r, 220);
    expect(shadowsDown.getPixel(2, 0).r, 220);
    expect(shadowsUp.getPixel(1, 0).r - 128, lessThanOrEqualTo(8));
    expect(128 - shadowsDown.getPixel(1, 0).r, lessThanOrEqualTo(10));
    expect(shadowsUp.getPixel(0, 0).r, greaterThan(40));
    expect(shadowsDown.getPixel(0, 0).r, lessThan(40));

    for (final image in [
      highlightsUp,
      highlightsDown,
      shadowsUp,
      shadowsDown
    ]) {
      for (final pixel in image) {
        expect(pixel.r, inInclusiveRange(0, 255));
        expect(pixel.g, inInclusiveRange(0, 255));
        expect(pixel.b, inInclusiveRange(0, 255));
      }
    }
  });

  test('exposure histogram matches the exact exported pixels', () {
    final adjustments = EditAdjustments.fromUi(exposure: 5.0);
    final source = img.Image(width: 3, height: 1)
      ..setPixelRgb(0, 0, 16, 16, 16)
      ..setPixelRgb(1, 0, 128, 128, 128)
      ..setPixelRgb(2, 0, 224, 224, 224);
    final bytes = Uint8List.fromList(img.encodePng(source));
    final exported = img.Image.from(source);
    applyEditAdjustments(exported, adjustments);
    final histogram = EditHistogram.fromMap(
      editHistogramIsolate({
        'bytes': bytes,
        'adjustments': adjustments.toMap(),
      }),
    );

    for (var x = 0; x < 3; x++) {
      final pixel = exported.getPixel(x, 0);
      expect(histogram.red[pixel.r.toInt()], greaterThan(0));
    }
  });

  test('non-neutral Edit UI values produce a non-neutral preview matrix', () {
    final adjustments = EditAdjustments.fromUi(
      exposure: 0.01,
      temperature: 1,
      saturation: 1,
      hue: 1,
      contrast: 1,
      highlights: 1,
      shadows: 1,
      whites: 1,
      blacks: 1,
    );
    final matrix = editPreviewColorMatrix(adjustments);
    final neutral = editPreviewColorMatrix(const EditAdjustments());

    expect(matrix[0], greaterThan(neutral[0]));
  });

  test('histogram reports RGB channels and clipping after adjustments', () {
    final source = img.Image(width: 2, height: 1)
      ..setPixelRgb(0, 0, 0, 10, 250)
      ..setPixelRgb(1, 0, 255, 100, 20);
    final bytes = Uint8List.fromList(img.encodePng(source));

    final histogram = EditHistogram.fromMap(
      editHistogramIsolate({
        'bytes': bytes,
        'adjustments': const EditAdjustments().toMap(),
      }),
    );

    expect(histogram.sampleCount, 2);
    expect(histogram.red[0], 1);
    expect(histogram.red[255], 1);
    expect(histogram.blue[250], 1);
    expect(histogram.luminance[25], 1);
    expect(histogram.luminance[127], 1);
    expect(histogram.clippedShadows, 1);
    expect(histogram.clippedHighlights, 1);
  });

  testWidgets('Edit controls use exposure and omit Opacity', (tester) async {
    double? reportedTint;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PhotoAdjustmentsPanel(
            vertical: true,
            useExposureControl: true,
            showOpacity: false,
            onRotateLeft: () {},
            onRotateRight: () {},
            onFlipX: () {},
            brightness: 1.0,
            exposure: 0.0,
            saturation: 0.0,
            temp: 0.0,
            hue: 0.0,
            contrast: 0.0,
            opacity: 1.0,
            highlights: 0.0,
            shadows: 0.0,
            whites: 0.0,
            blacks: 0.0,
            onBrightnessChanged: (_) {},
            onExposureChanged: (_) {},
            onSaturationChanged: (_) {},
            onTempChanged: (_) {},
            onTintChanged: (value) => reportedTint = value,
            onHueChanged: (_) {},
            onContrastChanged: (_) {},
            onHighlightsChanged: (_) {},
            onShadowsChanged: (_) {},
            onWhitesChanged: (_) {},
            onBlacksChanged: (_) {},
            onOpacityChanged: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Exposure'), findsOneWidget);
    expect(find.text('Saturation'), findsOneWidget);
    expect(find.text('Temperature'), findsOneWidget);
    expect(find.text('Tint'), findsOneWidget);
    expect(find.text('Contrast'), findsOneWidget);
    expect(find.text('Highlights'), findsOneWidget);
    expect(find.text('Shadows'), findsOneWidget);
    expect(find.text('Whites'), findsOneWidget);
    expect(find.text('Blacks'), findsOneWidget);
    expect(find.text('Opacity'), findsNothing);

    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(10));
    expect(sliders.first.min, -5.0);
    expect(sliders.first.max, 5.0);
    expect(sliders.first.divisions, 1000);
    expect(sliders.first.value, 0.0);
    for (final slider in sliders.skip(1)) {
      expect(slider.min, -100.0);
      expect(slider.max, 100.0);
      expect(slider.divisions, 200);
    }
    sliders[3].onChanged!(100.0);
    expect(reportedTint, 100.0);
    expect(
      _previewRgb(EditAdjustments.fromUi(tint: reportedTint!), [128, 128, 128]),
      isNot([128, 128, 128]),
    );
  });

  testWidgets('histogram channel toggles are accessible and stateful',
      (tester) async {
    final histogram = EditHistogram(
      red: List<int>.filled(256, 1),
      green: List<int>.filled(256, 1),
      blue: List<int>.filled(256, 1),
      luminance: List<int>.filled(256, 1),
      clippedShadows: 0,
      clippedHighlights: 0,
      sampleCount: 256,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: PhotoAdjustmentsPanel(
              vertical: true,
              useExposureControl: true,
              showOpacity: false,
              histogram: histogram,
              onRotateLeft: () {},
              onRotateRight: () {},
              onFlipX: () {},
              brightness: 1.0,
              exposure: 0.0,
              saturation: 0.0,
              temp: 0.0,
              tint: 0.0,
              hue: 0.0,
              contrast: 0.0,
              opacity: 1.0,
              highlights: 0.0,
              shadows: 0.0,
              whites: 0.0,
              blacks: 0.0,
              onBrightnessChanged: (_) {},
              onExposureChanged: (_) {},
              onSaturationChanged: (_) {},
              onTempChanged: (_) {},
              onHueChanged: (_) {},
              onContrastChanged: (_) {},
              onHighlightsChanged: (_) {},
              onShadowsChanged: (_) {},
              onWhitesChanged: (_) {},
              onBlacksChanged: (_) {},
              onOpacityChanged: (_) {},
            ),
          ),
        ),
      ),
    );

    final semantics = tester.ensureSemantics();
    for (final label in ['Red', 'Green', 'Blue', 'White']) {
      final toggle = find.bySemanticsLabel('$label histogram channel');
      expect(toggle, findsOneWidget);
      expect(
        tester.getSemantics(toggle).flagsCollection.isToggled ==
            ui.Tristate.isTrue,
        isTrue,
      );
      await tester.tap(toggle);
      await tester.pump();
      expect(
        tester.getSemantics(toggle).flagsCollection.isToggled ==
            ui.Tristate.isTrue,
        isFalse,
      );
      await tester.tap(toggle);
      await tester.pump();
      expect(
        tester.getSemantics(toggle).flagsCollection.isToggled ==
            ui.Tristate.isTrue,
        isTrue,
      );
    }
    semantics.dispose();
  });
}
