import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage/action_icon_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage/mini_slider_widget.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';

class PhotoAdjustmentsPanel extends StatelessWidget {
  final VoidCallback onRotateLeft;
  final VoidCallback onRotateRight;
  final VoidCallback onFlipX;
  final VoidCallback? onFlipY;
  final VoidCallback? onSendBackward;
  final VoidCallback? onBringForward;
  final VoidCallback? onDone;
  final VoidCallback? onReset;
  final bool vertical;
  final bool compactHorizontal;
  final bool useExposureControl;
  final bool showOpacity;
  final bool showTransforms;
  final bool showHistogram;
  final List<Widget> extraActions;
  final bool transparentBackground;
  final bool denseSliders;
  final EditHistogram? histogram;
  final String? histogramMessage;

  final double brightness;
  final double exposure;
  final double saturation;
  final double temp;
  final double tint;
  final double hue;
  final double contrast;
  final double opacity;

  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onSaturationChanged;
  final ValueChanged<double> onTempChanged;
  final ValueChanged<double>? onTintChanged;
  final ValueChanged<double> onHueChanged;
  final ValueChanged<double> onContrastChanged;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<double>? onExposureChanged;
  final ValueChanged<double>? onHighlightsChanged;
  final ValueChanged<double>? onShadowsChanged;
  final ValueChanged<double>? onWhitesChanged;
  final ValueChanged<double>? onBlacksChanged;
  final double highlights;
  final double shadows;
  final double whites;
  final double blacks;

