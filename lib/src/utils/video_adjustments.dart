import 'dart:ui';

import 'package:photographers_reference_app/src/utils/edit_combined_color_filter.dart';
import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';

/// The six adjustments supported by the video editor, expressed in the same
/// UI units as the still-image editor.
///
/// Exposure is in stops (-5..+5). The other controls are UI points
/// (-100..+100). Values are clamped when they are converted for preview or
/// export, so persisted or programmatic input cannot produce invalid filter
/// parameters.
class VideoAdjustments {
  static const double exposureMin = -5.0;
  static const double exposureMax = 5.0;
  static const double uiPointMin = -100.0;
  static const double uiPointMax = 100.0;

  final double exposure;
  final double contrast;
  final double highlights;
  final double shadows;
  final double saturation;
  final double temperature;

  const VideoAdjustments({
    this.exposure = 0.0,
    this.contrast = 0.0,
    this.highlights = 0.0,
    this.shadows = 0.0,
    this.saturation = 0.0,
    this.temperature = 0.0,
  });

  static const neutral = VideoAdjustments();

  bool get isNeutral => normalized == neutral;

  VideoAdjustments get normalized => VideoAdjustments(
        exposure: exposure.clamp(exposureMin, exposureMax).toDouble(),
        contrast: _clampUiPoint(contrast),
        highlights: _clampUiPoint(highlights),
        shadows: _clampUiPoint(shadows),
        saturation: _clampUiPoint(saturation),
        temperature: _clampUiPoint(temperature),
      );

  VideoAdjustments reset() => neutral;

  VideoAdjustments copyWith({
    double? exposure,
    double? contrast,
    double? highlights,
    double? shadows,
    double? saturation,
    double? temperature,
  }) {
    return VideoAdjustments(
      exposure: exposure ?? this.exposure,
      contrast: contrast ?? this.contrast,
      highlights: highlights ?? this.highlights,
      shadows: shadows ?? this.shadows,
      saturation: saturation ?? this.saturation,
      temperature: temperature ?? this.temperature,
    ).normalized;
  }

  /// Parameters shared with the still-image preview approximation.
  ///
  /// Flutter's [ColorFilter] operates in display space and cannot reproduce
  /// FFmpeg's separate exposure and curves filters exactly. It is deliberately
  /// used as a responsive directional preview: neutral is an identity matrix,
  /// and each control moves the same tonal/color region in the same direction
  /// as export. Export remains the deterministic rendering authority.
  EditAdjustments get previewAdjustments {
    final value = normalized;
    return EditAdjustments.fromUi(
      exposure: value.exposure,
      contrast: value.contrast,
      highlights: value.highlights,
      shadows: value.shadows,
      saturation: value.saturation,
      temperature: value.temperature,
    );
  }

  ColorFilter get previewColorFilter =>
      editPreviewColorFilter(previewAdjustments);

  List<double> get previewColorMatrix =>
      editPreviewColorMatrix(previewAdjustments);

  static double _clampUiPoint(double value) =>
      value.clamp(uiPointMin, uiPointMax).toDouble();

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VideoAdjustments &&
          exposure == other.exposure &&
          contrast == other.contrast &&
          highlights == other.highlights &&
          shadows == other.shadows &&
          saturation == other.saturation &&
          temperature == other.temperature;

  @override
  int get hashCode => Object.hash(
        exposure,
        contrast,
        highlights,
        shadows,
        saturation,
        temperature,
      );
}

/// Builds the complete video filter list in a fixed order:
///
/// 1. exposure
/// 2. contrast and saturation
/// 3. shadows and highlights
/// 4. temperature
/// 5. scale
/// 6. frame rate
///
/// Visual adjustments intentionally precede geometry/rate changes, keeping
/// their reference response independent of export resolution and FPS. Empty
/// or neutral stages are omitted. [scaleFilter] and [fpsFilter] are accepted
/// as already-built filter fragments so the current export options can be
/// integrated without duplicating their policy here.
List<String> buildVideoExportFilters({
  VideoAdjustments adjustments = VideoAdjustments.neutral,
  String? scaleFilter,
  String? fpsFilter,
}) {
  final value = adjustments.normalized;
  final filters = <String>[
    ..._exposureFilters(value.exposure),
    if (value.contrast != 0.0 || value.saturation != 0.0) _eqFilter(value),
    if (value.shadows != 0.0 || value.highlights != 0.0) _curvesFilter(value),
    if (value.temperature != 0.0) _temperatureFilter(value.temperature),
  ];

  if (scaleFilter != null && scaleFilter.trim().isNotEmpty) {
    filters.add(scaleFilter.trim());
  }
  if (fpsFilter != null && fpsFilter.trim().isNotEmpty) {
    filters.add(fpsFilter.trim());
  }
  return filters;
}

