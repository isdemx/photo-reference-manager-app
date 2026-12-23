import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';

void main() {
  group('approximateFrameStepFromRate', () {
    test('uses the fractional FPS reported by FFprobe', () {
      expect(
        approximateFrameStepFromRate('24000/1001'),
        const Duration(microseconds: 41708),
      );
      expect(
        approximateFrameStepFromRate('60/1'),
        const Duration(microseconds: 16667),
      );
    });

    test('rejects unusable metadata so callers can retain the fallback', () {
      expect(approximateFrameStepFromRate(null), isNull);
      expect(approximateFrameStepFromRate('0/0'), isNull);
      expect(approximateFrameStepFromRate('not-a-rate'), isNull);
      expect(approximateFrameStepFromRate('1000/1'), isNull);
    });
  });

  group('clampVideoSeekTarget', () {
    const duration = Duration(seconds: 10);

    test('uses the safe fallback frame step', () {
      expect(
        clampVideoSeekTarget(
          position: const Duration(seconds: 2),
          duration: duration,
          delta: CollageController.approximateFrameStep,
        ),
        const Duration(milliseconds: 2042),
      );
    });

    test('clamps backward and forward seeks to the video boundaries', () {
      expect(
        clampVideoSeekTarget(
          position: const Duration(milliseconds: 20),
          duration: duration,
          delta: -CollageController.approximateFrameStep,
        ),
        Duration.zero,
      );
      expect(
        clampVideoSeekTarget(
          position: const Duration(milliseconds: 9980),
          duration: duration,
          delta: CollageController.approximateFrameStep,
        ),
        duration,
      );
    });

    test('returns zero for an unavailable duration', () {
      expect(
        clampVideoSeekTarget(
          position: const Duration(seconds: 1),
          duration: Duration.zero,
          delta: const Duration(seconds: 5),
        ),
        Duration.zero,
      );
    });
  });
}
