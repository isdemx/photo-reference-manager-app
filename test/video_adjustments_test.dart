import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/utils/video_adjustments.dart';

List<double> _previewRgb(VideoAdjustments adjustments, List<double> rgb) {
  final matrix = adjustments.previewColorMatrix;
  return [
    matrix[0] * rgb[0] + matrix[1] * rgb[1] + matrix[2] * rgb[2] + matrix[4],
    matrix[5] * rgb[0] + matrix[6] * rgb[1] + matrix[7] * rgb[2] + matrix[9],
    matrix[10] * rgb[0] +
        matrix[11] * rgb[1] +
        matrix[12] * rgb[2] +
        matrix[14],
  ];
}

void main() {
  group('VideoAdjustments', () {
    test('neutral, reset, copy, and range normalization are typed', () {
      expect(VideoAdjustments.neutral.isNeutral, isTrue);
      expect(
        const VideoAdjustments(exposure: 1).reset(),
        VideoAdjustments.neutral,
      );

      final changed = VideoAdjustments.neutral.copyWith(
        exposure: 9,
        contrast: -130,
        temperature: 45,
      );
      expect(changed.exposure, VideoAdjustments.exposureMax);
      expect(changed.contrast, VideoAdjustments.uiPointMin);
      expect(changed.temperature, 45);
      expect(changed.isNeutral, isFalse);
    });

    test('neutral preview is identity and adds no visual filters', () {
      const identity = <double>[
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ];
      expect(VideoAdjustments.neutral.previewColorMatrix, identity);
      expect(buildVideoExportFilters(), isEmpty);
      expect(buildVideoFilterArguments(), isEmpty);
    });

    test('preview reference controls move in expected directions', () {
      const gray = [96.0, 96.0, 96.0];
      const color = [180.0, 90.0, 40.0];

      final brighter = _previewRgb(
        const VideoAdjustments(exposure: 1),
        gray,
      );
      final darker = _previewRgb(
        const VideoAdjustments(exposure: -1),
        gray,
      );
      expect(brighter[0], greaterThan(gray[0]));
      expect(darker[0], lessThan(gray[0]));

      final moreContrast = _previewRgb(
        const VideoAdjustments(contrast: 100),
        gray,
      );
      expect(moreContrast[0], lessThan(gray[0]));

      final raisedTones = _previewRgb(
        const VideoAdjustments(highlights: 100, shadows: 100),
        gray,
      );
      expect(raisedTones[0], greaterThan(gray[0]));

      final desaturated = _previewRgb(
        const VideoAdjustments(saturation: -100),
        color,
      );
      expect((desaturated[0] - desaturated[1]).abs(), lessThan(0.001));
      expect((desaturated[1] - desaturated[2]).abs(), lessThan(0.001));

      final warmer = _previewRgb(
        const VideoAdjustments(temperature: 100),
        gray,
      );
      expect(warmer[0], greaterThan(warmer[2]));
    });
  });

  group('FFmpeg video filters', () {
    test('each control has a deterministic directional mapping', () {
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(exposure: 1),
        ),
        ['exposure=exposure=1'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(exposure: -5),
        ),
        ['exposure=exposure=-3', 'exposure=exposure=-2'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(contrast: 100),
        ),
        ['eq=contrast=1.5'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(saturation: -100),
        ),
        ['eq=saturation=0'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(shadows: 100),
        ),
        ['curves=all=0/0 0.25/0.43 0.75/0.75 1/1'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(highlights: -100),
        ),
        ['curves=all=0/0 0.25/0.25 0.75/0.57 1/1'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(temperature: 100),
        ),
        ['colorchannelmixer=rr=1.18:gg=1:bb=0.82'],
      );
      expect(
        buildVideoExportFilters(
          adjustments: const VideoAdjustments(temperature: -100),
        ),
        ['colorchannelmixer=rr=0.82:gg=1:bb=1.18'],
      );
    });

    test('combined visual, scale, and FPS filters have stable order', () {
      final filters = buildVideoExportFilters(
        adjustments: const VideoAdjustments(
          exposure: 4,
          contrast: 25,
          saturation: 20,
          shadows: -25,
          highlights: 50,
          temperature: -50,
        ),
        scaleFilter:
            'scale=1280:-2:force_original_aspect_ratio=decrease:force_divisible_by=2',
        fpsFilter: 'fps=24',
      );

      expect(filters, [
        'exposure=exposure=3',
        'exposure=exposure=1',
        'eq=contrast=1.125:saturation=1.2',
        'curves=all=0/0 0.25/0.205 0.75/0.84 1/1',
        'colorchannelmixer=rr=0.91:gg=1:bb=1.09',
        'scale=1280:-2:force_original_aspect_ratio=decrease:force_divisible_by=2',
        'fps=24',
      ]);
      expect(
          buildVideoFilterArguments(
            adjustments: const VideoAdjustments(exposure: 1),
            fpsFilter: 'fps=30',
          ),
          [
            '-vf',
            'exposure=exposure=1,fps=30',
          ]);
    });

    test('neutral visual settings preserve existing scale and FPS behavior',
        () {
      expect(
        buildVideoExportFilters(
          scaleFilter: 'scale=854:-2',
          fpsFilter: 'fps=24',
        ),
        ['scale=854:-2', 'fps=24'],
      );
    });

    test('command construction quotes paths, filters, and metacharacters', () {
      final command = ffmpegCommandFromArguments([
        '-i',
        "/tmp/source file's \$draft.mov",
        '-vf',
        'curves=all=0/0 0.25/0.43 1/1',
        '/tmp/out; touch injected.mp4',
      ]);

      expect(
        command,
        "-i '/tmp/source file'\"'\"'s \$draft.mov' -vf "
        "'curves=all=0/0 0.25/0.43 1/1' "
        "'/tmp/out; touch injected.mp4'",
      );
    });
  });
}
