import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_filmstrip_timeline.dart';

void main() {
  group('filmstrip sampling', () {
    test('uses seven frames at narrow width and eight when space permits', () {
      expect(videoFilmstripFrameCountForWidth(200), 7);
      expect(videoFilmstripFrameCountForWidth(279.9), 7);
      expect(videoFilmstripFrameCountForWidth(280), 8);
      expect(videoFilmstripFrameCountForWidth(double.infinity), 7);
    });

    test('samples the full decodable source duration evenly', () {
      expect(
        videoFilmstripSampleTimestamps(const Duration(seconds: 7), 8),
        <int>[0, 1000, 2000, 3000, 3999, 4999, 5999, 6999],
      );
      expect(
        videoFilmstripSampleTimestamps(Duration.zero, 3),
        <int>[0, 0, 0],
      );
      expect(videoFilmstripSampleTimestamps(const Duration(seconds: 2), 0),
          isEmpty);
    });

    test('formats short and hour-long durations', () {
      expect(formatVideoTimelineDuration(const Duration(seconds: 9)), '00:09');
      expect(
        formatVideoTimelineDuration(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '1:02:03',
      );
    });
  });

  group('trim range normalization', () {
    test('clamps, orders, and preserves a 200ms minimum span', () {
      expect(
        clampVideoTrimRange(
          duration: const Duration(seconds: 10),
          start: const Duration(seconds: 12),
          end: const Duration(seconds: -1),
        ),
        const VideoTrimRange(
          start: Duration.zero,
          end: Duration(seconds: 10),
        ),
      );
      expect(
        clampVideoTrimRange(
          duration: const Duration(seconds: 10),
          start: const Duration(milliseconds: 9950),
          end: const Duration(seconds: 10),
        ),
        const VideoTrimRange(
          start: Duration(milliseconds: 9800),
          end: Duration(seconds: 10),
        ),
      );
    });

    test('short sources use the whole duration as the minimum range', () {
      expect(
        clampVideoTrimRange(
          duration: const Duration(milliseconds: 120),
          start: const Duration(milliseconds: 60),
          end: const Duration(milliseconds: 70),
        ),
        const VideoTrimRange(
          start: Duration.zero,
          end: Duration(milliseconds: 120),
        ),
      );
    });
  });

  testWidgets('clicking and dragging the strip seek through callbacks',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        width: 224,
        onSeek: seeks.add,
        loader: (_) async => null,
      ),
    );

    final track = find.byKey(const ValueKey('video-filmstrip-track'));
    final rect = tester.getRect(track);
    await tester.tapAt(Offset(rect.left + rect.width * .5, rect.center.dy));
    await tester.pump();
    expect(seeks.last.inMilliseconds, closeTo(5000, 1));

    await tester.dragFrom(
      Offset(rect.left + rect.width * .5, rect.center.dy),
      Offset(rect.width * .2, 0),
    );
    await tester.pump();
    expect(seeks.last.inMilliseconds, closeTo(7000, 2));
  });

  testWidgets('handles clamp to 200ms and report drag lifecycle',
      (tester) async {
    final ranges = <VideoTrimRange>[];
    var dragStarts = 0;
    var dragEnds = 0;
    await tester.pumpWidget(
      _host(
        width: 224,
        trimStart: const Duration(seconds: 2),
        trimEnd: const Duration(seconds: 8),
        onRangeChanged: ranges.add,
        onRangeDragStart: () => dragStarts++,
        onRangeDragEnd: () => dragEnds++,
        loader: (_) async => null,
      ),
    );

    final rect =
        tester.getRect(find.byKey(const ValueKey('video-filmstrip-track')));
    await tester.dragFrom(
      Offset(rect.left + rect.width * .2, rect.center.dy),
      Offset(rect.width * .75, 0),
    );
    await tester.pump();

    expect(dragStarts, 1);
    expect(dragEnds, 1);
    expect(ranges, isNotEmpty);
    expect(ranges.last.start, const Duration(milliseconds: 7800));
    expect(ranges.last.end, const Duration(seconds: 8));
  });

  testWidgets('moving a handle seeks a position that falls outside the range',
      (tester) async {
    final seeks = <Duration>[];
    await tester.pumpWidget(
      _host(
        width: 224,
        position: const Duration(seconds: 1),
        trimStart: const Duration(seconds: 2),
        trimEnd: const Duration(seconds: 8),
        onSeek: seeks.add,
        loader: (_) async => null,
      ),
    );

    final rect =
        tester.getRect(find.byKey(const ValueKey('video-filmstrip-track')));
    await tester.dragFrom(
      Offset(rect.left + rect.width * .2, rect.center.dy),
      Offset(rect.width * .1, 0),
    );
    await tester.pump();

    expect(seeks.last.inMilliseconds, closeTo(3000, 2));
  });

  testWidgets('narrow width retains height and never overflows while loading',
      (tester) async {
    final never = Completer<String?>();
    await tester.pumpWidget(
      _host(width: 190, loader: (_) => never.future),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('video-filmstrip-loading-0')),
        findsOneWidget);
    expect(
      tester.getSize(find.byKey(const ValueKey('video-filmstrip-track'))),
      const Size(190, 52),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial thumbnail failure keeps successful frames visible',
      (tester) async {
    await tester.pumpWidget(
      _host(
        width: 224,
        loader: (timeMs) async => timeMs == 0 ? null : '/missing/$timeMs.jpg',
      ),
    );
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey('video-filmstrip-failed-0')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('video-filmstrip-frame-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('video-filmstrip-fallback-track')),
        findsNothing);
  });

  testWidgets('total thumbnail failure uses the plain trim fallback',
      (tester) async {
    await tester.pumpWidget(
      _host(width: 336, loader: (_) async => null),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('video-filmstrip-fallback-track')),
        findsOneWidget);
    expect(
        find.byKey(const ValueKey('video-filmstrip-overlay')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Widget _host({
  required double width,
  Duration position = const Duration(seconds: 5),
  Duration trimStart = Duration.zero,
  Duration trimEnd = const Duration(seconds: 10),
  ValueChanged<Duration>? onSeek,
  ValueChanged<VideoTrimRange>? onRangeChanged,
  VoidCallback? onRangeDragStart,
  VoidCallback? onRangeDragEnd,
  required VideoFilmstripThumbnailLoader loader,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: VideoFilmstripTimeline(
            videoPath: '/video.mov',
            duration: const Duration(seconds: 10),
            position: position,
            trimStart: trimStart,
            trimEnd: trimEnd,
            onSeek: onSeek ?? (_) {},
            onRangeChanged: onRangeChanged ?? (_) {},
            onRangeDragStart: onRangeDragStart,
            onRangeDragEnd: onRangeDragEnd,
            thumbnailLoader: loader,
          ),
        ),
      ),
    ),
  );
}
