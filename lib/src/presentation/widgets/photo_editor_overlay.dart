import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_session.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:ffmpeg_kit_flutter_new/session_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_adjustments_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/edit_sidebar_components.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage/mini_slider_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_filmstrip_timeline.dart';
import 'package:image/image.dart' as img;
import 'package:image_editor/image_editor.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photographers_reference_app/src/data/utils/compress_photo_isolate.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_controls_widget.dart';
import 'package:photographers_reference_app/src/presentation/helpers/images_helpers.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_tag_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_to_folder_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_tags_view_widget.dart';
import 'package:photographers_reference_app/src/utils/edit_image_adjustments.dart';
import 'package:photographers_reference_app/src/utils/handle_video_upload.dart';
import 'package:photographers_reference_app/src/utils/media_file_name_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/video_adjustments.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

enum EditorNavigationDirection { previous, next }

enum IosPhotoEditorTool { colors, crop, metadata }

bool useIosPhotoEditorLayout({
  required bool isIos,
  required bool isVideo,
}) =>
    isIos && !isVideo;

EditorNavigationDirection? editorNavigationDirectionForKey(
  LogicalKeyboardKey key,
) {
  if (key == LogicalKeyboardKey.arrowLeft) {
    return EditorNavigationDirection.previous;
  }
  if (key == LogicalKeyboardKey.arrowRight) {
    return EditorNavigationDirection.next;
  }
  return null;
}

@immutable
class VideoExportTiming {
  const VideoExportTiming({
    required this.startMs,
    required this.durationMs,
    required this.hasTrim,
  });

  final int startMs;
  final int durationMs;
  final bool hasTrim;
}

VideoExportTiming resolveVideoExportTiming({
  required Duration sourceDuration,
  required double trimStartFraction,
  required double trimEndFraction,
}) {
  final sourceMs = math.max(0, sourceDuration.inMilliseconds);
  final startMs = (sourceMs * trimStartFraction.clamp(0.0, 1.0)).round();
  final endMs = (sourceMs * trimEndFraction.clamp(0.0, 1.0)).round();
  final spanMs = math.max(0, endMs - startMs);
  final hasTrim = spanMs >= 200 && (startMs > 0 || endMs < sourceMs);
  return VideoExportTiming(
    startMs: hasTrim ? startMs : 0,
    durationMs: hasTrim ? spanMs : sourceMs,
    hasTrim: hasTrim,
  );
}

double videoExportProgressFraction({
  required int processedMs,
  required int outputDurationMs,
}) {
  if (outputDurationMs <= 0) return 0;
  return (processedMs / outputDurationMs).clamp(0.0, 1.0).toDouble();
}

List<String> videoExportInputArguments({
  required String inputPath,
  required VideoExportTiming timing,
}) {
  return [
    if (timing.hasTrim) ...[
      '-ss',
      (timing.startMs / 1000).toStringAsFixed(3),
    ],
    '-i',
    inputPath,
    if (timing.hasTrim) ...[
      '-t',
      (timing.durationMs / 1000).toStringAsFixed(3),
    ],
  ];
}

Future<FFmpegSession> waitForVideoExportSession({
  required FFmpegSession session,
  required Future<FFmpegSession> callbackCompletion,
  Duration pollInterval = const Duration(milliseconds: 250),
}) async {
  while (true) {
    final state = await session.getState();
    if (state == SessionState.completed || state == SessionState.failed) {
      return session;
    }
    if (await session.getReturnCode() != null) return session;
    final callbackWon = await Future.any<bool>([
      callbackCompletion.then((_) => true),
      Future<bool>.delayed(pollInterval, () => false),
    ]);
    if (callbackWon) return callbackCompletion;
  }
}

class PhotoEditorOverlay extends StatefulWidget {
  final Photo photo;
  final Future<void> Function(Uint8List bytes, bool overwrite, String comment)
      onSave;
  final void Function(Photo newPhoto)? onAddNewPhoto;
  final bool hasPrevious;
  final bool hasNext;
  final VoidCallback? onOpenPrevious;
  final VoidCallback? onOpenNext;
  final Future<bool> Function()? onDelete;

  const PhotoEditorOverlay({
    super.key,
    required this.photo,
    required this.onSave,
    this.onAddNewPhoto,
    this.hasPrevious = false,
    this.hasNext = false,
    this.onOpenPrevious,
    this.onOpenNext,
    this.onDelete,
  });

  @override
  State<PhotoEditorOverlay> createState() => _PhotoEditorOverlayState();
}

Uint8List cropEncodeJpgIsolate(Map<String, dynamic> job) {
  final Uint8List bytes = job['bytes'] as Uint8List;
  final int x = job['x'] as int;
  final int y = job['y'] as int;
  final int w = job['w'] as int;
  final int h = job['h'] as int;
  final int quality = job['quality'] as int? ?? 95;
  final double rotationDeg = (job['rotationDeg'] as double? ?? 0.0) % 360.0;
  final bool flipX = job['flipX'] as bool? ?? false;
  final bool flipY = job['flipY'] as bool? ?? false;
  final double exposure = job['exposure'] as double? ?? 0.0;
  final double saturation = job['saturation'] as double? ?? 0.0;
  final double temp = job['temp'] as double? ?? 0.0;
  final double tint = job['tint'] as double? ?? 0.0;
  final double hue = job['hue'] as double? ?? 0.0;
  final double contrast = job['contrast'] as double? ?? 0.0;
  final double highlights = job['highlights'] as double? ?? 0.0;
  final double shadows = job['shadows'] as double? ?? 0.0;
  final double whites = job['whites'] as double? ?? 0.0;
  final double blacks = job['blacks'] as double? ?? 0.0;
  final String format = (job['format'] as String? ?? 'jpg').toLowerCase();

  final image = img.decodeImage(bytes);
  if (image == null) return Uint8List(0);

  final int safeX = x.clamp(0, image.width - 1);
  final int safeY = y.clamp(0, image.height - 1);
  final int safeW = w.clamp(1, image.width - safeX);
  final int safeH = h.clamp(1, image.height - safeY);

  img.Image working = img.copyCrop(
    image,
    x: safeX,
    y: safeY,
    width: safeW,
    height: safeH,
  );

  if (rotationDeg != 0.0) {
    working = img.copyRotate(working, angle: rotationDeg);
  }
  if (flipX) {
    working = img.flipHorizontal(working);
  }
  if (flipY) {
    working = img.flipVertical(working);
  }

  final adjustments = EditAdjustments.fromUi(
    exposure: exposure,
    saturation: saturation,
    temperature: temp,
    tint: tint,
    hue: hue,
    contrast: contrast,
    highlights: highlights,
    shadows: shadows,
    whites: whites,
    blacks: blacks,
  );
  applyEditAdjustments(working, adjustments);

  if (format == 'png') {
    final encoded = img.encodePng(working);
    return Uint8List.fromList(encoded);
  }

  final encoded = img.encodeJpg(working, quality: quality);
  return Uint8List.fromList(encoded);
}

Uint8List compressToMaxBytesIsolate(Map<String, dynamic> job) {
  final Uint8List bytes = job['bytes'] as Uint8List;
  final int maxBytes = job['maxBytes'] as int? ?? 0;
  final int minQuality = job['minQuality'] as int? ?? 40;
  if (maxBytes <= 0 || bytes.isEmpty) return bytes;

  final image = img.decodeImage(bytes);
  if (image == null) return bytes;

  img.Image working = image;
  int quality = 95;
  List<int> encoded = img.encodeJpg(working, quality: quality);

  while (encoded.length > maxBytes && quality > minQuality) {
    quality -= 5;
    encoded = img.encodeJpg(working, quality: quality);
  }

  // If still too large, downscale gradually.
  while (encoded.length > maxBytes &&
      working.width > 200 &&
      working.height > 200) {
    final nextW = (working.width * 0.9).round().clamp(1, working.width);
    final nextH = (working.height * 0.9).round().clamp(1, working.height);
    if (nextW == working.width && nextH == working.height) break;
    working = img.copyResize(working, width: nextW, height: nextH);
    encoded = img.encodeJpg(working, quality: quality);
  }

  return Uint8List.fromList(encoded);
}

class _PhotoEditorOverlayState extends State<PhotoEditorOverlay> {
  final GlobalKey<ExtendedImageEditorState> _editorKey =
      GlobalKey<ExtendedImageEditorState>();
  late final TextEditingController _commentController;

  bool _saving = false;
  String _savingText = 'Processing…';
  bool _compressOnSave = false;
  bool _compressing = false;
  int? _currentSizeBytes;
  int? _compressedPreviewBytes;

  VideoPlayerController? _videoController;
  Future<void>? _videoInit;
  double _trimStartFrac = 0.0;
  double _trimEndFrac = 1.0;
  double _videoPositionFrac = 0.0;
  double _videoVolume = 0.0;
  _VideoExportQuality _videoExportQuality = _VideoExportQuality.balanced;
  _VideoExportSize _videoExportSize = _VideoExportSize.original;
  _VideoExportFps _videoExportFps = _VideoExportFps.original;
  _VideoExportAudio _videoExportAudio = _VideoExportAudio.keep;
  VideoAdjustments _videoAdjustments = VideoAdjustments.neutral;
  double? _exportProgress;
  DateTime _lastVideoTick = DateTime.fromMillisecondsSinceEpoch(0);

  double _rotation = 0.0;
  bool _flipX = false;
  bool _flipY = false;
  double _exposure = 0.0;
  // Edit-panel values are Lightroom-style UI points: -100..+100 with zero
  // neutral. They are converted once by EditAdjustments.fromUi for all
  // preview/export/histogram paths.
  double _saturation = 0.0;
  double _temp = 0.0;
  double _tint = 0.0;
  double _hue = 0.0;
  double _contrast = 0.0;
  double _highlights = 0.0;
  double _shadows = 0.0;
  double _whites = 0.0;
  double _blacks = 0.0;
  Uint8List? _histogramSourceBytes;
  EditHistogram? _histogram;
  Timer? _histogramDebounce;
  int _histogramRequest = 0;
  ui.FragmentShader? _editPreviewShader;
  IosPhotoEditorTool? _iosTool;
  bool _iosChromeHidden = false;
  bool _showColorsHistogram = false;
  bool _adjustmentFrameScheduled = false;
  bool _didInitializeIosCropLayout = false;

  static const double _sidebarWidth = 336.0;
  static const double _wideLayoutBreakpoint = 760.0;
  static const double _bottomBarHeight = 72.0;

  void _toggleIosTool(IosPhotoEditorTool tool) {
    final enteringCrop =
        tool == IosPhotoEditorTool.crop && _iosTool != IosPhotoEditorTool.crop;
    setState(() {
      _iosTool = _iosTool == tool ? null : tool;
      if (_iosTool != IosPhotoEditorTool.colors) {
        _showColorsHistogram = false;
      }
    });
    if (enteringCrop && !_didInitializeIosCropLayout) {
      _didInitializeIosCropLayout = true;
      _recalculateIosCropAfterLayout();
    }
  }

