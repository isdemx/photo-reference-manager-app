import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';

double magnetizeMiniSliderValue({
  required double value,
  required double min,
  required double max,
  required int divisions,
  required double centerValue,
}) {
  final step = (max - min) / divisions;
  final magneticRadius = math.max(step * 1.5, (max - min) * .0075);
  return (value - centerValue).abs() <= magneticRadius ? centerValue : value;
}

/// Компактный слайдер: тонкий трек, подпись + значение, двойной тап — сброс к центру
class MiniSlider extends StatefulWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final double centerValue;
  final ValueChanged<double> onChanged;
  final String Function(double v)? format;
  final List<Color>? trackGradient;
  final double thumbRadius;
  final bool dense;

  const MiniSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.centerValue,
    required this.onChanged,
    this.format,
    this.trackGradient,
    this.thumbRadius = 5.5,
    this.dense = false,
  });

  @override
  State<MiniSlider> createState() => _MiniSliderState();
}

class _MiniSliderState extends State<MiniSlider> {
  late double _displayValue;
  bool _dragging = false;
  bool _insideMagneticZone = false;

  @override
  void initState() {
    super.initState();
    _displayValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant MiniSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    // While dragging, the thumb follows the pointer locally even if rendering
    // the edited photo takes longer than one input event.
    if (!_dragging && widget.value != _displayValue) {
      _displayValue = widget.value;
    }
  }

  double _magnetize(double rawValue) {
    final value = magnetizeMiniSliderValue(
      value: rawValue,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      centerValue: widget.centerValue,
    );
    final inside = value == widget.centerValue;
    if (inside && !_insideMagneticZone) {
      HapticFeedback.selectionClick();
    }
    _insideMagneticZone = inside;
    return value;
  }

  @override
  Widget build(BuildContext context) {
    final txt = (widget.format ?? ((v) => v.toStringAsFixed(2)))(_displayValue);
    final appColors = context.appThemeColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(widget.label,
                style: TextStyle(
                    color: appColors.subtle, fontSize: widget.dense ? 10 : 11)),
            const Spacer(),
            Text(txt,
                style: TextStyle(
                    color: appColors.text,
                    fontSize: widget.dense ? 10 : 11,
                    fontFeatures: [ui.FontFeature.tabularFigures()])),
          ],
        ),
        if (!widget.dense) const SizedBox(height: 1),
        GestureDetector(
          onDoubleTap: () {
            HapticFeedback.selectionClick();
            setState(() => _displayValue = widget.centerValue);
            widget.onChanged(widget.centerValue);
          },
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.trackGradient != null)
                Positioned(
                  left: 7,
                  right: 7,
                  child: IgnorePointer(
                    child: Container(
                      height: 1.5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        gradient: LinearGradient(colors: widget.trackGradient!),
                      ),
                    ),
                  ),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 1.5,
                  thumbShape: RoundSliderThumbShape(
                      enabledThumbRadius: widget.thumbRadius),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 10),
                  activeTrackColor: widget.trackGradient == null
                      ? appColors.text
                      : Colors.transparent,
                  inactiveTrackColor: widget.trackGradient == null
                      ? appColors.border.withValues(alpha: isDark ? 0.9 : 0.7)
                      : Colors.transparent,
                  thumbColor: appColors.text,
                  overlayColor: appColors.surfaceAlt
                      .withValues(alpha: isDark ? 0.18 : 0.12),
                  tickMarkShape:
                      const RoundSliderTickMarkShape(tickMarkRadius: 0.0),
                ),
                child: SizedBox(
                  height: widget.dense ? 30 : null,
                  child: Slider(
                    min: widget.min,
                    max: widget.max,
                    divisions: widget.divisions,
                    value: _displayValue.clamp(widget.min, widget.max),
                    onChangeStart: (_) {
                      _dragging = true;
                      _insideMagneticZone =
                          (_displayValue - widget.centerValue).abs() < .000001;
                    },
                    onChangeEnd: (_) {
                      _dragging = false;
                      _insideMagneticZone = false;
                    },
                    onChanged: (rawValue) {
                      final value = _magnetize(rawValue);
                      setState(() => _displayValue = value);
                      widget.onChanged(value);
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
