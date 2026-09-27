import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:extended_image/extended_image.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_adjustments_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/edit_sidebar_components.dart';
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
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

enum EditorNavigationDirection { previous, next }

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

  static const double _sidebarWidth = 336.0;
  static const double _wideLayoutBreakpoint = 760.0;
  static const double _bottomBarHeight = 72.0;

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
    if (_isVideo) return;
    _histogramDebounce?.cancel();
    _histogramDebounce = Timer(const Duration(milliseconds: 120), () {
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
    setState(update);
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
      if (!mounted) return;
      setState(() => _compressing = false);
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
      await controller.setLooping(true);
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

    final duration = c.value.duration;
    final startMs = (duration.inMilliseconds * _trimStartFrac).round();
    final endMs = (duration.inMilliseconds * _trimEndFrac).round();

    final args = <String>[];
    if (endMs > startMs + 200 && (_trimStartFrac > 0.0 || _trimEndFrac < 1.0)) {
      args.addAll(['-ss', (startMs / 1000).toStringAsFixed(3)]);
      args.addAll(['-to', (endMs / 1000).toStringAsFixed(3)]);
    }
    args.addAll(['-i', inputPath]);

    final filters = <String>[];
    if (_videoExportSize != _VideoExportSize.original) {
      final maxW = switch (_videoExportSize) {
        _VideoExportSize.p1080 => 1920,
        _VideoExportSize.p720 => 1280,
        _VideoExportSize.p480 => 854,
        _ => 0,
      };
      if (maxW > 0) {
        filters.add(
          'scale=$maxW:-2:force_original_aspect_ratio=decrease:force_divisible_by=2',
        );
      }
    }
    if (_videoExportFps != _VideoExportFps.original) {
      final fps = _videoExportFps == _VideoExportFps.fps30 ? 30 : 24;
      filters.add('fps=$fps');
    }
    if (filters.isNotEmpty) {
      args.addAll(['-vf', filters.join(',')]);
    }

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

    args.addAll(['-movflags', '+faststart', outPath]);

    final cmd = args.map((a) => a.contains(' ') ? '"$a"' : a).join(' ');
    final durationMs = c.value.duration.inMilliseconds;
    final completer = Completer<ReturnCode?>();
    await FFmpegKit.executeAsync(
      cmd,
      (session) async {
        final rc = await session.getReturnCode();
        if (!completer.isCompleted) {
          completer.complete(rc);
        }
      },
      null,
      (stats) {
        if (!mounted) return;
        final timeMs = stats.getTime();
        if (durationMs <= 0) return;
        final p = (timeMs / durationMs).clamp(0.0, 1.0);
        setState(() => _exportProgress = p);
      },
    );
    final rc = await completer.future;
    if (!ReturnCode.isSuccess(rc)) {
      if (mounted) {
        setState(() => _saving = false);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Export failed')),
        );
      }
      return;
    }

    final outFile = File(outPath);
    if (!await outFile.exists() || await outFile.length() == 0) {
      if (mounted) {
        setState(() => _saving = false);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Export failed')),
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

      final Rect? cropRect = editorState.getCropRect();
      if (cropRect == null) {
        if (!mounted) return;
        setState(() => _saving = false);
        return;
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

      final ui.Image? uiImage = editorState.image;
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
          _buildVideoExportSettingsPanel(),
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
    final secondaryStyle = OutlinedButton.styleFrom(
      backgroundColor: appColors.surface.withValues(alpha: 0.92),
      foregroundColor: appColors.text,
      side: BorderSide(color: appColors.border),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    );

    final buttons = _isVideo
        ? <Widget>[
            OutlinedButton(
              onPressed: _saving ? null : _trimVideoToNewFile,
              style: secondaryStyle,
              child: const Text('Cut video'),
            ),
            ElevatedButton(
              onPressed: _saving ? null : _exportVideoToNewFile,
              style: primaryStyle,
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
            child: Padding(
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
    final editorBackground = _isVideo ? appColors.surface : appColors.canvas;
    final panelColor =
        appColors.surface.withValues(alpha: isDark ? 0.94 : 0.98);
    final panelAltColor =
        appColors.surfaceAlt.withValues(alpha: isDark ? 0.78 : 0.92);
    final textColor = appColors.text;
    final subtleTextColor = appColors.subtle;
    final accentColor = appColors.accent;
    final useBottomLayout = !isDesktopPlatform ||
        MediaQuery.sizeOf(context).width < _wideLayoutBreakpoint;

    return Focus(
      autofocus: true,
      onKeyEvent: _handleEditorKeyEvent,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: editorBackground,
        appBar: isMacOSDesktop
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
                onAllPhotos: () => Navigator.pushNamed(context, '/all_photos'),
                onCollages: () => Navigator.pushNamed(context, '/my_collages'),
                onTags: () => Navigator.pushNamed(context, '/all_tags'),
                onSettings: _openSettings,
                title: 'EDIT',
                rightAfterSettings: IconButton(
                  tooltip: 'Close editor',
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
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
        bottomNavigationBar: useBottomLayout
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
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: _isVideo
                                  ? _buildVideoEditor()
                                  : Transform(
                                      alignment: Alignment.center,
                                      transform: Matrix4.identity()
                                        ..rotateZ(_rotation)
                                        ..scale(_flipX ? -1.0 : 1.0,
                                            _flipY ? -1.0 : 1.0),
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
                                          hitTestSize: 20,
                                          cornerColor: textColor,
                                          lineColor: subtleTextColor,
                                          initCropRectType:
                                              InitCropRectType.imageRect,
                                          cropLayerPainter:
                                              const EditorCropLayerPainter(),
                                        ),
                                      ),
                                    ),
                            ),
                            if (widget.hasPrevious)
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
                            if (widget.hasNext)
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
                              const SizedBox(
                                width: 28,
                                height: 28,
                                child:
                                    CircularProgressIndicator(strokeWidth: 3),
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
          return const Center(child: CircularProgressIndicator());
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
                  child: ColoredBox(
                    color: Colors.black,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleVideoPlayback,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          VideoPlayer(controller),
                          if (!controller.value.isPlaying)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.42),
                                shape: BoxShape.circle,
                              ),
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 40,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildVideoExportSettingsPanel() {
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

enum _VideoExportQuality { balanced, small, tiny }

enum _VideoExportSize { original, p1080, p720, p480 }

enum _VideoExportFps { original, fps30, fps24 }

enum _VideoExportAudio { keep, mute }