  void _recalculateIosCropAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = _editorKey.currentState;
      if (state == null) return;
      final originalPadding = state.config.cropRectPadding;
      state.updateConfig(
        state.config.copyWith(
          cropRectPadding: EdgeInsets.fromLTRB(
            originalPadding.left,
            originalPadding.top,
            originalPadding.right,
            originalPadding.bottom + .5,
          ),
        ),
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editorKey.currentState == null) return;
        final current = _editorKey.currentState!;
        current.updateConfig(
          current.config.copyWith(cropRectPadding: originalPadding),
        );
      });
    });
  }

  void _toggleIosChrome() {
    setState(() => _iosChromeHidden = !_iosChromeHidden);
  }

  EditAdjustments get _currentAdjustments => EditAdjustments.fromUi(
        exposure: _exposure,
        saturation: _saturation,
        temperature: _temp,
        tint: _tint,
        hue: _hue,
        contrast: _contrast,
        highlights: _highlights,
        shadows: _shadows,
        whites: _whites,
        blacks: _blacks,
      );

  Future<void> _loadEditPreviewShader() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/edit_adjustments.frag',
      );
      if (!mounted) return;
      setState(() => _editPreviewShader = program.fragmentShader());
    } catch (error) {
      // Keep the unmodified bitmap visible if a runtime shader is unavailable.
      // Falling back to a ColorFilter matrix would reintroduce the gamma-space
      // Temperature mismatch that this preview path replaces.
      debugPrint('[EditPreviewShader] unavailable: $error');
    }
  }

  void _paintExactPreview(
    Canvas canvas,
    Rect destinationRect,
    ui.Image image,
    Paint paint,
  ) {
    final shader = _editPreviewShader;
    if (shader == null || destinationRect.isEmpty) return;
    final parameters = editPreviewShaderParameters(_currentAdjustments);
    final temperatureMatrix = parameters.temperatureMatrix;
    final tintMatrix = parameters.tintMatrix;
    shader
      ..setFloat(0, destinationRect.left)
      ..setFloat(1, destinationRect.top)
      ..setFloat(2, destinationRect.width)
      ..setFloat(3, destinationRect.height)
      ..setFloat(4, parameters.exposure)
      ..setFloat(5, temperatureMatrix[0])
      ..setFloat(6, temperatureMatrix[1])
      ..setFloat(7, temperatureMatrix[2])
      ..setFloat(8, temperatureMatrix[3])
      ..setFloat(9, temperatureMatrix[4])
      ..setFloat(10, temperatureMatrix[5])
      ..setFloat(11, temperatureMatrix[6])
      ..setFloat(12, temperatureMatrix[7])
      ..setFloat(13, temperatureMatrix[8])
      ..setFloat(14, parameters.saturation)
      ..setFloat(15, parameters.contrast)
      ..setFloat(16, parameters.highlights)
      ..setFloat(17, parameters.shadows)
      ..setFloat(18, parameters.whites)
      ..setFloat(19, parameters.blacks)
      ..setFloat(20, parameters.hueTurns)
      ..setFloat(21, parameters.tintSoftGamut)
      ..setFloat(22, parameters.temperatureBlueProtection)
      ..setFloat(23, parameters.temperatureSoftGamut)
      ..setFloat(24, tintMatrix[0])
      ..setFloat(25, tintMatrix[1])
      ..setFloat(26, tintMatrix[2])
      ..setFloat(27, tintMatrix[3])
      ..setFloat(28, tintMatrix[4])
      ..setFloat(29, tintMatrix[5])
      ..setFloat(30, tintMatrix[6])
      ..setFloat(31, tintMatrix[7])
      ..setFloat(32, tintMatrix[8])
      ..setImageSampler(0, image);

    paint
      ..colorFilter = null
      ..shader = shader
      ..color = Colors.white;
    canvas.drawRect(destinationRect, paint);
  }

  bool _editorPaintSavedCanvasState() {
    final action = _editorKey.currentState?.editAction;
    final layoutRect = action?.layoutRect;
    if (action == null || layoutRect == null) return false;
    return action.hasEditAction ||
        !layoutRect.containsRect(action.getImagePath().getBounds());
  }

  void _openPrevious() {
    if (_saving || widget.onOpenPrevious == null) return;
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onOpenPrevious?.call();
    });
  }

  void _openNext() {
    if (_saving || widget.onOpenNext == null) return;
    Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onOpenNext?.call();
    });
  }

  KeyEventResult _handleEditorKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _saving) return KeyEventResult.ignored;

    // Let text fields keep their native left/right cursor behavior. If a
    // field consumes the event, this handler is not reached; this guard also
    // covers platforms where the event bubbles to the root Focus.
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    final isEditingText = focusedContext?.widget is EditableText ||
        focusedContext?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (isEditingText) return KeyEventResult.ignored;

    final direction = editorNavigationDirectionForKey(event.logicalKey);
    switch (direction) {
      case EditorNavigationDirection.previous:
        if (!widget.hasPrevious) return KeyEventResult.ignored;
        _openPrevious();
        return KeyEventResult.handled;
      case EditorNavigationDirection.next:
        if (!widget.hasNext) return KeyEventResult.ignored;
        _openNext();
        return KeyEventResult.handled;
      case null:
        return KeyEventResult.ignored;
    }
  }

  Future<void> _deletePhoto() async {
    if (_saving || widget.onDelete == null) return;
    final confirmed = await ImagesHelpers.deleteImagesWithConfirmation(
      context,
      [widget.photo],
    );
    if (!confirmed || !mounted) return;
    final closeViewer = await widget.onDelete!.call();
    if (!mounted) return;
    final navigator = Navigator.of(context);
    navigator.pop();
    if (closeViewer) navigator.pop();
  }

  void _openSettings() {
    showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: 0.7),
      builder: (_) => const SettingsDialog(appVersion: null),
    );
  }

  @override
  void initState() {
    super.initState();
    _commentController =
        TextEditingController(text: widget.photo.comment ?? '');
    _loadCurrentSize();
    if (_isVideo) {
      _initVideoController();
    } else {
      _loadEditPreviewShader();
      _scheduleHistogram();
    }
  }

  @override
  void dispose() {
    _histogramDebounce?.cancel();
    _videoController?.dispose();
    _commentController.dispose();
    super.dispose();
  }

  void _scheduleHistogram() {
    if (_isVideo || (isAppleMobilePlatform && !_showColorsHistogram)) return;
    _histogramDebounce?.cancel();
    _histogramDebounce = Timer(const Duration(milliseconds: 320), () {
      _refreshHistogram();
    });
  }

  Future<void> _refreshHistogram() async {
    final request = ++_histogramRequest;
    try {
      final bytes = _histogramSourceBytes ??= await File(
        widget.photo.isStoredInApp
            ? PhotoPathHelper().getFullPath(widget.photo.fileName)
            : widget.photo.path,
      ).readAsBytes();
      final result = await compute(editHistogramIsolate, {
        'bytes': bytes,
        'adjustments': _currentAdjustments.toMap(),
      });
      if (!mounted || request != _histogramRequest) return;
      setState(() => _histogram = EditHistogram.fromMap(result));
    } catch (error) {
      debugPrint('[EditHistogram] unavailable: $error');
    }
  }

  void _setEditAdjustment(VoidCallback update) {
    update();
    if (!_adjustmentFrameScheduled) {
      _adjustmentFrameScheduled = true;
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        _adjustmentFrameScheduled = false;
        if (mounted) setState(() {});
      });
    }
    _scheduleHistogram();
  }

  bool get _isVideo => widget.photo.mediaType == 'video';

  Future<void> _loadCurrentSize() async {
    final String path = widget.photo.isStoredInApp
        ? PhotoPathHelper().getFullPath(widget.photo.fileName)
        : widget.photo.path;

    final file = File(path);
    if (await file.exists()) {
      if (!mounted) return;
      setState(() => _currentSizeBytes = file.lengthSync());
      debugPrint(
          '[EditSave] original file: $path size=${file.lengthSync()} bytes');
    } else {
      debugPrint('[EditSave] original file missing: $path');
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(2)} MB';
  }

  List<String> _availableMediaMetadata() {
    final metadata = <String>[];
    final sourceName = widget.photo.fileName.isNotEmpty
        ? widget.photo.fileName
        : widget.photo.path;
    final extension = p.extension(sourceName);
    if (extension.length > 1) {
      metadata.add(extension.substring(1).toUpperCase());
    }

    final date = widget.photo.dateAdded;
    metadata.add(
      'Added ${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}',
    );

    final width = widget.photo.videoWidth;
    final height = widget.photo.videoHeight;
    if (width != null && height != null && width > 0 && height > 0) {
      metadata.add('${width.round()} × ${height.round()}');
    } else if (!_isVideo) {
      final image = _editorKey.currentState?.image;
      if (image != null && image.width > 0 && image.height > 0) {
        metadata.add('${image.width} × ${image.height}');
      }
    }

    final duration = widget.photo.videoDuration?.trim();
    if (duration != null && duration.isNotEmpty) {
      metadata.add(duration);
    }
    return metadata;
  }

  Widget _buildMediaInfoPanel({
    bool includeCompression = false,
    bool includeComment = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        EditMediaInfo(
          fileName: widget.photo.fileName.isNotEmpty
              ? widget.photo.fileName
              : p.basename(widget.photo.path),
          sizeLabel: _currentSizeBytes == null
              ? null
              : _formatBytes(_currentSizeBytes!),
          compressedSizeLabel: _compressedPreviewBytes == null
              ? null
              : _formatBytes(_compressedPreviewBytes!),
          metadata: _availableMediaMetadata(),
        ),
        if (includeCompression &&
            _currentSizeBytes != null &&
            _currentSizeBytes! > 300 * 1024)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: Align(
              alignment: Alignment.centerRight,
              child: ElevatedButton(
                onPressed: _compressing ? null : _prepareCompression,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _compressOnSave
                      ? Colors.green.shade600
                      : context.appThemeColors.accent,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  textStyle: const TextStyle(fontSize: 12),
                ),
                child: Text(
                  _compressOnSave
                      ? 'Compressed'
                      : _compressing
                          ? 'Compressing...'
                          : 'Compress',
                ),
              ),
            ),
          ),
        if (includeComment)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: _buildCommentField(
              panelAltColor: context.appThemeColors.surfaceAlt,
              textColor: context.appThemeColors.text,
              subtleTextColor: context.appThemeColors.subtle,
              maxLines: 1,
              minLines: 1,
            ),
          ),
      ],
    );
  }

  Future<Uint8List> _compressBytesLikeUpload(
    Uint8List bytes, {
    int compressSizeKb = 300,
  }) async {
    debugPrint(
        '[EditSave] compressBytesLikeUpload: in=${bytes.length} bytes, target=${compressSizeKb}KB');
    final tempDir = await getTemporaryDirectory();
    final tempPath = p.join(
      tempDir.path,
      'refma_edit_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final tempFile = File(tempPath);
    try {
      await tempFile.writeAsBytes(bytes, flush: true);
      await compute(
        compressPhotoIsolate,
        {'filePath': tempFile.path, 'compressSizeKb': compressSizeKb},
      );
      final compressed = await tempFile.readAsBytes();
      debugPrint(
          '[EditSave] compressBytesLikeUpload: out=${compressed.length} bytes');
      return Uint8List.fromList(compressed);
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  Future<Uint8List> _getEditorBytesOrFile() async {
    final editorState = _editorKey.currentState;
    if (editorState != null) {
      final ui.Image? uiImage = editorState.image;
      if (uiImage != null) {
        final byteData = await uiImage.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData != null) {
          return byteData.buffer.asUint8List();
        }
      }
    }

    final String path = widget.photo.isStoredInApp
        ? PhotoPathHelper().getFullPath(widget.photo.fileName)
        : widget.photo.path;
    return File(path).readAsBytes();
  }

  Future<Uint8List> _ensureNotLargerThanOriginal(
    Uint8List bytes,
    int maxBytes,
  ) async {
    debugPrint(
        '[EditSave] ensureNotLargerThanOriginal: in=${bytes.length}, max=$maxBytes');
    if (maxBytes <= 0 || bytes.length <= maxBytes) return bytes;
    final compressed = await compute(
      compressToMaxBytesIsolate,
      {'bytes': bytes, 'maxBytes': maxBytes},
    );
    debugPrint(
        '[EditSave] ensureNotLargerThanOriginal: out=${compressed.length}');
    return compressed.length <= bytes.length ? compressed : bytes;
  }

  Future<Uint8List?> _cropWithNativeLibrary({
    required ExtendedImageEditorState state,
    required Rect cropRect,
    required bool needCrop,
    required double rotationDeg,
    required bool flipX,
    required bool flipY,
    required String format,
  }) async {
    debugPrint(
        '[EditSave] nativeCrop: needCrop=$needCrop rot=$rotationDeg flipX=$flipX flipY=$flipY rect=$cropRect');
    if (!needCrop && rotationDeg.abs() < 0.1 && !flipX && !flipY) {
      return null;
    }

    final ImageEditorOption option = ImageEditorOption();

    if (rotationDeg.abs() >= 0.1) {
      option.addOption(RotateOption(rotationDeg.round()));
    }

    if (flipX || flipY) {
      option.addOption(FlipOption(horizontal: flipX, vertical: flipY));
    }

    if (needCrop) {
      Rect rect = cropRect;
      final provider = state.widget.extendedImageState.imageProvider;
      if (provider is ExtendedResizeImage && state.image != null) {
        final ui.ImmutableBuffer buffer =
            await ui.ImmutableBuffer.fromUint8List(state.rawImageData);
        final ui.ImageDescriptor descriptor =
            await ui.ImageDescriptor.encoded(buffer);
        final double widthRatio = descriptor.width / state.image!.width;
        final double heightRatio = descriptor.height / state.image!.height;
        rect = Rect.fromLTRB(
          rect.left * widthRatio,
          rect.top * heightRatio,
          rect.right * widthRatio,
          rect.bottom * heightRatio,
        );
      }
      option.addOption(ClipOption.fromRect(rect));
    }

    if (format == 'png') {
      option.outputFormat = const OutputFormat.png(100);
    } else {
      option.outputFormat = const OutputFormat.jpeg(100);
    }

    final Uint8List? result = await ImageEditor.editImage(
      image: state.rawImageData,
      imageEditorOption: option,
    );
    debugPrint('[EditSave] nativeCrop: out=${result?.length ?? 0} bytes');
    return result;
  }

  Future<void> _prepareCompression() async {
    if (_compressing) return;
    setState(() => _compressing = true);

    try {
      final bytes = await _getEditorBytesOrFile();
      final compressed = await _compressBytesLikeUpload(bytes);
      if (!mounted) return;
      setState(() {
        _compressOnSave = true;
        _compressedPreviewBytes = compressed.length;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _compressOnSave = false;
        _compressedPreviewBytes = null;
      });
    } finally {
      if (mounted) setState(() => _compressing = false);
    }
  }

  String _resolveVideoPath(Photo p) {
    if (p.path.isNotEmpty && File(p.path).existsSync()) return p.path;
    final byFileName = PhotoPathHelper().getFullPath(p.fileName);
    if (File(byFileName).existsSync()) return byFileName;
    return p.path;
  }

  void _initVideoController() {
    final path = _resolveVideoPath(widget.photo);
    final file = File(path);
    if (!file.existsSync()) {
      return;
    }

    final controller = VideoPlayerController.file(file);
    _videoController = controller;
    _videoInit = controller.initialize().then((_) async {
      if (!mounted) return;
      // Desktop trim has an explicit end boundary and must stop there. Keep
      // the pre-existing looping behavior for the untouched mobile layout.
      await controller.setLooping(!isDesktopPlatform);
      await controller.setVolume(_videoVolume);
      await controller.play();
      _videoPositionFrac = 0.0;
      controller.addListener(_handleVideoTick);
      setState(() {});
    });
  }

  void _handleVideoTick() {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;
    final now = DateTime.now();
    if (now.difference(_lastVideoTick).inMilliseconds < 80) return;
    _lastVideoTick = now;

    final duration = c.value.duration;
    if (duration == Duration.zero) return;
    final pos = c.value.position;
    final frac = (pos.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);

    if (frac > _trimEndFrac) {
      c.pause();
      final endMs = (duration.inMilliseconds * _trimEndFrac).round();
      c.seekTo(Duration(milliseconds: endMs));
    }

    if (mounted) {
      setState(() {
        _videoPositionFrac = frac;
      });
    }
  }

  Future<void> _toggleVideoPlayback() async {
    final c = _videoController;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      final duration = c.value.duration;
      final start = Duration(
        milliseconds: (duration.inMilliseconds * _trimStartFrac).round(),
      );
      final end = Duration(
        milliseconds: (duration.inMilliseconds * _trimEndFrac).round(),
      );
      if (c.value.position < start || c.value.position >= end) {
        await c.seekTo(start);
      }
      await c.play();
    }
    if (mounted) setState(() {});
  }

  Future<void> _trimVideoToNewFile() async {
    final c = _videoController;
    if (_saving || c == null || !c.value.isInitialized) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.maybeOf(context);
    final photoBloc = context.read<PhotoBloc>();

    final duration = c.value.duration;
    final startMs = (duration.inMilliseconds * _trimStartFrac).round();
    final endMs = (duration.inMilliseconds * _trimEndFrac).round();
    if (endMs <= startMs + 200) {
      messenger?.showSnackBar(
        const SnackBar(content: Text('Trim range is too small')),
      );
      return;
    }

    setState(() {
      _saving = true;
      _savingText = 'Cutting video…';
    });

    final inputPath = _resolveVideoPath(widget.photo);
    final appDir = await getApplicationDocumentsDirectory();
    final photosDir = Directory(p.join(appDir.path, 'photos'));
    if (!await photosDir.exists()) {
      await photosDir.create(recursive: true);
    }

    final id = const Uuid().v4();
    final sourceName = widget.photo.fileName.isNotEmpty
        ? widget.photo.fileName
        : p.basename(inputPath);
    final newFileName = mediaFileNameWithSuffix(
      sourceName,
      'trim_${id.replaceAll('-', '').substring(0, 12)}',
    );
    final outPath = p.join(photosDir.path, newFileName);

    final startSec = (startMs / 1000).toStringAsFixed(3);
    final endSec = (endMs / 1000).toStringAsFixed(3);
    final cmd =
        '-ss $startSec -to $endSec -i "$inputPath" -c copy -avoid_negative_ts 1 "$outPath"';

    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (!ReturnCode.isSuccess(rc)) {
      if (mounted) {
        setState(() => _saving = false);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Trim failed')),
        );
      }
      return;
    }

    final outFile = File(outPath);
    if (!await outFile.exists() || await outFile.length() == 0) {
      if (mounted) {
        setState(() => _saving = false);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Trim failed')),
        );
      }
      return;
    }

    final now = DateTime.now();
    final newPhoto = widget.photo.copyWith(
      id: id,
      fileName: newFileName,
      path: outPath,
      mediaType: 'video',
      dateAdded: now,
      isStoredInApp: true,
      comment: _commentController.text.trim(),
      videoPreview: null,
      videoDuration: null,
      videoWidth: null,
      videoHeight: null,
    );

    final thumb = await generateVideoThumbnail(newPhoto);
    if (thumb != null) {
      newPhoto.videoPreview = thumb['videoPreview'] as String?;
      newPhoto.videoDuration = thumb['videoDuration'] as String?;
      newPhoto.videoWidth = (thumb['videoWidth'] as num?)?.toDouble();
      newPhoto.videoHeight = (thumb['videoHeight'] as num?)?.toDouble();
    }

    if (mounted) {
      widget.onAddNewPhoto?.call(newPhoto);
      photoBloc.add(AddPhoto(newPhoto));
    }

    if (mounted) {
      setState(() {
        _saving = false;
        _exportProgress = null;
      });
      navigator?.pop();
    }
  }

  Future<void> _exportVideoToNewFile() async {
    final c = _videoController;
    if (_saving || c == null || !c.value.isInitialized) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.maybeOf(context);
    final photoBloc = context.read<PhotoBloc>();

    setState(() {
      _saving = true;
      _savingText = 'Exporting video…';
      _exportProgress = 0.0;
    });
    String? incompleteOutputPath;
    var succeeded = false;
    try {
      await c.pause();
      final inputPath = _resolveVideoPath(widget.photo);
      final appDir = await getApplicationDocumentsDirectory();
      final photosDir = Directory(p.join(appDir.path, 'photos'));
      if (!await photosDir.exists()) {
        await photosDir.create(recursive: true);
      }

      final id = const Uuid().v4();
      final sourceName = widget.photo.fileName.isNotEmpty
          ? widget.photo.fileName
          : p.basename(inputPath);
      final newFileName = mediaFileNameWithSuffix(
        '${p.basenameWithoutExtension(sourceName)}.mp4',
        'export_${id.replaceAll('-', '').substring(0, 12)}',
      );
      final outPath = p.join(photosDir.path, newFileName);
      incompleteOutputPath = outPath;
      final timing = resolveVideoExportTiming(
        sourceDuration: c.value.duration,
        trimStartFraction: _trimStartFrac,
        trimEndFraction: _trimEndFrac,
      );
      final args = videoExportInputArguments(
        inputPath: inputPath,
        timing: timing,
      );

      String? scaleFilter;
      if (_videoExportSize != _VideoExportSize.original) {
        final maxW = switch (_videoExportSize) {
          _VideoExportSize.p1080 => 1920,
          _VideoExportSize.p720 => 1280,
          _VideoExportSize.p480 => 854,
          _ => 0,
        };
        if (maxW > 0) {
          scaleFilter =
              'scale=$maxW:-2:force_original_aspect_ratio=decrease:force_divisible_by=2';
        }
      }
      String? fpsFilter;
      if (_videoExportFps != _VideoExportFps.original) {
        final fps = _videoExportFps == _VideoExportFps.fps30 ? 30 : 24;
        fpsFilter = 'fps=$fps';
      }
      args.addAll(
        buildVideoFilterArguments(
          adjustments: _videoAdjustments,
          scaleFilter: scaleFilter,
          fpsFilter: fpsFilter,
        ),
      );

      final crf = switch (_videoExportQuality) {
        _VideoExportQuality.balanced => 23,
        _VideoExportQuality.small => 27,
        _VideoExportQuality.tiny => 31,
      };
      args.addAll(['-c:v', 'libx264', '-preset', 'medium', '-crf', '$crf']);
      if (_videoExportAudio == _VideoExportAudio.mute) {
        args.add('-an');
      } else {
        args.addAll(['-c:a', 'aac', '-b:a', '128k']);
      }
      args.addAll(['-movflags', '+faststart', '-y', outPath]);

      debugPrint('[VideoExport][FFmpeg] ${ffmpegCommandFromArguments(args)}');
      final completed = Completer<FFmpegSession>();
      final session = await FFmpegKit.executeWithArgumentsAsync(
        args,
        (session) {
          if (!completed.isCompleted) completed.complete(session);
        },
        null,
        (statistics) {
          if (!mounted) return;
          final progress = videoExportProgressFraction(
            processedMs: statistics.getTime(),
            outputDurationMs: timing.durationMs,
          );
          setState(() => _exportProgress = progress);
        },
      );
      final completedSession = await waitForVideoExportSession(
        session: session,
        callbackCompletion: completed.future,
      );
      final rc = await completedSession.getReturnCode();
      if (!ReturnCode.isSuccess(rc)) {
        final logs = await completedSession.getAllLogsAsString(1000);
        throw StateError('FFmpeg failed (rc=$rc): ${logs ?? ''}');
      }

      final outFile = File(outPath);
      if (!await outFile.exists() || await outFile.length() == 0) {
        throw StateError('FFmpeg produced an empty output file');
      }
      // From here the rendered media is valid and must survive optional
      // thumbnail/metadata failures or timeouts.
      incompleteOutputPath = null;

      if (mounted) {
        setState(() {
          _savingText = 'Finishing video…';
          _exportProgress = null;
        });
      }
      final now = DateTime.now();
      final newPhoto = widget.photo.copyWith(
        id: id,
        fileName: newFileName,
        path: outPath,
        mediaType: 'video',
        dateAdded: now,
        isStoredInApp: true,
        comment: _commentController.text.trim(),
        videoPreview: null,
        videoDuration: null,
        videoWidth: null,
        videoHeight: null,
      );

      final thumb = await generateVideoThumbnail(newPhoto).timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          debugPrint('[VideoExport] Thumbnail metadata timed out');
          return null;
        },
      );
      if (thumb != null) {
        newPhoto.videoPreview = thumb['videoPreview'] as String?;
        newPhoto.videoDuration = thumb['videoDuration'] as String?;
        newPhoto.videoWidth = (thumb['videoWidth'] as num?)?.toDouble();
        newPhoto.videoHeight = (thumb['videoHeight'] as num?)?.toDouble();
      }

      if (!mounted) return;
      widget.onAddNewPhoto?.call(newPhoto);
      photoBloc.add(AddPhoto(newPhoto));
      succeeded = true;
    } catch (error, stackTrace) {
      debugPrint('[VideoExport] Failed: $error\n$stackTrace');
      if (mounted) {
        messenger?.showSnackBar(
          const SnackBar(content: Text('Export failed')),
        );
      }
    } finally {
      if (incompleteOutputPath != null) {
        final incompleteFile = File(incompleteOutputPath);
        try {
          if (await incompleteFile.exists()) await incompleteFile.delete();
        } catch (error) {
          debugPrint('[VideoExport] Failed to remove partial output: $error');
        }
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _exportProgress = null;
        });
      }
    }
    if (succeeded && mounted) navigator?.pop();
  }

  Future<void> _save(bool overwrite) async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.maybeOf(context);

    setState(() {
      _saving = true;
      _savingText = overwrite ? 'Saving changes…' : 'Creating new photo…';
    });

    try {
      debugPrint('[EditSave] start overwrite=$overwrite');
      final editorState = _editorKey.currentState;
      if (editorState == null) {
        if (!mounted) return;
        setState(() => _saving = false);
        return;
      }

      final ui.Image? uiImage = editorState.image;
      final Rect? cropRect = editorState.getCropRect() ??
          (uiImage == null
              ? null
              : Rect.fromLTWH(
                  0,
                  0,
                  uiImage.width.toDouble(),
                  uiImage.height.toDouble(),
                ));
      if (cropRect == null) {
        throw StateError('The image is still loading. Please try again.');
      }

      final String path = widget.photo.isStoredInApp
          ? PhotoPathHelper().getFullPath(widget.photo.fileName)
          : widget.photo.path;
      final int originalFileSize =
          File(path).existsSync() ? File(path).lengthSync() : 0;
      final String ext = p.extension(path).toLowerCase();
      final String format = ext == '.png' ? 'png' : 'jpg';
      debugPrint(
          '[EditSave] file=$path ext=$ext format=$format originalSize=$originalFileSize');

      // Всегда используем исходный файл, чтобы не терять качество и избежать
      // артефактов от рендеринга preview-изображения.
      final Uint8List originBytes = await File(path).readAsBytes();
      debugPrint('[EditSave] originBytes=${originBytes.length}');

      final editAction = editorState.editAction;
      final bool needCrop = editAction?.needCrop ?? false;
      if (uiImage != null) {
        debugPrint('[EditSave] uiImageSize=${uiImage.width}x${uiImage.height}');
      }
      final bool noTransform = _rotation == 0.0 &&
          !_flipX &&
          !_flipY &&
          _exposure == 0.0 &&
          _saturation == 0.0 &&
          _contrast == 0.0 &&
          _temp == 0.0 &&
          _tint == 0.0 &&
          _hue == 0.0 &&
          _highlights == 0.0 &&
          _shadows == 0.0 &&
          _whites == 0.0 &&
          _blacks == 0.0 &&
          !_compressOnSave;
      debugPrint(
          '[EditSave] noTransform=$noTransform needCrop=$needCrop compressOnSave=$_compressOnSave');

      final bool noCrop = uiImage != null
          ? (cropRect.left <= 0.5 &&
              cropRect.top <= 0.5 &&
              (cropRect.width - uiImage.width).abs() <= 1.0 &&
              (cropRect.height - uiImage.height).abs() <= 1.0)
          : false;
      debugPrint('[EditSave] cropRect=$cropRect noCrop=$noCrop');

      if (noTransform && noCrop) {
        debugPrint('[EditSave] fast path: save original bytes');
        await widget.onSave(
          originBytes,
          overwrite,
          _commentController.text.trim(),
        );
        if (!mounted) return;
        if (overwrite) {
          setState(() {
            _saving = false;
            _compressedPreviewBytes = null;
            _compressOnSave = false;
          });
          await _loadCurrentSize();
          if (!mounted) return;
          messenger?.showSnackBar(
            const SnackBar(content: Text('Changes saved')),
          );
        } else {
          navigator?.pop();
        }
        return;
      }

      final int x = cropRect.left.round();
      final int y = cropRect.top.round();
      final int w = cropRect.width.round();
      final int h = cropRect.height.round();

      final Map<String, dynamic> job = <String, dynamic>{
        'bytes': originBytes,
        'x': x,
        'y': y,
        'w': w,
        'h': h,
        'quality': 100,
        'format': format,
        'rotationDeg': _rotation * 180 / math.pi,
        'flipX': _flipX,
        'flipY': _flipY,
        'exposure': _exposure,
        'saturation': _saturation,
        'temp': _temp,
        'tint': _tint,
        'hue': _hue,
        'contrast': _contrast,
        'highlights': _highlights,
        'shadows': _shadows,
        'whites': _whites,
        'blacks': _blacks,
      };
      debugPrint(
          '[EditSave] job=bytes:${originBytes.length} x:$x y:$y w:$w h:$h '
          'quality:100 format:$format rotationDeg:${_rotation * 180 / math.pi} '
          'flipX:$_flipX flipY:$_flipY exposure:$_exposure '
          'saturation:$_saturation temp:$_temp tint:$_tint hue:$_hue '
          'contrast:$_contrast highlights:$_highlights shadows:$_shadows '
          'whites:$_whites blacks:$_blacks');

      final bool hasColorAdjustments = _exposure != 0.0 ||
          _saturation != 0.0 ||
          _contrast != 0.0 ||
          _temp != 0.0 ||
          _tint != 0.0 ||
          _hue != 0.0 ||
          _highlights != 0.0 ||
          _shadows != 0.0 ||
          _whites != 0.0 ||
          _blacks != 0.0;
      debugPrint('[EditSave] hasColorAdjustments=$hasColorAdjustments');

      Uint8List outBytes;
      if (!hasColorAdjustments) {
        final Uint8List? nativeCropped = await _cropWithNativeLibrary(
          state: editorState,
          cropRect: cropRect,
          needCrop: needCrop,
          rotationDeg: _rotation * 180 / math.pi,
          flipX: _flipX,
          flipY: _flipY,
          format: format,
        );
        if (nativeCropped != null && nativeCropped.isNotEmpty) {
          outBytes = nativeCropped;
          debugPrint('[EditSave] using nativeCrop bytes=${outBytes.length}');
        } else {
          outBytes = await compute(cropEncodeJpgIsolate, job);
          debugPrint('[EditSave] using image crop bytes=${outBytes.length}');
        }
      } else {
        outBytes = await compute(cropEncodeJpgIsolate, job);
        debugPrint('[EditSave] using image crop bytes=${outBytes.length}');
      }

      if (outBytes.isEmpty) {
        if (!mounted) return;
        setState(() => _saving = false);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Failed to decode image')),
        );
        return;
      }

      if (_compressOnSave) {
        outBytes = await _compressBytesLikeUpload(outBytes);
        debugPrint('[EditSave] after compressOnSave bytes=${outBytes.length}');
      }

      if (originalFileSize > 0 && format != 'png') {
        outBytes = await _ensureNotLargerThanOriginal(
          outBytes,
          originalFileSize,
        );
        debugPrint('[EditSave] after sizeCap bytes=${outBytes.length}');
      }

      await widget.onSave(outBytes, overwrite, _commentController.text.trim());
      debugPrint('[EditSave] done bytes=${outBytes.length}');

      if (!mounted) return;
      if (overwrite) {
        setState(() {
          _saving = false;
          _compressedPreviewBytes = null;
          _compressOnSave = false;
        });
        await _loadCurrentSize();
        if (!mounted) return;
        messenger?.showSnackBar(
          const SnackBar(content: Text('Changes saved')),
        );
      } else {
        navigator?.pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger?.showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  Widget _buildEditorPanels({
    bool bottomLayout = false,
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
    required Color accentColor,
    required ColorScheme colorScheme,
  }) {
    if (_isVideo) {
      if (!bottomLayout) {
        return _buildDesktopVideoEditorPanels(
          panelAltColor: panelAltColor,
          textColor: textColor,
          subtleTextColor: subtleTextColor,
        );
      }

      // Keep the existing compact/mobile video editor isolated from the
      // desktop-only filmstrip and inspector composition.
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 4),
            child: Text(
              'Histogram unavailable for video preview',
              textAlign: TextAlign.center,
              style: TextStyle(color: subtleTextColor, fontSize: 11),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: VideoControls(
              startFrac: _trimStartFrac,
              endFrac: _trimEndFrac,
              positionFrac: _videoPositionFrac,
              onSeekFrac: (value) async {
                final c = _videoController;
                if (c == null || !c.value.isInitialized) return;
                final duration = c.value.duration;
                final ms = (duration.inMilliseconds * value).round();
                await c.seekTo(Duration(milliseconds: ms));
              },
              onChangeRange: (range) {
                final start = range.start.clamp(0.0, 1.0);
                final end = range.end.clamp(0.0, 1.0);
                if (end <= start) return;
                setState(() {
                  _trimStartFrac = start;
                  _trimEndFrac = end;
                });
              },
              volume: _videoVolume,
              speed: 1.0,
              showLoopRange: true,
              showVolume: true,
              showSpeed: false,
              totalDuration: _videoController?.value.duration,
              onChangeVolume: (v) {
                final c = _videoController;
                setState(() => _videoVolume = v);
                c?.setVolume(_videoVolume);
              },
            ),
          ),
          if (bottomLayout)
            _buildVideoInfoRow()
          else
            _buildMediaInfoPanel(includeComment: false),
          _buildLegacyVideoExportSettingsPanel(),
          if (!bottomLayout)
            _buildCommentAndDesktopActions(
              panelAltColor: panelAltColor,
              textColor: textColor,
              subtleTextColor: subtleTextColor,
            ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
          child: PhotoAdjustmentsPanel(
            onRotateLeft: () => setState(() => _rotation -= math.pi / 2),
            onRotateRight: () => setState(() => _rotation += math.pi / 2),
            onFlipX: () => setState(() => _flipX = !_flipX),
            onFlipY: () => setState(() => _flipY = !_flipY),
            onSendBackward: null,
            onBringForward: null,
            useExposureControl: true,
            showOpacity: false,
            histogram: _histogram,
            brightness: 1.0,
            exposure: _exposure,
            saturation: _saturation,
            temp: _temp,
            tint: _tint,
            hue: _hue,
            contrast: _contrast,
            opacity: 1.0,
            highlights: _highlights,
            shadows: _shadows,
            whites: _whites,
            blacks: _blacks,
            onBrightnessChanged: (_) {},
            onExposureChanged: (v) => _setEditAdjustment(() => _exposure = v),
            onSaturationChanged: (v) =>
                _setEditAdjustment(() => _saturation = v),
            onTempChanged: (v) => _setEditAdjustment(() => _temp = v),
            onTintChanged: (v) => _setEditAdjustment(() => _tint = v),
            onHueChanged: (v) => _setEditAdjustment(() => _hue = v),
            onContrastChanged: (v) => _setEditAdjustment(() => _contrast = v),
            onHighlightsChanged: (v) =>
                _setEditAdjustment(() => _highlights = v),
            onShadowsChanged: (v) => _setEditAdjustment(() => _shadows = v),
            onWhitesChanged: (v) => _setEditAdjustment(() => _whites = v),
            onBlacksChanged: (v) => _setEditAdjustment(() => _blacks = v),
            onReset: () {
              _setEditAdjustment(() {
                _exposure = 0.0;
                _saturation = 0.0;
                _temp = 0.0;
                _tint = 0.0;
                _hue = 0.0;
                _contrast = 0.0;
                _highlights = 0.0;
                _shadows = 0.0;
                _whites = 0.0;
                _blacks = 0.0;
              });
            },
            onOpacityChanged: (_) {},
            vertical: !bottomLayout,
            compactHorizontal: bottomLayout,
          ),
        ),
        if (!bottomLayout) _buildMediaInfoPanel(includeCompression: true),
      ],
    );
  }

  Widget _buildDesktopVideoEditorPanels({
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
  }) {
    return Column(
      key: const ValueKey('desktop-video-sidebar-sections'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildVideoSidebarSection(
          title: 'Trim',
          child: _buildDesktopVideoFilmstrip(),
        ),
        _buildVideoSidebarSection(
          title: 'Adjust',
          trailing: TextButton(
            onPressed: _videoAdjustments.isNeutral ||
                    !(_videoController?.value.isInitialized ?? false)
                ? null
                : () => setState(
                      () => _videoAdjustments = _videoAdjustments.reset(),
                    ),
            style: TextButton.styleFrom(
              minimumSize: const Size(44, 28),
              padding: const EdgeInsets.symmetric(horizontal: 7),
              foregroundColor: context.appThemeColors.text,
              overlayColor: context.appThemeColors.text.withValues(alpha: 0.08),
              disabledForegroundColor:
                  context.appThemeColors.subtle.withValues(alpha: 0.46),
              textStyle: const TextStyle(fontSize: 10.5),
            ),
            child: const Text('Reset'),
          ),
          child: IgnorePointer(
            ignoring: !(_videoController?.value.isInitialized ?? false),
            child: Opacity(
              opacity:
                  (_videoController?.value.isInitialized ?? false) ? 1 : 0.46,
              child: _buildDesktopVideoAdjustments(),
            ),
          ),
        ),
        _buildVideoSidebarSection(
          title: 'Export',
          trailing: _buildVideoExportEstimate(),
          child: IgnorePointer(
            ignoring: !(_videoController?.value.isInitialized ?? false),
            child: Opacity(
              opacity:
                  (_videoController?.value.isInitialized ?? false) ? 1 : 0.46,
              child: _buildDesktopVideoExportSettings(),
            ),
          ),
        ),
        _buildMediaInfoPanel(includeComment: false),
        Divider(height: 1, thickness: 1, color: context.appThemeColors.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: _buildCommentField(
            panelAltColor: panelAltColor,
            textColor: textColor,
            subtleTextColor: subtleTextColor,
            maxLines: 1,
            minLines: 1,
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopVideoFilmstrip() {
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) {
      return SizedBox(
        key: const ValueKey('desktop-video-filmstrip-pending'),
        height: 68,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.appThemeColors.surfaceAlt,
            borderRadius: BorderRadius.circular(5),
          ),
        ),
      );
    }

    final duration = controller.value.duration;
    final durationMs = duration.inMilliseconds;
    Duration atFraction(double fraction) => Duration(
          milliseconds: (durationMs * fraction.clamp(0.0, 1.0)).round(),
        );

    return VideoFilmstripTimeline(
      key: const ValueKey('desktop-video-filmstrip'),
      videoPath: _resolveVideoPath(widget.photo),
      duration: duration,
      position: controller.value.position,
      trimStart: atFraction(_trimStartFrac),
      trimEnd: atFraction(_trimEndFrac),
      onSeek: (position) {
        unawaited(controller.seekTo(position));
      },
      onRangeDragStart: () {
        unawaited(controller.pause());
      },
      onRangeChanged: (range) {
        final nextStart =
            durationMs <= 0 ? 0.0 : range.start.inMilliseconds / durationMs;
        final nextEnd =
            durationMs <= 0 ? 1.0 : range.end.inMilliseconds / durationMs;
        final position = controller.value.position;
        final clampedPosition = position < range.start
            ? range.start
            : position > range.end
                ? range.end
                : position;
        setState(() {
          _trimStartFrac = nextStart.clamp(0.0, 1.0);
          _trimEndFrac = nextEnd.clamp(0.0, 1.0);
        });
        if (clampedPosition != position) {
          unawaited(controller.seekTo(clampedPosition));
        }
      },
    );
  }

  Widget _buildDesktopVideoAdjustments() {
    final value = _videoAdjustments;
    String points(double number) =>
        '${number >= 0 ? '+' : ''}${number.round()}';

    return Column(
      key: const ValueKey('desktop-video-adjustments'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        MiniSlider(
          dense: true,
          label: 'Exposure',
          value: value.exposure,
          min: VideoAdjustments.exposureMin,
          max: VideoAdjustments.exposureMax,
          divisions: 1000,
          centerValue: 0,
          format: (number) =>
              '${number >= 0 ? '+' : ''}${number.toStringAsFixed(2)}',
          onChanged: (number) => setState(
            () => _videoAdjustments =
                _videoAdjustments.copyWith(exposure: number),
          ),
        ),
        MiniSlider(
          dense: true,
          label: 'Contrast',
          value: value.contrast,
          min: VideoAdjustments.uiPointMin,
          max: VideoAdjustments.uiPointMax,
          divisions: 200,
          centerValue: 0,
          format: points,
          onChanged: (number) => setState(
            () => _videoAdjustments =
                _videoAdjustments.copyWith(contrast: number),
          ),
        ),
        MiniSlider(
          dense: true,
          label: 'Highlights',
          value: value.highlights,
          min: VideoAdjustments.uiPointMin,
          max: VideoAdjustments.uiPointMax,
          divisions: 200,
          centerValue: 0,
          format: points,
          onChanged: (number) => setState(
            () => _videoAdjustments =
                _videoAdjustments.copyWith(highlights: number),
          ),
        ),
        MiniSlider(
          dense: true,
          label: 'Shadows',
          value: value.shadows,
          min: VideoAdjustments.uiPointMin,
          max: VideoAdjustments.uiPointMax,
          divisions: 200,
          centerValue: 0,
          format: points,
          onChanged: (number) => setState(
            () =>
                _videoAdjustments = _videoAdjustments.copyWith(shadows: number),
          ),
        ),
        MiniSlider(
          dense: true,
          label: 'Saturation',
          value: value.saturation,
          min: VideoAdjustments.uiPointMin,
          max: VideoAdjustments.uiPointMax,
          divisions: 200,
          centerValue: 0,
          trackGradient: const [
            Color(0xFF71767B),
            Color(0xFF9A9A94),
            Color(0xFFB76D5F),
          ],
          format: points,
          onChanged: (number) => setState(
            () => _videoAdjustments =
                _videoAdjustments.copyWith(saturation: number),
          ),
        ),
        MiniSlider(
          dense: true,
          label: 'Temperature',
          value: value.temperature,
          min: VideoAdjustments.uiPointMin,
          max: VideoAdjustments.uiPointMax,
          divisions: 200,
          centerValue: 0,
          trackGradient: const [
            Color(0xFF66809B),
            Color(0xFF989894),
            Color(0xFFB28D55),
          ],
          format: points,
          onChanged: (number) => setState(
            () => _videoAdjustments =
                _videoAdjustments.copyWith(temperature: number),
          ),
        ),
        if (!value.isNeutral) ...[
          const SizedBox(height: 2),
          Text(
            'Save as new file renders adjustments. Cut video trims only.',
            style: TextStyle(
              color: context.appThemeColors.subtle,
              fontSize: 10,
              height: 1.25,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildVideoSidebarSection({
    required String title,
    required Widget child,
    Widget? trailing,
  }) {
    final appColors = context.appThemeColors;
    return Column(
      key: ValueKey('desktop-video-section-${title.toLowerCase()}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, thickness: 1, color: appColors.border),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
          child: Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  color: appColors.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (trailing != null) ...[
                const Spacer(),
                Flexible(child: trailing),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: child,
        ),
      ],
    );
  }

  Widget _buildCommentAndDesktopActions({
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: _buildCommentField(
        panelAltColor: panelAltColor,
        textColor: textColor,
        subtleTextColor: subtleTextColor,
        maxLines: 1,
        minLines: 1,
      ),
    );
  }

  Widget _buildCommentField({
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
    required int maxLines,
    required int minLines,
  }) {
    final isMobile = isMobilePlatform;
    return TextField(
      controller: _commentController,
      maxLines: maxLines,
      minLines: minLines,
      keyboardType: isMobile ? TextInputType.text : TextInputType.multiline,
      textInputAction:
          isMobile ? TextInputAction.done : TextInputAction.newline,
      onSubmitted: (_) => FocusManager.instance.primaryFocus?.unfocus(),
      onEditingComplete: () => FocusManager.instance.primaryFocus?.unfocus(),
      style: TextStyle(color: textColor),
      decoration: InputDecoration(
        hintText: 'Comment',
        hintStyle: TextStyle(color: subtleTextColor),
        filled: true,
        fillColor: panelAltColor,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }

  Widget _buildActionButtons() {
    final buttons = _buildSaveButtons();
    if (_isVideo) {
      return LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 260) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                buttons[0],
                const SizedBox(height: 8),
                buttons[1],
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: buttons[0]),
              const SizedBox(width: 12),
              Expanded(child: buttons[1]),
            ],
          );
        },
      );
    }
    return Row(
      children: [
        Expanded(child: buttons[0]),
        const SizedBox(width: 12),
        Expanded(child: buttons[1]),
      ],
    );
  }

  List<Widget> _buildSaveButtons() {
    final appColors = context.appThemeColors;
    final primaryStyle = ElevatedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    );
    final videoPrimaryStyle = ElevatedButton.styleFrom(
      backgroundColor: Colors.white.withValues(alpha: 0.94),
      foregroundColor: Colors.black.withValues(alpha: 0.9),
      disabledBackgroundColor: Colors.white.withValues(alpha: 0.28),
      disabledForegroundColor: Colors.black.withValues(alpha: 0.46),
      elevation: 0,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    );
    final secondaryStyle = OutlinedButton.styleFrom(
      backgroundColor: appColors.surface.withValues(alpha: 0.92),
      foregroundColor: appColors.text,
      side: BorderSide(color: appColors.border),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    );
    final useDesktopVideoStyle = isDesktopPlatform &&
        MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;

    final buttons = _isVideo
        ? <Widget>[
            OutlinedButton(
              onPressed:
                  _saving || !(_videoController?.value.isInitialized ?? false)
                      ? null
                      : _trimVideoToNewFile,
              style: secondaryStyle,
              child: const Text('Cut video'),
            ),
            ElevatedButton(
              onPressed:
                  _saving || !(_videoController?.value.isInitialized ?? false)
                      ? null
                      : _exportVideoToNewFile,
              style: useDesktopVideoStyle ? videoPrimaryStyle : primaryStyle,
              child: const Text('Save as new file'),
            ),
          ]
        : <Widget>[
            OutlinedButton(
              onPressed: _saving ? null : () => _save(false),
              style: secondaryStyle,
              child: const Text('Save as new file'),
            ),
            ElevatedButton(
              onPressed: _saving ? null : () => _save(true),
              style: primaryStyle,
              child: const Text('Overwrite'),
            ),
          ];

    return buttons;
  }

  Widget _buildMetadataActionControls() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AddTagWidget(photo: widget.photo),
        AddToFolderWidget(
          photos: [widget.photo],
          onFolderAdded: () {
            if (mounted) setState(() {});
          },
        ),
        IconButton(
          tooltip: 'Delete image',
          onPressed: _saving || widget.onDelete == null ? null : _deletePhoto,
          icon: const Icon(Iconsax.trash, color: Colors.red),
        ),
      ],
    );
  }

  Widget _buildIosPhotoToolbar({
    required Color panelColor,
  }) {
    return Material(
      color: panelColor,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 70,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            children: [
              _IosEditorToolButton(
                key: const ValueKey('ios-editor-colors'),
                icon: Icons.tune_rounded,
                label: 'Colors',
                selected: _iosTool == IosPhotoEditorTool.colors,
                onTap: () => _toggleIosTool(IosPhotoEditorTool.colors),
              ),
              _IosEditorToolButton(
                key: const ValueKey('ios-editor-crop'),
                icon: Icons.crop_rotate_rounded,
                label: 'Crop',
                selected: _iosTool == IosPhotoEditorTool.crop,
                onTap: () => _toggleIosTool(IosPhotoEditorTool.crop),
              ),
              _IosEditorToolButton(
                key: const ValueKey('ios-editor-metadata'),
                icon: Icons.tune_outlined,
                label: 'Details',
                selected: _iosTool == IosPhotoEditorTool.metadata,
                onTap: () => _toggleIosTool(IosPhotoEditorTool.metadata),
              ),
              const SizedBox(width: 6),
              _IosEditorToolButton(
                key: const ValueKey('ios-editor-save-as'),
                icon: Icons.add_photo_alternate_outlined,
                label: 'Save as',
                selected: false,
                onTap: _saving ? null : () => _save(false),
              ),
              _IosEditorToolButton(
                key: const ValueKey('ios-editor-overwrite'),
                icon: Icons.save_outlined,
                label: 'Overwrite',
                selected: false,
                onTap: _saving ? null : () => _save(true),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIosFloatingPanel({
    required Color panelColor,
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
  }) {
    final tool = _iosTool;
    if (tool == null || tool == IosPhotoEditorTool.crop) {
      return const SizedBox.shrink();
    }

    final Widget content;
    final double maxHeight;
    switch (tool) {
      case IosPhotoEditorTool.colors:
        maxHeight = 282;
        content = PhotoAdjustmentsPanel(
          onRotateLeft: () {},
          onRotateRight: () {},
          onFlipX: () {},
          useExposureControl: true,
          showOpacity: false,
          showTransforms: false,
          showHistogram: false,
          transparentBackground: true,
          denseSliders: true,
          extraActions: [
            IconButton(
              key: const ValueKey('ios-colors-histogram-toggle'),
              tooltip: 'Histogram',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() => _showColorsHistogram = !_showColorsHistogram);
                if (_showColorsHistogram) _scheduleHistogram();
              },
              icon: Icon(
                Icons.show_chart_rounded,
                color:
                    _showColorsHistogram ? context.appThemeColors.accent : null,
              ),
            ),
          ],
          brightness: 1,
          exposure: _exposure,
          saturation: _saturation,
          temp: _temp,
          tint: _tint,
          hue: _hue,
          contrast: _contrast,
          opacity: 1,
          highlights: _highlights,
          shadows: _shadows,
          whites: _whites,
          blacks: _blacks,
          onBrightnessChanged: (_) {},
          onExposureChanged: (v) => _setEditAdjustment(() => _exposure = v),
          onSaturationChanged: (v) => _setEditAdjustment(() => _saturation = v),
          onTempChanged: (v) => _setEditAdjustment(() => _temp = v),
          onTintChanged: (v) => _setEditAdjustment(() => _tint = v),
          onHueChanged: (v) => _setEditAdjustment(() => _hue = v),
          onContrastChanged: (v) => _setEditAdjustment(() => _contrast = v),
          onHighlightsChanged: (v) => _setEditAdjustment(() => _highlights = v),
          onShadowsChanged: (v) => _setEditAdjustment(() => _shadows = v),
          onWhitesChanged: (v) => _setEditAdjustment(() => _whites = v),
          onBlacksChanged: (v) => _setEditAdjustment(() => _blacks = v),
          onOpacityChanged: (_) {},
          onReset: () => _setEditAdjustment(() {
            _exposure = 0;
            _saturation = 0;
            _temp = 0;
            _tint = 0;
            _hue = 0;
            _contrast = 0;
            _highlights = 0;
            _shadows = 0;
            _whites = 0;
            _blacks = 0;
          }),
          vertical: true,
        );
      case IosPhotoEditorTool.metadata:
        maxHeight = 330;
        content = Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCommentField(
                panelAltColor: panelAltColor,
                textColor: textColor,
                subtleTextColor: subtleTextColor,
                maxLines: 3,
                minLines: 1,
              ),
              const SizedBox(height: 8),
              _buildMediaInfoPanel(
                  includeCompression: true, includeComment: false),
              SizedBox(
                height: 36,
                child: PhotoTagsViewWidget(photo: widget.photo),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: _buildMetadataActionControls(),
              ),
            ],
          ),
        );
      case IosPhotoEditorTool.crop:
        return const SizedBox.shrink();
    }

    return Positioned(
      left: 12,
      right: 12,
      bottom: 12,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Material(
              color: panelColor.withValues(alpha: 0.82),
              elevation: 12,
              child: SingleChildScrollView(child: content),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIosCropControls(Color panelColor) {
    if (_iosTool != IosPhotoEditorTool.crop) return const SizedBox.shrink();
    return Positioned(
      left: 12,
      right: 12,
      bottom: 12,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Material(
            color: panelColor.withValues(alpha: 0.84),
            elevation: 12,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    tooltip: 'Rotate left',
                    onPressed: () => setState(() => _rotation -= math.pi / 2),
                    icon: const Icon(Icons.rotate_left_rounded),
                  ),
                  IconButton(
                    tooltip: 'Rotate right',
                    onPressed: () => setState(() => _rotation += math.pi / 2),
                    icon: const Icon(Icons.rotate_right_rounded),
                  ),
                  IconButton(
                    tooltip: 'Flip horizontal',
                    onPressed: () => setState(() => _flipX = !_flipX),
                    icon: const Icon(Icons.flip_rounded),
                  ),
                  IconButton(
                    tooltip: 'Flip vertical',
                    onPressed: () => setState(() => _flipY = !_flipY),
                    icon: const Icon(Icons.flip_camera_android_rounded),
                  ),
                  TextButton(
                    onPressed: () => _toggleIosTool(IosPhotoEditorTool.crop),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIosHistogram(Color panelColor) {
    if (_iosTool != IosPhotoEditorTool.colors || !_showColorsHistogram) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: 16,
      width: MediaQuery.sizeOf(context).width * 2 / 3,
      top: 12,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Material(
            key: const ValueKey('ios-editor-histogram-overlay'),
            color: panelColor.withValues(alpha: 0.68),
            elevation: 8,
            child: _histogram == null
                ? const SizedBox(
                    height: 92,
                    child: Center(
                      child: SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : EditHistogramView(histogram: _histogram!, compact: true),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomActionBar({
    required Color panelColor,
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
    required Color accentColor,
    required ColorScheme colorScheme,
  }) {
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: _bottomBarHeight),
        child: IgnorePointer(
          ignoring: _saving,
          child: Opacity(
            opacity: _saving ? 0.6 : 1.0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, panelColor],
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final commentWidth = math.max(
                    180.0,
                    constraints.maxWidth - 560.0,
                  );
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: commentWidth,
                          height: 40,
                          child: _buildCommentField(
                            panelAltColor: panelAltColor,
                            textColor: textColor,
                            subtleTextColor: subtleTextColor,
                            maxLines: 1,
                            minLines: 1,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (!_isVideo && _currentSizeBytes != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Size: ${_formatBytes(_currentSizeBytes!)}'
                                '${_compressedPreviewBytes == null ? '' : ' → ${_formatBytes(_compressedPreviewBytes!)}'}',
                                style: TextStyle(
                                  color: subtleTextColor,
                                  fontSize: 12,
                                ),
                              ),
                              if (_currentSizeBytes! > 300 * 1024) ...[
                                const SizedBox(width: 8),
                                ElevatedButton(
                                  onPressed:
                                      _compressing ? null : _prepareCompression,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _compressOnSave
                                        ? Colors.green.shade600
                                        : accentColor,
                                    foregroundColor: colorScheme.onPrimary,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    textStyle: const TextStyle(fontSize: 12),
                                  ),
                                  child: Text(
                                    _compressOnSave
                                        ? 'Compressed'
                                        : _compressing
                                            ? 'Compressing...'
                                            : 'Compress',
                                  ),
                                ),
                              ],
                            ],
                          ),
                        if (!_isVideo && _currentSizeBytes != null)
                          const SizedBox(width: 8),
                        SizedBox(
                          width: 140,
                          height: 32,
                          child: PhotoTagsViewWidget(photo: widget.photo),
                        ),
                        _buildMetadataActionControls(),
                        ..._buildSaveButtons(),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSidebarActionBar(Color panelColor) {
    return Material(
      color: panelColor,
      child: SafeArea(
        top: false,
        child: IgnorePointer(
          ignoring: _saving,
          child: Opacity(
            opacity: _saving ? 0.6 : 1.0,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_isVideo)
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: context.appThemeColors.border,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Actions',
                        style: TextStyle(
                          color: context.appThemeColors.subtle,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.7,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 32,
                        child: PhotoTagsViewWidget(photo: widget.photo),
                      ),
                      Center(child: _buildMetadataActionControls()),
                      const SizedBox(height: 4),
                      _buildActionButtons(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRightSidebar({
    required Color panelColor,
    required Color panelAltColor,
    required Color textColor,
    required Color subtleTextColor,
    required Color accentColor,
    required ColorScheme colorScheme,
  }) {
    return Material(
      color: panelColor,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: context.appThemeColors.border),
          ),
        ),
        child: SafeArea(
          left: false,
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'Controls',
                    style: TextStyle(
                      color: subtleTextColor,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.7,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                _buildEditorPanels(
                  panelAltColor: panelAltColor,
                  textColor: textColor,
                  subtleTextColor: subtleTextColor,
                  accentColor: accentColor,
                  colorScheme: colorScheme,
                ),
                _buildSidebarActionBar(panelColor),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String path = widget.photo.isStoredInApp
        ? PhotoPathHelper().getFullPath(widget.photo.fileName)
        : widget.photo.path;
    final bool isMacOSDesktop = isDesktopPlatform;
    final theme = Theme.of(context);
    final appColors = context.appThemeColors;
    final colorScheme = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;
    final isDesktopVideoLayout = _isVideo &&
        isDesktopPlatform &&
        MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;
    final editorBackground = isDesktopVideoLayout
        ? Colors.black
        : _isVideo
            ? appColors.surface
            : appColors.canvas;
    final panelColor =
        appColors.surface.withValues(alpha: isDark ? 0.94 : 0.98);
    final panelAltColor =
        appColors.surfaceAlt.withValues(alpha: isDark ? 0.78 : 0.92);
    final textColor = appColors.text;
    final subtleTextColor = appColors.subtle;
    final accentColor = appColors.accent;
    final useIosPhotoLayout = useIosPhotoEditorLayout(
      isIos: isAppleMobilePlatform,
      isVideo: _isVideo,
    );
    final useBottomLayout = !isDesktopPlatform ||
        MediaQuery.sizeOf(context).width < _wideLayoutBreakpoint;

    return Focus(
      autofocus: true,
      onKeyEvent: _handleEditorKeyEvent,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: editorBackground,
        appBar: useIosPhotoLayout && _iosChromeHidden
            ? null
            : isMacOSDesktop
                ? MacosTopBar(
                    onToggleSidebar: () {},
                    onOpenNewWindow: () {},
                    onBack: () => Navigator.of(context).pop(),
                    onForward: () {},
                    canGoBack: true,
                    canGoForward: false,
                    onUpload: () => Navigator.push(
                      context,
                      PageRouteBuilder(
                        pageBuilder: (_, __, ___) => const UploadScreen(),
                        transitionsBuilder: (_, __, ___, child) => child,
                      ),
                    ),
                    onAllPhotos: () =>
                        Navigator.pushNamed(context, '/all_photos'),
                    onCollages: () =>
                        Navigator.pushNamed(context, '/my_collages'),
                    onConcepts: () => Navigator.pushNamed(context, '/concepts'),
                    onTags: () => Navigator.pushNamed(context, '/all_tags'),
                    onSettings: _openSettings,
                    title: 'EDIT',
                    rightAfterSettings: IconButton(
                      tooltip: 'Close editor',
                      onPressed:
                          _saving ? null : () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: MacosPalette.subtle(context),
                      ),
                      splashRadius: 16,
                      visualDensity: VisualDensity.compact,
                    ),
                    centerActions: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Text(
                        widget.photo.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: MacosPalette.subtle(context),
                        ),
                      ),
                    ),
                  )
                : AppBar(
                    title: const Text('EDIT'),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed:
                            _saving ? null : () => Navigator.of(context).pop(),
                      )
                    ],
                  ),
        bottomNavigationBar: useIosPhotoLayout && _iosChromeHidden
            ? null
            : useIosPhotoLayout
                ? _buildIosPhotoToolbar(
                    panelColor: panelColor,
                  )
                : useBottomLayout
                    ? AnimatedPadding(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        padding: EdgeInsets.only(
                          bottom: isMacOSDesktop
                              ? 0.0
                              : MediaQuery.viewInsetsOf(context).bottom,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildEditorPanels(
                              bottomLayout: true,
                              panelAltColor: panelAltColor,
                              textColor: textColor,
                              subtleTextColor: subtleTextColor,
                              accentColor: accentColor,
                              colorScheme: colorScheme,
                            ),
                            _buildBottomActionBar(
                              panelColor: panelColor,
                              panelAltColor: panelAltColor,
                              textColor: textColor,
                              subtleTextColor: subtleTextColor,
                              accentColor: accentColor,
                              colorScheme: colorScheme,
                            ),
                          ],
                        ),
                      )
                    : null,
        body: LayoutBuilder(
          builder: (context, _) {
            final showSidebar = !useBottomLayout;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                FocusManager.instance.primaryFocus?.unfocus();
                if (useIosPhotoLayout) _toggleIosChrome();
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              bottom: useIosPhotoLayout &&
                                      !_iosChromeHidden &&
                                      _iosTool == IosPhotoEditorTool.crop
                                  ? 82
                                  : 0,
                              child: _isVideo
                                  ? _buildVideoEditor()
                                  : Transform(
                                      alignment: Alignment.center,
                                      transform: Matrix4.identity()
                                        ..rotateZ(_rotation)
                                        ..scaleByDouble(
                                          _flipX ? -1.0 : 1.0,
                                          _flipY ? -1.0 : 1.0,
                                          1.0,
                                          1.0,
                                        ),
                                      child: ExtendedImage.file(
                                        File(path),
                                        fit: BoxFit.contain,
                                        // The editor paints the crop layer as a
                                        // sibling of its image. Applying a
                                        // ColorFiltered parent here would also
                                        // tint the mask, grid, and handles.
                                        // extended_image 10 forwards this hook
                                        // to the bitmap paint only.
                                        beforePaintImage: (
                                          canvas,
                                          destinationRect,
                                          image,
                                          paint,
                                        ) {
                                          if (_editPreviewShader == null) {
                                            return false;
                                          }
                                          _paintExactPreview(
                                            canvas,
                                            destinationRect,
                                            image,
                                            paint,
                                          );
                                          // extended_image saves before this
                                          // callback for crop/rotate states.
                                          // A handled callback returns before
                                          // its normal restore, so balance the
                                          // same documented state here.
                                          if (_editorPaintSavedCanvasState()) {
                                            canvas.restore();
                                          }
                                          return true;
                                        },
                                        mode: ExtendedImageMode.editor,
                                        cacheRawData: true,
                                        filterQuality: FilterQuality.high,
                                        extendedImageEditorKey: _editorKey,
                                        initEditorConfigHandler: (_) =>
                                            EditorConfig(
                                          maxScale: 5.0,
                                          speed: 1.0,
                                          animationDuration:
                                              const Duration(milliseconds: 200),
                                          cropRectPadding:
                                              const EdgeInsets.fromLTRB(
                                            20,
                                            20,
                                            20,
                                            20,
                                          ),
                                          hitTestSize: useIosPhotoLayout &&
                                                  (_iosChromeHidden ||
                                                      _iosTool !=
                                                          IosPhotoEditorTool
                                                              .crop)
                                              ? 0
                                              : 20,
                                          cornerSize: useIosPhotoLayout &&
                                                  (_iosChromeHidden ||
                                                      _iosTool !=
                                                          IosPhotoEditorTool
                                                              .crop)
                                              ? Size.zero
                                              : const Size(30, 5),
                                          cornerColor: textColor,
                                          lineColor: subtleTextColor,
                                          initCropRectType:
                                              InitCropRectType.imageRect,
                                          cropLayerPainter: useIosPhotoLayout &&
                                                  (_iosChromeHidden ||
                                                      _iosTool !=
                                                          IosPhotoEditorTool
                                                              .crop)
                                              ? const _HiddenCropLayerPainter()
                                              : const EditorCropLayerPainter(),
                                        ),
                                      ),
                                    ),
                            ),
                            if (widget.hasPrevious &&
                                (!useIosPhotoLayout || !_iosChromeHidden))
                              Positioned(
                                left: 12,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  child: _EditorNavButton(
                                    icon: Icons.arrow_back_ios_new_rounded,
                                    onTap: _openPrevious,
                                  ),
                                ),
                              ),
                            if (widget.hasNext &&
                                (!useIosPhotoLayout || !_iosChromeHidden))
                              Positioned(
                                right: 12,
                                top: 0,
                                bottom: 0,
                                child: Center(
                                  child: _EditorNavButton(
                                    icon: Icons.arrow_forward_ios_rounded,
                                    onTap: _openNext,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (showSidebar)
                        ResizableEditSidebar(
                          maximumWidth: _sidebarWidth,
                          child: _buildRightSidebar(
                            panelColor: panelColor,
                            panelAltColor: panelAltColor,
                            textColor: textColor,
                            subtleTextColor: subtleTextColor,
                            accentColor: accentColor,
                            colorScheme: colorScheme,
                          ),
                        ),
                    ],
                  ),
                  if (useIosPhotoLayout && !_iosChromeHidden) ...[
                    _buildIosHistogram(panelColor),
                    _buildIosFloatingPanel(
                      panelColor: panelColor,
                      panelAltColor: panelAltColor,
                      textColor: textColor,
                      subtleTextColor: subtleTextColor,
                    ),
                    _buildIosCropControls(panelColor),
                  ],
                  if (_saving) ...[
                    Positioned.fill(
                      child: AbsorbPointer(
                        absorbing: true,
                        child: Container(
                          color: appColors.overlay
                              .withValues(alpha: isDark ? 0.62 : 0.38),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Center(
                        child: Container(
                          width: 260,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: panelColor,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: appColors.border),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 28,
                                height: 28,
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                  color:
                                      isDesktopVideoLayout ? textColor : null,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _savingText,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 14,
                                  height: 1.2,
                                ),
                              ),
                              if (_exportProgress != null) ...[
                                const SizedBox(height: 6),
                                Text(
                                  '${(_exportProgress! * 100).toStringAsFixed(0)}%',
                                  style: TextStyle(
                                    color: subtleTextColor,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildVideoEditor() {
    if (_videoInit == null) {
      return Center(
        child: Text(
          'Video unavailable',
          style: TextStyle(color: context.appThemeColors.subtle),
        ),
      );
    }

    return FutureBuilder<void>(
      future: _videoInit,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Center(
            child: CircularProgressIndicator(
              color: isDesktopPlatform &&
                      MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint
                  ? context.appThemeColors.text
                  : null,
            ),
          );
        }
        final controller = _videoController;
        if (controller == null || !controller.value.isInitialized) {
          return Center(
            child: Text(
              'Failed to load video',
              style: TextStyle(color: context.appThemeColors.subtle),
            ),
          );
        }

        final playbackSurface = ColoredBox(
          color: Colors.black,
          child: Semantics(
            button: true,
            label: controller.value.isPlaying ? 'Pause video' : 'Play video',
            child: GestureDetector(
              key: const ValueKey('video-canvas-playback-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: _toggleVideoPlayback,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned.fill(
                    child: _videoAdjustments.isNeutral
                        ? VideoPlayer(controller)
                        : ColorFiltered(
                            colorFilter: _videoAdjustments.previewColorFilter,
                            child: VideoPlayer(controller),
                          ),
                  ),
                  if (!controller.value.isPlaying)
                    DecoratedBox(
                      key: const ValueKey('video-canvas-play-affordance'),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.46),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      child: const SizedBox.square(
                        dimension: 64,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 38,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
        final useDesktopCanvas = isDesktopPlatform &&
            MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;
        if (!useDesktopCanvas) {
          return Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.appThemeColors.surfaceAlt,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: context.appThemeColors.border),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: AspectRatio(
                  aspectRatio: controller.value.aspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: playbackSurface,
                  ),
                ),
              ),
            ),
          );
        }

        return Center(
          child: AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: playbackSurface,
          ),
        );
      },
    );
  }

  Widget _buildVideoExportEstimate() {
    final estimate = _estimateVideoExportSizeBytes();
    if (estimate == null) return const SizedBox.shrink();
    return Text(
      'Est. ${_formatBytes(estimate)}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: context.appThemeColors.subtle,
        fontSize: 10.5,
        fontWeight: FontWeight.w500,
      ),
    );
  }

  Widget _buildDesktopVideoExportSettings() {
    return Column(
      key: const ValueKey('desktop-video-export-controls'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _VideoExportSettingRow<_VideoExportQuality>(
          label: 'Quality',
          value: _videoExportQuality,
          options: const [
            _VideoSegmentOption(_VideoExportQuality.balanced, 'Balanced'),
            _VideoSegmentOption(_VideoExportQuality.small, 'Small'),
            _VideoSegmentOption(_VideoExportQuality.tiny, 'Tiny'),
          ],
          onChanged: (value) => setState(() => _videoExportQuality = value),
        ),
        const SizedBox(height: 8),
        _VideoExportSettingRow<_VideoExportSize>(
          label: 'Resolution',
          value: _videoExportSize,
          options: const [
            _VideoSegmentOption(_VideoExportSize.original, 'Original'),
            _VideoSegmentOption(_VideoExportSize.p1080, '1080p'),
            _VideoSegmentOption(_VideoExportSize.p720, '720p'),
            _VideoSegmentOption(_VideoExportSize.p480, '480p'),
          ],
          onChanged: (value) => setState(() => _videoExportSize = value),
        ),
        const SizedBox(height: 8),
        _VideoExportSettingRow<_VideoExportFps>(
          label: 'Frame rate',
          value: _videoExportFps,
          options: const [
            _VideoSegmentOption(_VideoExportFps.original, 'Keep'),
            _VideoSegmentOption(_VideoExportFps.fps30, '30'),
            _VideoSegmentOption(_VideoExportFps.fps24, '24'),
          ],
          onChanged: (value) => setState(() => _videoExportFps = value),
        ),
        const SizedBox(height: 8),
        _VideoExportSettingRow<_VideoExportAudio>(
          label: 'Audio',
          value: _videoExportAudio,
          options: const [
            _VideoSegmentOption(_VideoExportAudio.keep, 'Keep'),
            _VideoSegmentOption(_VideoExportAudio.mute, 'Mute'),
          ],
          onChanged: (value) => setState(() => _videoExportAudio = value),
        ),
      ],
    );
  }

  Widget _buildLegacyVideoExportSettingsPanel() {
    final est = _estimateVideoExportSizeBytes();
    final appColors = context.appThemeColors;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: appColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: appColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Export settings',
                style: TextStyle(
                  color: appColors.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (est != null)
                Text(
                  'Est. ${_formatBytes(est)}',
                  style: TextStyle(
                    color: appColors.subtle,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildChoiceChip<_VideoExportQuality>(
                label: 'Balanced',
                value: _VideoExportQuality.balanced,
                groupValue: _videoExportQuality,
                onSelected: (v) => setState(() => _videoExportQuality = v),
              ),
              _buildChoiceChip<_VideoExportQuality>(
                label: 'Small',
                value: _VideoExportQuality.small,
                groupValue: _videoExportQuality,
                onSelected: (v) => setState(() => _videoExportQuality = v),
              ),
              _buildChoiceChip<_VideoExportQuality>(
                label: 'Tiny',
                value: _VideoExportQuality.tiny,
                groupValue: _videoExportQuality,
                onSelected: (v) => setState(() => _videoExportQuality = v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildChoiceChip<_VideoExportSize>(
                label: 'Original',
                value: _VideoExportSize.original,
                groupValue: _videoExportSize,
                onSelected: (v) => setState(() => _videoExportSize = v),
              ),
              _buildChoiceChip<_VideoExportSize>(
                label: '1080p',
                value: _VideoExportSize.p1080,
                groupValue: _videoExportSize,
                onSelected: (v) => setState(() => _videoExportSize = v),
              ),
              _buildChoiceChip<_VideoExportSize>(
                label: '720p',
                value: _VideoExportSize.p720,
                groupValue: _videoExportSize,
                onSelected: (v) => setState(() => _videoExportSize = v),
              ),
              _buildChoiceChip<_VideoExportSize>(
                label: '480p',
                value: _VideoExportSize.p480,
                groupValue: _videoExportSize,
                onSelected: (v) => setState(() => _videoExportSize = v),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _buildChoiceChip<_VideoExportFps>(
                label: 'FPS: Keep',
                value: _VideoExportFps.original,
                groupValue: _videoExportFps,
                onSelected: (v) => setState(() => _videoExportFps = v),
              ),
              _buildChoiceChip<_VideoExportFps>(
                label: 'FPS: 30',
                value: _VideoExportFps.fps30,
                groupValue: _videoExportFps,
                onSelected: (v) => setState(() => _videoExportFps = v),
              ),
              _buildChoiceChip<_VideoExportFps>(
                label: 'FPS: 24',
                value: _VideoExportFps.fps24,
                groupValue: _videoExportFps,
                onSelected: (v) => setState(() => _videoExportFps = v),
              ),
              _buildChoiceChip<_VideoExportAudio>(
                label: 'Audio: Keep',
                value: _VideoExportAudio.keep,
                groupValue: _videoExportAudio,
                onSelected: (v) => setState(() => _videoExportAudio = v),
              ),
              _buildChoiceChip<_VideoExportAudio>(
                label: 'Audio: Mute',
                value: _VideoExportAudio.mute,
                groupValue: _videoExportAudio,
                onSelected: (v) => setState(() => _videoExportAudio = v),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVideoInfoRow() {
    final appColors = context.appThemeColors;
    final sizeBytes = _currentSizeBytes;
    final duration = _videoController?.value.duration;
    String? durationLabel;
    if (duration != null && duration != Duration.zero) {
      durationLabel = formatDuration(duration);
    } else if (widget.photo.videoDuration != null &&
        widget.photo.videoDuration!.isNotEmpty) {
      durationLabel = widget.photo.videoDuration;
    }

    if (sizeBytes == null && durationLabel == null) {
      return const SizedBox.shrink();
    }

    final parts = <String>[];
    if (sizeBytes != null) {
      parts.add('Size: ${_formatBytes(sizeBytes)}');
    }
    if (durationLabel != null) {
      parts.add('Duration: $durationLabel');
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          parts.join(' • '),
          style: TextStyle(
            color: appColors.subtle,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  int? _estimateVideoExportSizeBytes() {
    final duration = _videoController?.value.duration;
    int? durationMs;
    if (duration != null && duration != Duration.zero) {
      durationMs = duration.inMilliseconds;
    } else if (widget.photo.videoDuration != null) {
      final parts = widget.photo.videoDuration!.split(':');
      if (parts.length == 2) {
        final m = int.tryParse(parts[0]) ?? 0;
        final s = int.tryParse(parts[1]) ?? 0;
        durationMs = (m * 60 + s) * 1000;
      }
    }
    if (durationMs == null || durationMs <= 0) return null;

    final baseKbps = switch (_videoExportQuality) {
      _VideoExportQuality.balanced => 4000,
      _VideoExportQuality.small => 2000,
      _VideoExportQuality.tiny => 1000,
    };
    final sizeFactor = switch (_videoExportSize) {
      _VideoExportSize.original => 1.0,
      _VideoExportSize.p1080 => 0.9,
      _VideoExportSize.p720 => 0.55,
      _VideoExportSize.p480 => 0.25,
    };
    final fpsFactor = switch (_videoExportFps) {
      _VideoExportFps.original => 1.0,
      _VideoExportFps.fps30 => 0.85,
      _VideoExportFps.fps24 => 0.7,
    };
    final audioKbps = _videoExportAudio == _VideoExportAudio.keep ? 128 : 0;
    final totalKbps = (baseKbps * sizeFactor * fpsFactor) + audioKbps;
    final bytes = (totalKbps * 1000 / 8) * (durationMs / 1000);
    return bytes.round();
  }

  Widget _buildChoiceChip<T>({
    required String label,
    required T value,
    required T groupValue,
    required ValueChanged<T> onSelected,
  }) {
    final selected = value == groupValue;
    final appColors = context.appThemeColors;
    final theme = Theme.of(context);
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onSelected(value),
      selectedColor: appColors.accent.withValues(alpha: 0.18),
      backgroundColor: appColors.surfaceAlt,
      side: BorderSide(
        color: selected ? appColors.accent : appColors.border,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
      ),
      labelStyle: TextStyle(
        color: selected ? appColors.text : appColors.subtle,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
      iconTheme: IconThemeData(
        color: selected ? appColors.text : appColors.subtle,
      ),
      checkmarkColor: theme.colorScheme.primary,
      visualDensity: const VisualDensity(horizontal: -2, vertical: -2),
    );
  }
}

class _EditorNavButton extends StatelessWidget {
  const _EditorNavButton({
    required this.icon,
    required this.onTap,
  });

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final appColors = context.appThemeColors;
    return Material(
      color: appColors.surface.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(
            icon,
            size: 16,
            color: appColors.subtle,
          ),
        ),
      ),
    );
  }
}

class _IosEditorToolButton extends StatelessWidget {
  const _IosEditorToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final activeColor = colors.accent;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            constraints: const BoxConstraints(minWidth: 66),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: selected
                  ? activeColor.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 22,
                  color: selected ? activeColor : colors.subtle,
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: selected ? colors.text : colors.subtle,
                    fontSize: 10,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HiddenCropLayerPainter extends EditorCropLayerPainter {
  const _HiddenCropLayerPainter();

  @override
  void paint(
    Canvas canvas,
    Size size,
    ExtendedImageCropLayerPainter painter,
    Rect rect,
  ) {}
}

class _VideoSegmentOption<T> {
  const _VideoSegmentOption(this.value, this.label);

  final T value;
  final String label;
}

class _VideoExportSettingRow<T> extends StatelessWidget {
  const _VideoExportSettingRow({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<_VideoSegmentOption<T>> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final appColors = context.appThemeColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: appColors.subtle,
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Container(
          key: ValueKey('video-export-segments-${label.toLowerCase()}'),
          height: 30,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: appColors.surfaceAlt,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: appColors.border),
          ),
          child: Row(
            children: [
              for (final option in options)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: option.value == value,
                    label: '$label: ${option.label}',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      overlayColor: WidgetStatePropertyAll(
                        appColors.text.withValues(alpha: 0.08),
                      ),
                      onTap: () => onChanged(option.value),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: option.value == value
                              ? Colors.white.withValues(alpha: 0.92)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          softWrap: false,
                          style: TextStyle(
                            color: option.value == value
                                ? Colors.black.withValues(alpha: 0.88)
                                : appColors.subtle,
                            fontSize: 10.5,
                            fontWeight: option.value == value
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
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

enum _VideoExportQuality { balanced, small, tiny }

enum _VideoExportSize { original, p1080, p720, p480 }

enum _VideoExportFps { original, fps30, fps24 }

enum _VideoExportAudio { keep, mute }
