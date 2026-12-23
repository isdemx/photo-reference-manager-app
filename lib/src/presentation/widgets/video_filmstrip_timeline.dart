import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/video_thumbnail_cache.dart';

typedef VideoFilmstripThumbnailLoader = Future<String?> Function(int timeMs);

@immutable
class VideoTrimRange {
  final Duration start;
  final Duration end;

  const VideoTrimRange({required this.start, required this.end});

  @override
  bool operator ==(Object other) {
    return other is VideoTrimRange && other.start == start && other.end == end;
  }

  @override
  int get hashCode => Object.hash(start, end);
}

/// Seven frames fit the narrow desktop sidebar; the eighth is added once the
/// strip has enough room to keep every frame legible.
int videoFilmstripFrameCountForWidth(double width) {
  if (!width.isFinite || width < 280) return 7;
  return 8;
}

/// Returns evenly-spaced timestamps including the beginning and the final
/// decodable millisecond of the source.
List<int> videoFilmstripSampleTimestamps(Duration duration, int frameCount) {
  if (frameCount <= 0) return const <int>[];
  if (frameCount == 1 || duration <= Duration.zero) {
    return List<int>.filled(frameCount, 0);
  }

  final lastMs = math.max(0, duration.inMilliseconds - 1);
  return List<int>.generate(
    frameCount,
    (index) => (lastMs * index / (frameCount - 1)).round(),
    growable: false,
  );
}

