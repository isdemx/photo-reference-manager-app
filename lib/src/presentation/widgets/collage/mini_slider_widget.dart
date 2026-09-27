import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';

/// Компактный слайдер: тонкий трек, подпись + значение, двойной тап — сброс к центру
class MiniSlider extends StatelessWidget {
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
  });

  @override
  Widget build(BuildContext context) {
    final txt = (format ?? ((v) => v.toStringAsFixed(2)))(value);
    final appColors = context.appThemeColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label,
                style: TextStyle(color: appColors.subtle, fontSize: 11)),
            const Spacer(),
            Text(txt,
                style: TextStyle(
                    color: appColors.text,
                    fontSize: 11,
                    fontFeatures: [ui.FontFeature.tabularFigures()])),
          ],
        ),
        const SizedBox(height: 1),
        GestureDetector(
          onDoubleTap: () => onChanged(centerValue),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (trackGradient != null)
                Positioned(
                  left: 7,
                  right: 7,
                  child: IgnorePointer(
                    child: Container(
                      height: 1.5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        gradient: LinearGradient(colors: trackGradient!),
                      ),
                    ),
                  ),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 1.5,
                  thumbShape:
                      RoundSliderThumbShape(enabledThumbRadius: thumbRadius),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 10),
                  activeTrackColor: trackGradient == null
                      ? appColors.text
                      : Colors.transparent,
                  inactiveTrackColor: trackGradient == null
                      ? appColors.border.withValues(alpha: isDark ? 0.9 : 0.7)
                      : Colors.transparent,
                  thumbColor: appColors.text,
                  overlayColor: appColors.surfaceAlt
                      .withValues(alpha: isDark ? 0.18 : 0.12),
                  tickMarkShape:
                      const RoundSliderTickMarkShape(tickMarkRadius: 0.0),
                ),
                child: Slider(
                  min: min,
                  max: max,
                  divisions: divisions,
                  value: value.clamp(min, max),
                  onChanged: (v) {
                    // Keep the neutral snap local to one slider step. A wider
                    // magnetic zone makes fine controls (notably exposure)
                    // unable to select small values around zero.
                    final threshold = (max - min) / divisions / 2;
                    if ((v - centerValue).abs() < threshold) {
                      onChanged(centerValue);
                    } else {
                      onChanged(v);
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
