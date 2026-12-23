import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_editor_overlay.dart';

void main() {
  test('maps editor arrow keys to neighboring media directions', () {
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.arrowLeft),
      EditorNavigationDirection.previous,
    );
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.arrowRight),
      EditorNavigationDirection.next,
    );
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.enter),
      isNull,
    );
  });

  test('Lightroom-style editor layout is isolated to iOS photos', () {
    expect(
      useIosPhotoEditorLayout(isIos: true, isVideo: false),
      isTrue,
    );
    expect(
      useIosPhotoEditorLayout(isIos: true, isVideo: true),
      isFalse,
    );
    expect(
      useIosPhotoEditorLayout(isIos: false, isVideo: false),
      isFalse,
    );
  });

  test('video export trim uses output duration instead of absolute end time',
      () {
    final timing = resolveVideoExportTiming(
      sourceDuration: const Duration(seconds: 100),
      trimStartFraction: .25,
      trimEndFraction: .75,
    );

    expect(timing.hasTrim, isTrue);
    expect(timing.startMs, 25000);
    expect(timing.durationMs, 50000);
    expect(
      videoExportInputArguments(
        inputPath: '/tmp/source video.mov',
        timing: timing,
      ),
      ['-ss', '25.000', '-i', '/tmp/source video.mov', '-t', '50.000'],
    );
    expect(
      videoExportProgressFraction(
        processedMs: 25000,
        outputDurationMs: timing.durationMs,
      ),
      .5,
    );
  });

  test('video export full range omits seek and duration arguments', () {
    final timing = resolveVideoExportTiming(
      sourceDuration: const Duration(seconds: 12),
      trimStartFraction: 0,
      trimEndFraction: 1,
    );

    expect(timing.hasTrim, isFalse);
    expect(timing.durationMs, 12000);
    expect(
      videoExportInputArguments(inputPath: '/tmp/source.mov', timing: timing),
      ['-i', '/tmp/source.mov'],
    );
    expect(
      videoExportProgressFraction(
        processedMs: 13000,
        outputDurationMs: timing.durationMs,
      ),
      1,
    );
  });
}
