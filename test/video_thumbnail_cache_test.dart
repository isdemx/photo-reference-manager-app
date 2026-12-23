import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/utils/video_thumbnail_cache.dart';

void main() {
  group('runVideoThumbnailFallback', () {
    test('uses fallback when the native decoder throws', () async {
      var fallbackCalls = 0;

      final result = await runVideoThumbnailFallback<String>(
        primary: () async => throw Exception('AVFoundation -11800'),
        fallback: () async {
          fallbackCalls++;
          return '/tmp/ffmpeg-frame.jpg';
        },
      );

      expect(result, '/tmp/ffmpeg-frame.jpg');
      expect(fallbackCalls, 1);
    });

    test('uses fallback when the native decoder returns null', () async {
      var fallbackCalls = 0;

      final result = await runVideoThumbnailFallback<String>(
        primary: () async => null,
        fallback: () async {
          fallbackCalls++;
          return '/tmp/ffmpeg-frame.jpg';
        },
      );

      expect(result, '/tmp/ffmpeg-frame.jpg');
      expect(fallbackCalls, 1);
    });

    test('keeps a valid native result without starting fallback', () async {
      var fallbackCalls = 0;

      final result = await runVideoThumbnailFallback<String>(
        primary: () async => '/tmp/native-frame.jpg',
        fallback: () async {
          fallbackCalls++;
          return '/tmp/ffmpeg-frame.jpg';
        },
      );

      expect(result, '/tmp/native-frame.jpg');
      expect(fallbackCalls, 0);
    });
  });
}