/// Returns `-vf` arguments for [buildVideoExportFilters], or no arguments for
/// a completely neutral export with no scale/FPS conversion.
List<String> buildVideoFilterArguments({
  VideoAdjustments adjustments = VideoAdjustments.neutral,
  String? scaleFilter,
  String? fpsFilter,
}) {
  final filters = buildVideoExportFilters(
    adjustments: adjustments,
    scaleFilter: scaleFilter,
    fpsFilter: fpsFilter,
  );
  return filters.isEmpty ? const [] : ['-vf', filters.join(',')];
}

/// Builds the command string accepted by FFmpegKit from an argv-style list.
///
/// Every argument is POSIX-shell escaped. In particular, paths and filter
/// strings containing whitespace, quotes, `$`, semicolons, or other shell
/// metacharacters cannot become additional arguments or commands.
String ffmpegCommandFromArguments(Iterable<String> arguments) =>
    arguments.map(ffmpegShellEscapeArgument).join(' ');

String ffmpegShellEscapeArgument(String argument) {
  if (argument.isEmpty) return "''";
  if (RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(argument)) {
    return argument;
  }
  return "'${argument.replaceAll("'", "'\"'\"'")}'";
}

List<String> _exposureFilters(double stops) {
  if (stops == 0.0) return const [];

  // FFmpeg's exposure filter accepts -3..+3 EV. Chaining a second stage keeps
  // the photo editor's full +/-5 EV range instead of silently narrowing it.
  final filters = <String>[];
  var remaining = stops;
  while (remaining.abs() > 3.0) {
    final stage = remaining.isNegative ? -3.0 : 3.0;
    filters.add('exposure=exposure=${_decimal(stage)}');
    remaining -= stage;
  }
  if (remaining != 0.0) {
    filters.add('exposure=exposure=${_decimal(remaining)}');
  }
  return filters;
}

String _eqFilter(VideoAdjustments value) {
  final options = <String>[];
  if (value.contrast != 0.0) {
    // Matches EditAdjustments.fromUi's established 0.5..1.5 mapping.
    options.add('contrast=${_decimal(1.0 + value.contrast / 200.0)}');
  }
  if (value.saturation != 0.0) {
    // Matches EditAdjustments.fromUi's established 0..2 mapping.
    options.add('saturation=${_decimal(1.0 + value.saturation / 100.0)}');
  }
  return 'eq=${options.join(':')}';
}

String _curvesFilter(VideoAdjustments value) {
  // Curves is a deterministic display-referred approximation of the still
  // editor's perceptual selective-tone masks. Endpoints remain fixed and the
  // two inner points stay ordered for every legal UI value.
  final shadowOutput = 0.25 + value.shadows / 100.0 * 0.18;
  final highlightOutput = 0.75 + value.highlights / 100.0 * 0.18;
  return 'curves=all=0/0 0.25/${_decimal(shadowOutput)} '
      '0.75/${_decimal(highlightOutput)} 1/1';
}

String _temperatureFilter(double temperature) {
  // This is intentionally luminance-near-neutral rather than an exposure
  // control. Positive temperature raises red and lowers blue; negative does
  // the inverse. The still preview's Bradford transform is more perceptual,
  // so exact pixel parity is not claimed.
  final amount = temperature / 100.0 * 0.18;
  final red = 1.0 + amount;
  final blue = 1.0 - amount;
  return 'colorchannelmixer=rr=${_decimal(red)}:gg=1:bb=${_decimal(blue)}';
}

String _decimal(double value) {
  if (value == 0.0) return '0';
  final fixed = value.toStringAsFixed(6);
  return fixed
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
}