  const PhotoAdjustmentsPanel({
    super.key,
    required this.onRotateLeft,
    required this.onRotateRight,
    required this.onFlipX,
    this.onFlipY,
    this.onSendBackward,
    this.onBringForward,
    this.onDone,
    this.onReset,
    this.vertical = false,
    this.compactHorizontal = false,
    this.useExposureControl = false,
    this.showOpacity = true,
    this.showTransforms = true,
    this.showHistogram = true,
    this.extraActions = const [],
    this.transparentBackground = false,
    this.denseSliders = false,
    this.histogram,
    this.histogramMessage,
    required this.brightness,
    this.exposure = 0.0,
    required this.saturation,
    required this.temp,
    this.tint = 0.0,
    required this.hue,
    required this.contrast,
    required this.opacity,
    required this.onBrightnessChanged,
    required this.onSaturationChanged,
    required this.onTempChanged,
    this.onTintChanged,
    required this.onHueChanged,
    required this.onContrastChanged,
    required this.onOpacityChanged,
    this.onExposureChanged,
    this.onHighlightsChanged,
    this.onShadowsChanged,
    this.onWhitesChanged,
    this.onBlacksChanged,
    this.highlights = 0.0,
    this.shadows = 0.0,
    this.whites = 0.0,
    this.blacks = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final isMobile = isMobilePlatform;
    final appColors = context.appThemeColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: transparentBackground
          ? Colors.transparent
          : appColors.surface.withValues(alpha: isDark ? 0.94 : 0.97),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        child: Builder(
          builder: (context) {
            final thumbRadius = useExposureControl ? 6.75 : 5.5;
            final sliders = <Widget>[
              MiniSlider(
                dense: denseSliders,
                thumbRadius: thumbRadius,
                label: useExposureControl ? 'Exposure' : 'Brightness',
                value: useExposureControl ? exposure : brightness,
                min: useExposureControl ? -5.0 : 0.0,
                max: useExposureControl ? 5.0 : 4.0,
                divisions: useExposureControl ? 1000 : 20,
                centerValue: useExposureControl ? 0.0 : 1.0,
                format: useExposureControl
                    ? (v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(2)}'
                    : null,
                onChanged: useExposureControl
                    ? (onExposureChanged ?? (_) {})
                    : onBrightnessChanged,
              ),
              MiniSlider(
                dense: denseSliders,
                thumbRadius: thumbRadius,
                label: 'Saturation',
                value: saturation,
                min: useExposureControl ? -100.0 : 0.0,
                max: useExposureControl ? 100.0 : 2.0,
                divisions: useExposureControl ? 200 : 20,
                centerValue: useExposureControl ? 0.0 : 1.0,
                trackGradient: useExposureControl
                    ? const [
                        Color(0xFF6E86A8),
                        Color(0xFF9EA5A0),
                        Color(0xFFE17A5F),
                      ]
                    : null,
                format: useExposureControl
                    ? (v) => '${v >= 0 ? '+' : ''}${v.round()}'
                    : null,
                onChanged: onSaturationChanged,
              ),
              MiniSlider(
                dense: denseSliders,
                thumbRadius: thumbRadius,
                label: 'Temperature',
                value: temp,
                min: useExposureControl ? -100.0 : -5.0,
                max: useExposureControl ? 100.0 : 5.0,
                divisions: useExposureControl ? 200 : 20,
                centerValue: 0.0,
                trackGradient: useExposureControl
                    ? const [
                        Color(0xFF4B86C5),
                        Color(0xFF9EA5A0),
                        Color(0xFFE4B64A),
                      ]
                    : null,
                format: useExposureControl
                    ? (v) => '${v >= 0 ? '+' : ''}${v.round()}'
                    : null,
                onChanged: onTempChanged,
              ),
              if (useExposureControl)
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Tint',
                  value: tint,
                  min: -100.0,
                  max: 100.0,
                  divisions: 200,
                  centerValue: 0.0,
                  trackGradient: const [
                    Color(0xFF48A868),
                    Color(0xFF9EA5A0),
                    Color(0xFFD05B9D),
                  ],
                  format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                  onChanged: onTintChanged ?? (_) {},
                ),
              MiniSlider(
                dense: denseSliders,
                thumbRadius: thumbRadius,
                label: 'Hue',
                value: hue,
                min: useExposureControl ? -100.0 : -math.pi / 4,
                max: useExposureControl ? 100.0 : math.pi / 4,
                divisions: useExposureControl ? 200 : 20,
                centerValue: 0.0,
                format: useExposureControl
                    ? (v) => '${v >= 0 ? '+' : ''}${v.round()}'
                    : (v) => '${(v * 180 / math.pi).toStringAsFixed(0)}°',
                onChanged: onHueChanged,
              ),
              MiniSlider(
                dense: denseSliders,
                thumbRadius: thumbRadius,
                label: 'Contrast',
                value: contrast,
                min: useExposureControl ? -100.0 : 0.0,
                max: useExposureControl ? 100.0 : 2.0,
                divisions: useExposureControl ? 200 : 20,
                centerValue: useExposureControl ? 0.0 : 1.0,
                format: useExposureControl
                    ? (v) => '${v >= 0 ? '+' : ''}${v.round()}'
                    : (v) => '${v.toStringAsFixed(2)}x',
                onChanged: onContrastChanged,
              ),
              if (useExposureControl) ...[
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Highlights',
                  value: highlights,
                  min: -100.0,
                  max: 100.0,
                  divisions: 200,
                  centerValue: 0.0,
                  format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                  onChanged: onHighlightsChanged ?? (_) {},
                ),
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Shadows',
                  value: shadows,
                  min: -100.0,
                  max: 100.0,
                  divisions: 200,
                  centerValue: 0.0,
                  format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                  onChanged: onShadowsChanged ?? (_) {},
                ),
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Whites',
                  value: whites,
                  min: -100.0,
                  max: 100.0,
                  divisions: 200,
                  centerValue: 0.0,
                  format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                  onChanged: onWhitesChanged ?? (_) {},
                ),
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Blacks',
                  value: blacks,
                  min: -100.0,
                  max: 100.0,
                  divisions: 200,
                  centerValue: 0.0,
                  format: (v) => '${v >= 0 ? '+' : ''}${v.round()}',
                  onChanged: onBlacksChanged ?? (_) {},
                ),
              ],
              if (showOpacity)
                MiniSlider(
                  dense: denseSliders,
                  thumbRadius: thumbRadius,
                  label: 'Opacity',
                  value: opacity,
                  min: 0.0,
                  max: 1.0,
                  divisions: 20,
                  centerValue: 1.0,
                  format: (v) => '${(v * 100).round()}%',
                  onChanged: onOpacityChanged,
                ),
            ];

            final histogramWidget =
                showHistogram && (histogram != null || histogramMessage != null)
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(0, 4, 0, 2),
                        child: histogram != null
                            ? EditHistogramView(histogram: histogram!)
                            : Text(
                                histogramMessage!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: appColors.subtle,
                                  fontSize: 11,
                                ),
                              ),
                      )
                    : const SizedBox.shrink();

            final actions = <Widget>[
              if (showTransforms)
                ActionIcon(
                  icon: Icons.rotate_left,
                  tooltip: 'Rotate -90°',
                  onPressed: onRotateLeft,
                ),
              if (showTransforms)
                ActionIcon(
                  icon: Icons.rotate_right,
                  tooltip: 'Rotate +90°',
                  onPressed: onRotateRight,
                ),
              if (showTransforms)
                ActionIcon(
                  icon: Icons.flip,
                  tooltip: 'Flip horizontal',
                  onPressed: onFlipX,
                ),
              if (showTransforms && onFlipY != null)
                ActionIcon(
                  icon: Icons.flip_camera_android,
                  tooltip: 'Flip vertical',
                  onPressed: onFlipY!,
                ),
              if (onSendBackward != null)
                ActionIcon(
                  icon: Icons.vertical_align_bottom,
                  tooltip: 'Send backward',
                  onPressed: onSendBackward!,
                ),
              if (onBringForward != null)
                ActionIcon(
                  icon: Icons.vertical_align_top,
                  tooltip: 'Bring forward',
                  onPressed: onBringForward!,
                ),
              if (onDone != null)
                SizedBox(
                  height: 28,
                  child: ElevatedButton(
                    onPressed: onDone,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      backgroundColor:
                          appColors.surfaceAlt.withValues(alpha: 0.92),
                      foregroundColor: appColors.text,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      'OK',
                      style: TextStyle(fontSize: 12, letterSpacing: 0.2),
                    ),
                  ),
                ),
              ...extraActions,
              if (onReset != null)
                SizedBox(
                  height: 28,
                  child: ElevatedButton(
                    onPressed: onReset,
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      backgroundColor:
                          appColors.surfaceAlt.withValues(alpha: 0.72),
                      foregroundColor: appColors.text,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      'Reset',
                      style: TextStyle(fontSize: 12, letterSpacing: 0.2),
                    ),
                  ),
                ),
            ];

            if (compactHorizontal) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  histogramWidget,
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                  const SizedBox(height: 4),
                  Divider(color: appColors.border, height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const columns = 2;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: sliders
                            .map(
                              (slider) => SizedBox(
                                width: constraints.maxWidth / columns - 12,
                                child: slider,
                              ),
                            )
                            .toList(),
                      );
                    },
                  ),
                ],
              );
            }

            if (vertical) {
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    histogramWidget,
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      alignment: WrapAlignment.center,
                      children: actions,
                    ),
                    const SizedBox(height: 8),
                    Divider(color: appColors.border, height: 1),
                    const SizedBox(height: 8),
                    ...sliders.expand(
                      (slider) => [
                        slider,
                        SizedBox(height: denseSliders ? 2 : 7),
                      ],
                    ),
                  ],
                ),
              );
            }

            if (isMobile) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  histogramWidget,
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.center,
                    children: actions,
                  ),
                  const SizedBox(height: 4),
                  Divider(color: appColors.border, height: 8),
                  LayoutBuilder(
                    builder: (context, c) {
                      final columns = 2;
                      return Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: sliders
                            .map((w) => SizedBox(
                                  width: c.maxWidth / columns - 12,
                                  child: w,
                                ))
                            .toList(),
                      );
                    },
                  ),
                ],
              );
            }

            return Row(
              children: [
                ActionIcon(
                  icon: Icons.rotate_left,
                  tooltip: 'Rotate -90°',
                  onPressed: onRotateLeft,
                ),
                const SizedBox(width: 4),
                ActionIcon(
                  icon: Icons.rotate_right,
                  tooltip: 'Rotate +90°',
                  onPressed: onRotateRight,
                ),
                ActionIcon(
                  icon: Icons.flip,
                  tooltip: 'Flip horizontal',
                  onPressed: onFlipX,
                ),
                if (onFlipY != null)
                  ActionIcon(
                    icon: Icons.flip_camera_android,
                    tooltip: 'Flip vertical',
                    onPressed: onFlipY!,
                  ),
                if (onSendBackward != null)
                  ActionIcon(
                    icon: Icons.vertical_align_bottom,
                    tooltip: 'Send backward',
                    onPressed: onSendBackward!,
                  ),
                if (onBringForward != null)
                  ActionIcon(
                    icon: Icons.vertical_align_top,
                    tooltip: 'Bring forward',
                    onPressed: onBringForward!,
                  ),
                VerticalDivider(
                  color: appColors.border,
                  thickness: 1,
                  width: 12,
                  indent: 4,
                  endIndent: 4,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final columns = c.maxWidth > 900 ? 3 : 2;
                      return Column(
                        children: [
                          histogramWidget,
                          Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            children: sliders
                                .map((w) => SizedBox(
                                      width: c.maxWidth / columns - 12,
                                      child: w,
                                    ))
                                .toList(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                if (onDone != null) ...[
                  const VerticalDivider(
                    color: Colors.white24,
                    thickness: 1,
                    width: 12,
                    indent: 4,
                    endIndent: 4,
                  ),
                  SizedBox(
                    height: 28,
                    child: ElevatedButton(
                      onPressed: onDone,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        backgroundColor: Colors.white10,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text(
                        'OK',
                        style: TextStyle(fontSize: 12, letterSpacing: 0.2),
                      ),
                    ),
                  ),
                  if (onReset != null) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      height: 28,
                      child: ElevatedButton(
                        onPressed: onReset,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          backgroundColor:
                              appColors.surfaceAlt.withValues(alpha: 0.72),
                          foregroundColor: appColors.text,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                        child: const Text(
                          'Reset',
                          style: TextStyle(fontSize: 12, letterSpacing: 0.2),
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class EditHistogramView extends StatefulWidget {
  final EditHistogram histogram;
  final bool compact;

  const EditHistogramView({
    super.key,
    required this.histogram,
    this.compact = false,
  });

  @override
  State<EditHistogramView> createState() => _EditHistogramViewState();
}

class _EditHistogramViewState extends State<EditHistogramView> {
  bool _showRed = true;
  bool _showGreen = true;
  bool _showBlue = true;
  bool _showWhite = true;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return SizedBox(
      height: widget.compact ? 92 : 162,
      child: Column(
        children: [
          Expanded(
            child: CustomPaint(
              painter: _HistogramPainter(
                histogram: widget.histogram,
                showRed: _showRed,
                showGreen: _showGreen,
                showBlue: _showBlue,
                showWhite: _showWhite,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 8, 3),
                child: Stack(
                  children: [
                    if (!widget.compact)
                      Align(
                        alignment: Alignment.topLeft,
                        child: Text(
                          'RGB + L  •  post-adjustment  •  √ density',
                          style: TextStyle(color: colors.subtle, fontSize: 9),
                        ),
                      ),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Text(
                        '${widget.histogram.clippedShadows}↓  ${widget.histogram.clippedHighlights}↑',
                        style: TextStyle(color: colors.subtle, fontSize: 9),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!widget.compact)
            SizedBox(
              height: 28,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  _HistogramChannelToggle(
                    label: 'Red',
                    color: Colors.redAccent,
                    selected: _showRed,
                    onChanged: () => setState(() => _showRed = !_showRed),
                  ),
                  _HistogramChannelToggle(
                    label: 'Green',
                    color: Colors.greenAccent,
                    selected: _showGreen,
                    onChanged: () => setState(() => _showGreen = !_showGreen),
                  ),
                  _HistogramChannelToggle(
                    label: 'Blue',
                    color: Colors.blueAccent,
                    selected: _showBlue,
                    onChanged: () => setState(() => _showBlue = !_showBlue),
                  ),
                  _HistogramChannelToggle(
                    label: 'White',
                    color: Colors.white,
                    selected: _showWhite,
                    onChanged: () => setState(() => _showWhite = !_showWhite),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _HistogramChannelToggle extends StatelessWidget {
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onChanged;

  const _HistogramChannelToggle({
    required this.label,
    required this.color,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label histogram channel',
      button: true,
      toggled: selected,
      child: Tooltip(
        message: '$label channel ${selected ? 'on' : 'off'}',
        child: InkWell(
          onTap: onChanged,
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            width: 34,
            height: 28,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  color: selected ? color : Colors.transparent,
                  border: Border.all(color: color, width: 1.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HistogramPainter extends CustomPainter {
  final EditHistogram histogram;
  final bool showRed;
  final bool showGreen;
  final bool showBlue;
  final bool showWhite;

  const _HistogramPainter({
    required this.histogram,
    required this.showRed,
    required this.showGreen,
    required this.showBlue,
    required this.showWhite,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plot = Rect.fromLTWH(8, 20, size.width - 16, size.height - 30);
    final visibleChannels = <List<int>>[
      if (showRed) histogram.red,
      if (showGreen) histogram.green,
      if (showBlue) histogram.blue,
      if (showWhite) histogram.luminance,
    ];
    final maxValue = visibleChannels
        .expand((channel) => channel)
        .fold<int>(0, (max, value) => value > max ? value : max);
    final scaleMax = maxValue == 0 ? 1 : maxValue;

    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.10)
      ..strokeWidth = 0.7;
    for (final fraction in [0.25, 0.5, 0.75]) {
      final y = plot.bottom - plot.height * fraction;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
    }
    canvas.drawLine(
      Offset(plot.center.dx, plot.top),
      Offset(plot.center.dx, plot.bottom),
      gridPaint,
    );

    double normalized(int value) => math.sqrt(value / scaleMax);

    void drawChannel(List<int> channel, Color color) {
      final path = Path();
      for (var i = 0; i < channel.length; i++) {
        final x = plot.left + plot.width * i / 255.0;
        final y = plot.bottom - plot.height * normalized(channel[i]);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      final fillPath = Path.from(path)
        ..lineTo(plot.right, plot.bottom)
        ..lineTo(plot.left, plot.bottom)
        ..close();
      canvas.drawPath(
        fillPath,
        Paint()
          ..color = color.withValues(alpha: 0.08)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.78)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15,
      );
    }

    if (showRed) drawChannel(histogram.red, Colors.redAccent);
    if (showGreen) drawChannel(histogram.green, Colors.greenAccent);
    if (showBlue) drawChannel(histogram.blue, Colors.blueAccent);
    if (showWhite) drawChannel(histogram.luminance, Colors.white);

    final clipWidth = plot.width / 255.0 * 4;
    canvas.drawRect(
      Rect.fromLTWH(plot.left, plot.top, clipWidth, plot.height),
      Paint()..color = Colors.blueAccent.withValues(alpha: 0.30),
    );
    canvas.drawRect(
      Rect.fromLTWH(plot.right - clipWidth, plot.top, clipWidth, plot.height),
      Paint()..color = Colors.redAccent.withValues(alpha: 0.30),
    );
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter oldDelegate) =>
      oldDelegate.histogram != histogram ||
      oldDelegate.showRed != showRed ||
      oldDelegate.showGreen != showGreen ||
      oldDelegate.showBlue != showBlue ||
      oldDelegate.showWhite != showWhite;
}