String formatVideoTimelineDuration(Duration duration) {
  final seconds = math.max(0, duration.inSeconds);
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final remainingSeconds = seconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${remainingSeconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:'
      '${remainingSeconds.toString().padLeft(2, '0')}';
}

VideoTrimRange clampVideoTrimRange({
  required Duration duration,
  required Duration start,
  required Duration end,
  Duration minimumSpan = const Duration(milliseconds: 200),
}) {
  final durationUs = math.max(0, duration.inMicroseconds);
  if (durationUs == 0) {
    return const VideoTrimRange(start: Duration.zero, end: Duration.zero);
  }

  var startUs = start.inMicroseconds.clamp(0, durationUs);
  var endUs = end.inMicroseconds.clamp(0, durationUs);
  if (endUs < startUs) {
    final oldStart = startUs;
    startUs = endUs;
    endUs = oldStart;
  }

  final minSpanUs = minimumSpan.inMicroseconds.clamp(0, durationUs);
  if (endUs - startUs < minSpanUs) {
    endUs = math.min(durationUs, startUs + minSpanUs);
    startUs = math.max(0, endUs - minSpanUs);
  }

  return VideoTrimRange(
    start: Duration(microseconds: startUs),
    end: Duration(microseconds: endUs),
  );
}

/// A controlled desktop trim/seek surface. It deliberately does not own a
/// video player: [position], [trimStart], and [trimEnd] are the source of truth
/// and all changes are reported through callbacks.
class VideoFilmstripTimeline extends StatefulWidget {
  final String videoPath;
  final Duration duration;
  final Duration position;
  final Duration trimStart;
  final Duration trimEnd;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<VideoTrimRange> onRangeChanged;
  final VoidCallback? onRangeDragStart;
  final VoidCallback? onRangeDragEnd;
  final Duration minimumTrimSpan;
  final VideoFilmstripThumbnailLoader? thumbnailLoader;
  final double filmstripHeight;

  const VideoFilmstripTimeline({
    super.key,
    required this.videoPath,
    required this.duration,
    required this.position,
    required this.trimStart,
    required this.trimEnd,
    required this.onSeek,
    required this.onRangeChanged,
    this.onRangeDragStart,
    this.onRangeDragEnd,
    this.minimumTrimSpan = const Duration(milliseconds: 200),
    this.thumbnailLoader,
    this.filmstripHeight = 52,
  });

  @override
  State<VideoFilmstripTimeline> createState() => _VideoFilmstripTimelineState();
}

enum _DragTarget { none, position, trimStart, trimEnd }

class _VideoFilmstripTimelineState extends State<VideoFilmstripTimeline> {
  final FocusNode _focusNode = FocusNode(debugLabel: 'Video filmstrip');
  _DragTarget _dragTarget = _DragTarget.none;
  int? _activePointer;
  late Duration _position;
  late VideoTrimRange _range;

  @override
  void initState() {
    super.initState();
    _adoptWidgetValues();
  }

  @override
  void didUpdateWidget(covariant VideoFilmstripTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_activePointer == null) _adoptWidgetValues();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _adoptWidgetValues() {
    _range = clampVideoTrimRange(
      duration: widget.duration,
      start: widget.trimStart,
      end: widget.trimEnd,
      minimumSpan: widget.minimumTrimSpan,
    );
    _position = _clampDuration(widget.position, Duration.zero, widget.duration);
  }

  double _fraction(Duration value) {
    if (widget.duration <= Duration.zero) return 0;
    return (value.inMicroseconds / widget.duration.inMicroseconds)
        .clamp(0.0, 1.0);
  }

  Duration _durationAt(double dx, double width) {
    if (width <= 0 || widget.duration <= Duration.zero) return Duration.zero;
    final fraction = (dx / width).clamp(0.0, 1.0);
    return Duration(
      microseconds: (widget.duration.inMicroseconds * fraction).round(),
    );
  }

  void _handlePointerDown(PointerDownEvent event, double width) {
    if (widget.duration <= Duration.zero || width <= 0) return;
    _focusNode.requestFocus();
    _activePointer = event.pointer;

    final x = event.localPosition.dx.clamp(0.0, width);
    final startX = _fraction(_range.start) * width;
    final endX = _fraction(_range.end) * width;
    const handleHitWidth = 14.0;
    final startDistance = (x - startX).abs();
    final endDistance = (x - endX).abs();

    if (math.min(startDistance, endDistance) <= handleHitWidth) {
      _dragTarget = startDistance <= endDistance
          ? _DragTarget.trimStart
          : _DragTarget.trimEnd;
      widget.onRangeDragStart?.call();
      return;
    }

    _dragTarget = _DragTarget.position;
    _updatePosition(_durationAt(x, width));
  }

  void _handlePointerMove(PointerMoveEvent event, double width) {
    if (_activePointer != event.pointer) return;
    final value = _durationAt(event.localPosition.dx, width);
    if (_dragTarget == _DragTarget.position) {
      _updatePosition(value);
    } else if (_dragTarget == _DragTarget.trimStart) {
      _updateStart(value);
    } else if (_dragTarget == _DragTarget.trimEnd) {
      _updateEnd(value);
    }
  }

  void _handlePointerEnd(int pointer) {
    if (_activePointer != pointer) return;
    final wasRangeDrag = _dragTarget == _DragTarget.trimStart ||
        _dragTarget == _DragTarget.trimEnd;
    _activePointer = null;
    _dragTarget = _DragTarget.none;
    if (wasRangeDrag) widget.onRangeDragEnd?.call();
  }

  void _updatePosition(Duration value) {
    final next = _clampDuration(value, Duration.zero, widget.duration);
    setState(() => _position = next);
    widget.onSeek(next);
  }

  void _updateStart(Duration value) {
    final maxStart = _range.end - _effectiveMinimumSpan;
    final nextStart = _clampDuration(value, Duration.zero, maxStart);
    _updateRange(VideoTrimRange(start: nextStart, end: _range.end));
  }

  void _updateEnd(Duration value) {
    final minEnd = _range.start + _effectiveMinimumSpan;
    final nextEnd = _clampDuration(value, minEnd, widget.duration);
    _updateRange(VideoTrimRange(start: _range.start, end: nextEnd));
  }

  Duration get _effectiveMinimumSpan {
    return widget.minimumTrimSpan > widget.duration
        ? widget.duration
        : widget.minimumTrimSpan;
  }

  void _updateRange(VideoTrimRange next) {
    final previousPosition = _position;
    setState(() {
      _range = next;
      if (_position < next.start) {
        _position = next.start;
      } else if (_position > next.end) {
        _position = next.end;
      }
    });
    widget.onRangeChanged(next);
    if (_position != previousPosition) widget.onSeek(_position);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || widget.duration <= Duration.zero) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (direction == 0) return KeyEventResult.ignored;

    final onePercent = widget.duration.inMilliseconds ~/ 100;
    final step = Duration(milliseconds: math.max(100, onePercent));
    _updatePosition(_position + step * direction);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final loader = widget.thumbnailLoader ??
        (int timeMs) => VideoThumbnailCache.instance.getOrCreate(
              videoPath: widget.videoPath,
              timeMs: timeMs,
              maxWidth: 120,
              quality: 72,
            );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.hasBoundedWidth ? constraints.maxWidth : 224.0;
        final frameCount = videoFilmstripFrameCountForWidth(width);
        return Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKeyEvent,
          child: Semantics(
            label: 'Video trim timeline',
            value: '${formatVideoTimelineDuration(_position)} of '
                '${formatVideoTimelineDuration(widget.duration)}',
            slider: true,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => _handlePointerDown(event, width),
                  onPointerMove: (event) => _handlePointerMove(event, width),
                  onPointerUp: (event) => _handlePointerEnd(event.pointer),
                  onPointerCancel: (event) => _handlePointerEnd(event.pointer),
                  child: SizedBox(
                    key: const ValueKey('video-filmstrip-track'),
                    width: width,
                    height: widget.filmstripHeight,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _FilmstripFrames(
                          key: ValueKey(
                            '${widget.videoPath}-${widget.duration.inMilliseconds}'
                            '-$frameCount',
                          ),
                          duration: widget.duration,
                          frameCount: frameCount,
                          loader: loader,
                          colors: colors,
                        ),
                        IgnorePointer(
                          child: CustomPaint(
                            key: const ValueKey('video-filmstrip-overlay'),
                            painter: _FilmstripOverlayPainter(
                              position: _fraction(_position),
                              trimStart: _fraction(_range.start),
                              trimEnd: _fraction(_range.end),
                              outlineColor: colors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatVideoTimelineDuration(_position),
                      key: const ValueKey('video-filmstrip-position-label'),
                      style: TextStyle(color: colors.subtle, fontSize: 11),
                    ),
                    Text(
                      formatVideoTimelineDuration(widget.duration),
                      key: const ValueKey('video-filmstrip-duration-label'),
                      style: TextStyle(color: colors.subtle, fontSize: 11),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _FrameState { loading, loaded, failed }

class _FilmstripFrame {
  final _FrameState state;
  final String? path;

  const _FilmstripFrame.loading()
      : state = _FrameState.loading,
        path = null;
  const _FilmstripFrame.loaded(this.path) : state = _FrameState.loaded;
  const _FilmstripFrame.failed()
      : state = _FrameState.failed,
        path = null;
}

class _FilmstripFrames extends StatefulWidget {
  final Duration duration;
  final int frameCount;
  final VideoFilmstripThumbnailLoader loader;
  final AppThemeColors colors;

  const _FilmstripFrames({
    super.key,
    required this.duration,
    required this.frameCount,
    required this.loader,
    required this.colors,
  });

  @override
  State<_FilmstripFrames> createState() => _FilmstripFramesState();
}

class _FilmstripFramesState extends State<_FilmstripFrames> {
  late final List<_FilmstripFrame> _frames = List<_FilmstripFrame>.filled(
    widget.frameCount,
    const _FilmstripFrame.loading(),
  );

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final timestamps =
        videoFilmstripSampleTimestamps(widget.duration, widget.frameCount);

    // VideoThumbnailCache has its own constrained work queue. Awaiting each
    // request keeps this widget from filling that shared queue during resize.
    for (var index = 0; index < timestamps.length; index++) {
      String? path;
      try {
        path = await widget.loader(timestamps[index]);
      } catch (_) {
        path = null;
      }
      if (!mounted) return;
      setState(() {
        _frames[index] = path == null
            ? const _FilmstripFrame.failed()
            : _FilmstripFrame.loaded(path);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final finished =
        _frames.every((frame) => frame.state != _FrameState.loading);
    final totalFailure =
        finished && _frames.every((frame) => frame.state == _FrameState.failed);
    if (totalFailure) {
      return CustomPaint(
        key: const ValueKey('video-filmstrip-fallback-track'),
        painter: _PlainTrackPainter(
          background: widget.colors.surfaceAlt,
          track: widget.colors.text.withValues(alpha: 0.58),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth / widget.frameCount;
          return Stack(
            fit: StackFit.expand,
            children: List<Widget>.generate(widget.frameCount, (index) {
              final frame = _frames[index];
              return Positioned(
                left: index * cellWidth,
                width: cellWidth + 0.5,
                top: 0,
                bottom: 0,
                child: _buildCell(frame, index),
              );
            }),
          );
        },
      ),
    );
  }

  Widget _buildCell(_FilmstripFrame frame, int index) {
    switch (frame.state) {
      case _FrameState.loading:
        return ColoredBox(
          key: ValueKey('video-filmstrip-loading-$index'),
          color: index.isEven
              ? widget.colors.surfaceAlt
              : Color.lerp(
                  widget.colors.surface, widget.colors.surfaceAlt, .6)!,
        );
      case _FrameState.failed:
        return ColoredBox(
          key: ValueKey('video-filmstrip-failed-$index'),
          color: widget.colors.canvas,
        );
      case _FrameState.loaded:
        return Image.file(
          File(frame.path!),
          key: ValueKey('video-filmstrip-frame-$index'),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          errorBuilder: (context, error, stackTrace) => ColoredBox(
            key: ValueKey('video-filmstrip-image-error-$index'),
            color: widget.colors.canvas,
          ),
        );
    }
  }
}

class _PlainTrackPainter extends CustomPainter {
  final Color background;
  final Color track;

  const _PlainTrackPainter({required this.background, required this.track});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(5)),
      Paint()..color = background,
    );
    canvas.drawLine(
      Offset(8, size.height / 2),
      Offset(math.max(8, size.width - 8), size.height / 2),
      Paint()
        ..color = track
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _PlainTrackPainter oldDelegate) {
    return oldDelegate.background != background || oldDelegate.track != track;
  }
}

class _FilmstripOverlayPainter extends CustomPainter {
  final double position;
  final double trimStart;
  final double trimEnd;
  final Color outlineColor;

  const _FilmstripOverlayPainter({
    required this.position,
    required this.trimStart,
    required this.trimEnd,
    required this.outlineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final startX = trimStart * size.width;
    final endX = trimEnd * size.width;
    final tailPaint = Paint()..color = Colors.black.withValues(alpha: .58);
    canvas.drawRect(Rect.fromLTRB(0, 0, startX, size.height), tailPaint);
    canvas.drawRect(
      Rect.fromLTRB(endX, 0, size.width, size.height),
      tailPaint,
    );

    final selection = Rect.fromLTRB(startX, 1, endX, size.height - 1);
    canvas.drawRect(
      selection,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final handlePaint = Paint()..color = outlineColor;
    const handleWidth = 4.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(startX.clamp(2.0, math.max(2.0, size.width - 2)),
              size.height / 2),
          width: handleWidth,
          height: size.height,
        ),
        const Radius.circular(1),
      ),
      handlePaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(
              endX.clamp(2.0, math.max(2.0, size.width - 2)), size.height / 2),
          width: handleWidth,
          height: size.height,
        ),
        const Radius.circular(1),
      ),
      handlePaint,
    );

    final playheadX = position * size.width;
    canvas.drawRect(
      Rect.fromLTWH(playheadX - .75, 0, 1.5, size.height),
      Paint()..color = outlineColor,
    );
  }

  @override
  bool shouldRepaint(covariant _FilmstripOverlayPainter oldDelegate) {
    return oldDelegate.position != position ||
        oldDelegate.trimStart != trimStart ||
        oldDelegate.trimEnd != trimEnd ||
        oldDelegate.outlineColor != outlineColor;
  }
}

Duration _clampDuration(Duration value, Duration minimum, Duration maximum) {
  if (maximum < minimum) return minimum;
  if (value < minimum) return minimum;
  if (value > maximum) return maximum;
  return value;
}
