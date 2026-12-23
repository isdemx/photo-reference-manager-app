import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:image_size_getter/file_input.dart';
import 'package:image_size_getter/image_size_getter.dart' hide Size;
import 'package:path/path.dart' as p;

import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/entities/tag.dart';
import 'package:photographers_reference_app/src/domain/entities/tag_category.dart';

import 'package:photographers_reference_app/src/presentation/bloc/folder_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/tag_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/tag_category_bloc.dart';

import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/presentation/helpers/tags_helpers.dart';
import 'package:uuid/uuid.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_surface_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/video_controls_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_tags_view_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_gallery_core.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_to_folder_widget.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

class _VideoThumbUi {
  double startFrac;
  double endFrac;
  double posFrac;
  double volume;
  double speed;
  Duration duration;
  int seekRequestId;

  _VideoThumbUi({
    this.startFrac = 0.0,
    this.endFrac = 1.0,
    this.posFrac = 0.0,
    this.volume = 0.0,
    this.speed = 1.0,
    this.duration = Duration.zero,
    this.seekRequestId = 0,
  });
}

class PhotoPickResult {
  final Photo photo;
  final String contextId;
  final List<String> contextFileNames;
  final int indexInContext;

  const PhotoPickResult({
    required this.photo,
    required this.contextId,
    required this.contextFileNames,
    required this.indexInContext,
  });
}

class DraggablePhotoPickerSheet extends StatefulWidget {
  const DraggablePhotoPickerSheet({
    super.key,
    required this.onPhotoSelected,
    this.onMultiSelectDone,
    this.maxWidth = 1000,
    this.edgeOverflow = 18,
  });

  final void Function(PhotoPickResult) onPhotoSelected;
  final void Function(List<PhotoPickResult>)? onMultiSelectDone;
  final double maxWidth;
  final double edgeOverflow;

  @override
  State<DraggablePhotoPickerSheet> createState() =>
      _DraggablePhotoPickerSheetState();
}

class _DraggablePhotoPickerSheetState extends State<DraggablePhotoPickerSheet> {
  double _horizontalOffset = 0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final panelWidth = math.min(widget.maxWidth, viewportWidth);
        void handleHorizontalDragUpdate(DragUpdateDetails details) {
          setState(() {
            _horizontalOffset = horizontalPhotoPickerOffsetAfterDrag(
              currentOffset: _horizontalOffset,
              dragDelta: details.delta.dx,
              viewportWidth: viewportWidth,
              panelWidth: panelWidth,
              edgeOverflow: widget.edgeOverflow,
            );
          });
        }

        return Transform.translate(
          key: const ValueKey('photo-picker-horizontal-transform'),
          offset: Offset(_horizontalOffset, 0),
          child: Center(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragUpdate: handleHorizontalDragUpdate,
              child: SizedBox(
                width: panelWidth,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(16),
                  ),
                  child: PhotoPickerWidget(
                    onPhotoSelected: widget.onPhotoSelected,
                    onMultiSelectDone: widget.onMultiSelectDone,
                    onHorizontalDragUpdate: handleHorizontalDragUpdate,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

@visibleForTesting
double horizontalPhotoPickerOffsetAfterDrag({
  required double currentOffset,
  required double dragDelta,
  required double viewportWidth,
  required double panelWidth,
  double edgeOverflow = 18,
}) {
  // Keep only a narrow recoverable strip visible at either edge. When the
  // picker is as wide as the window this allows almost 100% screen travel,
  // instead of stopping when the picker's center reaches the window edge.
  final visibleStrip = math.min(edgeOverflow, panelWidth);
  final travel = (viewportWidth + panelWidth) / 2 - visibleStrip;
  return (currentOffset + dragDelta).clamp(-travel, travel).toDouble();
}

class PhotoPickerWidget extends StatefulWidget {
  final void Function(PhotoPickResult) onPhotoSelected;
  final void Function(List<PhotoPickResult>)? onMultiSelectDone;
  final GestureDragUpdateCallback? onHorizontalDragUpdate;

  const PhotoPickerWidget({
    super.key,
    required this.onPhotoSelected,
    this.onMultiSelectDone,
    this.onHorizontalDragUpdate,
  });

  @override
  State<PhotoPickerWidget> createState() => _PhotoPickerWidgetState();
}

class _PhotoPickerWidgetState extends State<PhotoPickerWidget>
    with TickerProviderStateMixin {
  // --- Viewer mode ---
  bool _viewerMode = false;
  int _viewerIndex = 0;

  // --- Layout mode ---
  _PickerLayoutMode _layoutMode = _PickerLayoutMode.grid;

  String? _folderId;

  /// Выбранные теги (мультивыбор)
  final Set<String> _selectedTagIds = {};

  /// Логика тегов: false = ИЛИ (union), true = И (intersection)
  bool _tagLogicAnd = true;

  /// По умолчанию скрываем фото/теги с "Not Ref"
  bool _showNotRef = false;

  /// Репозиторий отдаёт новые фото первыми. ASC разворачивает только текущий
  /// отфильтрованный результат, не меняя порядок фотографий в хранилище.
  bool _sortDescending = true;

  bool _multiSelect = false;
  final List<Photo> _selectedPhotos = [];
  final Map<String, _VideoThumbUi> _videoThumbStates =
      <String, _VideoThumbUi>{};
  final Map<String, bool> _videoHover = <String, bool>{};
  final Map<String, bool> _controlsHover = <String, bool>{};
  final Map<String, double> _ratioById = {};
  final Set<String> _ratioLoading = {};

  /// Состояние панели фильтров (по умолчанию открыта)
  bool _filtersOpen = true;
  bool _didInitFiltersOpenForLayout = false;

  /// Размер грида: кол-во столбцов (изменяется ползунком)
  double _gridColumnsSlider = 4; // [2; 8]
  int get _crossAxisCount => _gridColumnsSlider.round().clamp(2, 8);

  // ---------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return BlocBuilder<TagBloc, TagState>(
      builder: (_, tagState) {
        if (tagState is! TagLoaded) return const _Loader();

        return BlocBuilder<FolderBloc, FolderState>(
          builder: (_, folderState) {
            if (folderState is! FolderLoaded) return const _Loader();

            return BlocBuilder<PhotoBloc, PhotoState>(
              builder: (_, photoState) {
                if (photoState is! PhotoLoaded) return const _Loader();
                final appColors = context.appThemeColors;
                final media = MediaQuery.of(context);
                final isMobile = isMobilePlatform;
                final isMobileLandscape =
                    isMobile && media.size.width > media.size.height;
                if (!_didInitFiltersOpenForLayout) {
                  _filtersOpen = !isMobileLandscape;
                  _didInitFiltersOpenForLayout = true;
                }

                final folders = {for (var f in folderState.folders) f.id: f}
                    .values
                    .toList();
                final tags =
                    {for (var t in tagState.tags) t.id: t}.values.toList();
                final notRefTagIds = tags
                    .where((t) => t.name == 'Not Ref')
                    .map((t) => t.id)
                    .toSet();
                final visibleTags = _showNotRef
                    ? tags
                    : tags
                        .where((t) => t.name != 'Not Ref')
                        .toList(growable: false);

                final tagCatState = context.watch<TagCategoryBloc>().state;
                final List<TagCategory> categories =
                    tagCatState is TagCategoryLoaded
                        ? tagCatState.categories
                        : <TagCategory>[];

                // фильтруем фотографии
                final photos = _applyFilters(
                  photoState.photos,
                  notRefTagIds: notRefTagIds,
                );
                if (_viewerIndex >= photos.length) {
                  _viewerIndex = photos.isEmpty ? 0 : photos.length - 1;
                }

                return Focus(
                  autofocus: true,
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent) {
                      return KeyEventResult.ignored;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.keyA) {
                      Navigator.of(context).pop();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: Scaffold(
                    appBar: AppBar(
                      title: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            setState(() => _filtersOpen = !_filtersOpen),
                        onHorizontalDragUpdate: widget.onHorizontalDragUpdate,
                        child: SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            spacing: isMobile ? 4 : 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (!isMobile) ...[
                                if (widget.onHorizontalDragUpdate != null)
                                  Tooltip(
                                    message: 'Drag picker horizontally',
                                    child: Icon(
                                      Icons.swap_horiz,
                                      key: const ValueKey(
                                        'photo-picker-horizontal-drag-handle',
                                      ),
                                      color: appColors.subtle,
                                      size: 18,
                                    ),
                                  ),
                                Icon(Icons.filter_list,
                                    color: appColors.subtle, size: 18),
                                Text(
                                  'Filters',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(color: appColors.text),
                                ),
                              ],
                              Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isMobile ? 6 : 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: appColors.surfaceAlt
                                      .withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: appColors.border),
                                ),
                                child: Icon(
                                  _filtersOpen
                                      ? Icons.keyboard_arrow_up
                                      : Icons.keyboard_arrow_down,
                                  color: appColors.subtle,
                                  size: 16,
                                ),
                              ),
                              if (!isMobile) const SizedBox(width: 8),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: appColors.surfaceAlt
                                      .withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: appColors.border),
                                ),
                                child: ToggleButtons(
                                  isSelected: [
                                    _tagLogicAnd == false,
                                    _tagLogicAnd
                                  ],
                                  onPressed: (index) {
                                    setState(() => _tagLogicAnd = index == 1);
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  borderColor: Colors.transparent,
                                  selectedBorderColor: Colors.transparent,
                                  fillColor:
                                      appColors.text.withValues(alpha: 0.9),
                                  color: appColors.subtle,
                                  selectedColor: appColors.canvas,
                                  constraints: const BoxConstraints(
                                    minHeight: 24,
                                    minWidth: 30,
                                  ),
                                  children: const [
                                    Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 8),
                                      child: Text('OR',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                    Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 8),
                                      child: Text('AND',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  ],
                                ),
                              ),
                              RawChip(
                                label: const Text('Not Ref'),
                                selected: _showNotRef,
                                showCheckmark: false,
                                avatar: _showNotRef
                                    ? const Padding(
                                        padding:
                                            EdgeInsets.only(left: 2, right: 2),
                                        child: Icon(
                                          Icons.check,
                                          size: 12,
                                          color: Colors.white,
                                          shadows: [
                                            Shadow(
                                              color: Color(0x66000000),
                                              blurRadius: 2,
                                              offset: Offset(0, 1),
                                            ),
                                            Shadow(
                                              color: Color(0x44000000),
                                              blurRadius: 6,
                                              offset: Offset(0, 0),
                                            ),
                                          ],
                                        ),
                                      )
                                    : null,
                                onSelected: (_) {
                                  setState(() {
                                    _showNotRef = !_showNotRef;
                                  });
                                },
                                selectedColor: const Color(0xFFC86565),
                                backgroundColor: const Color(0xFFB98989),
                                labelStyle: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 11,
                                ),
                                visualDensity: const VisualDensity(
                                  horizontal: -2,
                                  vertical: -2,
                                ),
                                shape: const StadiumBorder(),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                padding: EdgeInsets.symmetric(
                                  horizontal: isMobile ? 4 : 6,
                                  vertical: 0,
                                ),
                                labelPadding: EdgeInsets.only(
                                  right: isMobile ? 4 : 6,
                                ),
                              ),
                              Tooltip(
                                message: _sortDescending
                                    ? 'Newest first'
                                    : 'Oldest first',
                                child: TextButton.icon(
                                  key: const ValueKey(
                                    'photo-picker-sort-direction',
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _sortDescending = !_sortDescending;
                                      if (_viewerMode && photos.isNotEmpty) {
                                        _viewerIndex =
                                            photos.length - 1 - _viewerIndex;
                                      }
                                    });
                                  },
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 24),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: EdgeInsets.symmetric(
                                      horizontal: isMobile ? 6 : 8,
                                      vertical: 2,
                                    ),
                                    foregroundColor: appColors.text,
                                    backgroundColor: appColors.surfaceAlt
                                        .withValues(alpha: 0.92),
                                    shape: StadiumBorder(
                                      side: BorderSide(color: appColors.border),
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.35,
                                    ),
                                  ),
                                  icon: Icon(
                                    _sortDescending
                                        ? Icons.arrow_downward
                                        : Icons.arrow_upward,
                                    size: 13,
                                  ),
                                  label: Text(
                                    _sortDescending ? 'DESC' : 'ASC',
                                  ),
                                ),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: appColors.surfaceAlt
                                      .withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: appColors.border),
                                ),
                                child: ToggleButtons(
                                  isSelected: [
                                    _layoutMode == _PickerLayoutMode.grid,
                                    _layoutMode == _PickerLayoutMode.masonry,
                                  ],
                                  onPressed: (index) {
                                    setState(() {
                                      _layoutMode = index == 0
                                          ? _PickerLayoutMode.grid
                                          : _PickerLayoutMode.masonry;
                                    });
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  borderColor: Colors.transparent,
                                  selectedBorderColor: Colors.transparent,
                                  fillColor:
                                      appColors.text.withValues(alpha: 0.9),
                                  color: appColors.subtle,
                                  selectedColor: appColors.canvas,
                                  constraints: const BoxConstraints(
                                    minHeight: 24,
                                    minWidth: 30,
                                  ),
                                  children: const [
                                    Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 6),
                                      child: Icon(Icons.grid_on, size: 14),
                                    ),
                                    Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 6),
                                      child: Icon(Icons.view_agenda, size: 14),
                                    ),
                                  ],
                                ),
                              ),
                              if (isMobile)
                                IconButton(
                                  onPressed: () =>
                                      setState(() => _selectedTagIds.clear()),
                                  icon: Icon(Icons.clear,
                                      size: 16, color: appColors.subtle),
                                  tooltip: 'Clear',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: 30,
                                    minHeight: 30,
                                  ),
                                )
                              else
                                TextButton.icon(
                                  onPressed: () =>
                                      setState(() => _selectedTagIds.clear()),
                                  icon: Icon(Icons.clear,
                                      size: 14, color: appColors.subtle),
                                  label: Text(
                                    'Clear',
                                    style: TextStyle(
                                        color: appColors.subtle, fontSize: 11),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      actions: _multiSelect
                          ? [
                              IconButton(
                                icon: const Icon(Icons.done),
                                tooltip: 'Add selected',
                                onPressed: () {
                                  final contextFileNames = photos
                                      .map((e) => e.fileName)
                                      .toList(growable: false);
                                  final indexByFileName = <String, int>{
                                    for (int i = 0;
                                        i < contextFileNames.length;
                                        i++)
                                      contextFileNames[i]: i,
                                  };
                                  final contextId = const Uuid().v4();
                                  final results = _selectedPhotos
                                      .map(
                                        (p) => PhotoPickResult(
                                          photo: p,
                                          contextId: contextId,
                                          contextFileNames: contextFileNames,
                                          indexInContext:
                                              indexByFileName[p.fileName] ?? 0,
                                        ),
                                      )
                                      .toList(growable: false);
                                  widget.onMultiSelectDone?.call(results);
                                  _exitMultiSelect();
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.close),
                                tooltip: 'Cancel multi-select',
                                onPressed: _exitMultiSelect,
                              )
                            ]
                          : null,
                    ),
                    body: Column(
                      children: [
                        // ------------------ панель фильтра (сворачиваемая) ----------------
                        AnimatedSize(
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _filtersOpen
                              ? Container(
                                  width: double.infinity,
                                  constraints: BoxConstraints(
                                    maxHeight: isMobileLandscape
                                        ? media.size.height * 0.46
                                        : double.infinity,
                                  ),
                                  color: appColors.surface.withValues(
                                    alpha: isMobileLandscape ? 0.96 : 0.88,
                                  ),
                                  padding:
                                      const EdgeInsets.fromLTRB(8, 8, 8, 10),
                                  child: SingleChildScrollView(
                                    child: _FilterPanel(
                                      folders: folders,
                                      allTags: visibleTags,
                                      folderId: _folderId,
                                      categories: categories,
                                      onFolderChanged: (v) =>
                                          setState(() => _folderId = v),
                                      selectedTagIds: _selectedTagIds,
                                      tagLogicAnd: _tagLogicAnd,
                                      onToggleLogic: () => setState(
                                          () => _tagLogicAnd = !_tagLogicAnd),
                                      onClearAllTags: () {
                                        setState(() => _selectedTagIds.clear());
                                      },
                                      onToggleTag: (tagId) {
                                        setState(() {
                                          if (_selectedTagIds.contains(tagId)) {
                                            _selectedTagIds.remove(tagId);
                                          } else {
                                            _selectedTagIds.add(tagId);
                                          }
                                        });
                                      },
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),

                        // ------------------ сетка фото + оверлейный слайдер --------------
                        Expanded(
                          child: Stack(
                            children: [
                              if (!_viewerMode) _buildGridOrMasonry(photos),
                              if (_viewerMode)
                                _EmbeddedPhotoViewer(
                                  photos: photos,
                                  startIndex: _viewerIndex,
                                  isSelected: (p) =>
                                      _selectedPhotos.contains(p),
                                  selectedPhotos: _selectedPhotos,
                                  isMultiSelect: _multiSelect,
                                  onClose: () {
                                    setState(() => _viewerMode = false);
                                  },
                                  onAddCurrent: (p) => _addSingle(p, photos),
                                  onFolderAdded: () {
                                    context.read<PhotoBloc>().add(LoadPhotos());
                                    setState(() {});
                                  },
                                  onToggleMulti: () {
                                    if (_multiSelect) return;
                                    setState(() => _multiSelect = true);
                                  },
                                  onToggleSelect: (p) => _toggle(p),
                                  onAddSelected: () {
                                    if (_selectedPhotos.isEmpty) return;
                                    final contextFileNames = photos
                                        .map((e) => e.fileName)
                                        .toList(growable: false);
                                    final indexByFileName = <String, int>{
                                      for (int i = 0;
                                          i < contextFileNames.length;
                                          i++)
                                        contextFileNames[i]: i,
                                    };
                                    final contextId = const Uuid().v4();
                                    final results = _selectedPhotos
                                        .map(
                                          (p) => PhotoPickResult(
                                            photo: p,
                                            contextId: contextId,
                                            contextFileNames: contextFileNames,
                                            indexInContext:
                                                indexByFileName[p.fileName] ??
                                                    0,
                                          ),
                                        )
                                        .toList(growable: false);
                                    widget.onMultiSelectDone?.call(results);
                                    _exitMultiSelect();
                                  },
                                  onIndexChanged: (i) {
                                    _viewerIndex = i;
                                  },
                                  onShowTags: (p) async {
                                    final changed = await TagsHelpers
                                        .showAddTagToImagesDialog(
                                      context,
                                      [p],
                                    );
                                    if (changed && mounted) {
                                      context
                                          .read<PhotoBloc>()
                                          .add(LoadPhotos());
                                      setState(() {});
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildGridOrMasonry(List<Photo> photos) {
    return Stack(
      children: [
        if (_layoutMode == _PickerLayoutMode.grid)
          GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _crossAxisCount,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: photos.length,
            itemBuilder: (_, i) => _buildPhotoTile(photos, i),
          )
        else
          MasonryGridView.count(
            padding: const EdgeInsets.all(8),
            crossAxisCount: _crossAxisCount,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            itemCount: photos.length,
            itemBuilder: (_, i) => _buildPhotoTile(photos, i),
          ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 500,
                ),
                child: _GridSizeSlider(
                  value: _gridColumnsSlider,
                  onChanged: (v) => setState(() => _gridColumnsSlider = v),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPhotoTile(List<Photo> photos, int i) {
    final p = photos[i];
    final path = PhotoPathHelper().getFullPath(p.fileName);
    final sel = _selectedPhotos.contains(p);

    Widget media;
    if (p.mediaType == 'video') {
      media = _buildVideoThumb(p);
    } else {
      media = Image.file(File(path), fit: BoxFit.cover);
    }

    final tile = GestureDetector(
      onTap: () => _onTap(p, photos),
      onLongPress: () => _onLongPress(p),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: media,
          ),
          Positioned(
            right: 6,
            bottom: 6,
            child: _ViewQuickButton(
              onTap: () {
                setState(() {
                  _viewerIndex = i;
                  _viewerMode = true;
                  _filtersOpen = false;
                });
              },
            ),
          ),
          Positioned(
            left: 6,
            bottom: 6,
            child: _TagQuickButton(
              onTap: () async {
                final changed =
                    await TagsHelpers.showAddTagToImagesDialog(context, [p]);
                if (changed && mounted) {
                  context.read<PhotoBloc>().add(LoadPhotos());
                  setState(() {});
                }
              },
            ),
          ),
          if (sel)
            Container(
              decoration: BoxDecoration(
                color: Colors.blue.withOpacity(0.45),
                borderRadius: BorderRadius.circular(8),
              ),
            ),
          if (sel)
            const Positioned(
              right: 6,
              bottom: 6,
              child: Icon(Icons.check_circle, color: Colors.white),
            ),
        ],
      ),
    );

    if (_layoutMode == _PickerLayoutMode.masonry) {
      _ensureRatio(p);
      final ratio = _ratioFor(p);
      return AspectRatio(
        aspectRatio: ratio > 0 ? ratio : 1.0,
        child: tile,
      );
    }

    return tile;
  }

  void _ensureRatio(Photo photo) {
    if (_ratioById.containsKey(photo.id)) return;
    if (_ratioLoading.contains(photo.id)) return;

    final helper = PhotoPathHelper();

    if (photo.isVideo) {
      String? previewPath;
      if (photo.videoPreview != null && photo.videoPreview!.isNotEmpty) {
        previewPath = helper.getFullPath(photo.videoPreview!);
      }

      if (previewPath == null ||
          previewPath.isEmpty ||
          !File(previewPath).existsSync()) {
        _ratioById[photo.id] = 1.0;
        return;
      }

      _ratioLoading.add(photo.id);
      _readImageRatioInIsolate(previewPath).then((ratio) {
        _ratioLoading.remove(photo.id);
        if (!mounted) return;
        setState(() {
          _ratioById[photo.id] = ratio <= 0 ? 1.0 : ratio;
        });
      }).catchError((_) {
        _ratioLoading.remove(photo.id);
        if (!mounted) return;
        setState(() {
          _ratioById[photo.id] = 1.0;
        });
      });

      return;
    }

    final String path =
        photo.isStoredInApp ? helper.getFullPath(photo.fileName) : photo.path;

    if (path.isEmpty || !File(path).existsSync()) {
      _ratioById[photo.id] = 1.0;
      return;
    }

    _ratioLoading.add(photo.id);
    _readImageRatioInIsolate(path).then((ratio) {
      _ratioLoading.remove(photo.id);
      if (!mounted) return;
      setState(() {
        _ratioById[photo.id] = ratio <= 0 ? 1.0 : ratio;
      });
    }).catchError((_) {
      _ratioLoading.remove(photo.id);
      if (!mounted) return;
      setState(() {
        _ratioById[photo.id] = 1.0;
      });
    });
  }

  static Future<double> _readImageRatioInIsolate(String path) async {
    return await Isolate.run<double>(() {
      try {
        final file = File(path);
        if (!file.existsSync()) return 1.0;

        final ext = p.extension(path).toLowerCase();
        const exts = [
          '.jpg',
          '.jpeg',
          '.png',
          '.webp',
          '.gif',
          '.heic',
          '.heif'
        ];
        if (!exts.contains(ext)) return 1.0;

        final sz = ImageSizeGetter.getSize(FileInput(file));
        final w = sz.width;
        final h = sz.height;
        if (w <= 0 || h <= 0) return 1.0;
        return w / h;
      } catch (_) {
        return 1.0;
      }
    });
  }

  double _ratioFor(Photo photo) => _ratioById[photo.id] ?? 1.0;

  // ---------------------------------------------------------------------------
  List<Photo> _applyFilters(
    List<Photo> source, {
    required Set<String> notRefTagIds,
  }) {
    var photos = source;

    // 0) По умолчанию скрываем "Not Ref"
    if (!_showNotRef && notRefTagIds.isNotEmpty) {
      photos = photos.where((p) {
        if (p.tagIds.isEmpty) return true;
        return p.tagIds.every((id) => !notRefTagIds.contains(id));
      }).toList(growable: false);
    }

    // 1) Папка
    if (_folderId != null) {
      photos = photos
          .where((p) => p.folderIds.contains(_folderId))
          .toList(growable: false);
    }

    // 2) Теги
    if (_selectedTagIds.isNotEmpty) {
      if (_tagLogicAnd) {
        // И (intersection): фото должно содержать все выбранные теги
        photos = photos.where((p) {
          final ids = p.tagIds.toSet();
          return _selectedTagIds.every(ids.contains);
        }).toList(growable: false);
      } else {
        // ИЛИ (union): фото содержит хотя бы один выбранный тег
        photos = photos.where((p) {
          final ids = p.tagIds.toSet();
          return _selectedTagIds.any(ids.contains);
        }).toList(growable: false);
      }
    }

    return orderPhotoPickerItems(
      photos,
      descending: _sortDescending,
    );
  }

  _VideoThumbUi _ensureVideoUi(Photo photo) {
    return _videoThumbStates.putIfAbsent(photo.fileName, () => _VideoThumbUi());
  }

  Duration _fracToTime(Duration total, double f) {
    if (total == Duration.zero) return Duration.zero;
    final ms = (total.inMilliseconds * f.clamp(0.0, 1.0)).round();
    return Duration(milliseconds: ms);
  }

  double _timeToFrac(Duration total, Duration t) {
    if (total == Duration.zero) return 0.0;
    return (t.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
  }

  Widget _buildVideoThumb(Photo photo) {
    final fullPath = PhotoPathHelper().getFullPath(photo.fileName);
    final ui = _ensureVideoUi(photo);
    final visible = (_videoHover[photo.fileName] == true) ||
        (_controlsHover[photo.fileName] == true);

    Widget preview;
    if (photo.videoPreview != null) {
      final previewPath = PhotoPathHelper().getFullPath(photo.videoPreview!);
      preview = Image.file(File(previewPath), fit: BoxFit.cover);
    } else {
      preview = const Center(
        child: Icon(Icons.videocam, color: Colors.white70),
      );
    }

    if (!File(fullPath).existsSync()) {
      return preview;
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _videoHover[photo.fileName] = true),
      onExit: (_) {
        setState(() {
          _videoHover[photo.fileName] = false;
          _controlsHover[photo.fileName] = false;
        });
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: preview),
          Positioned(
            left: 6,
            top: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.6),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                photo.fileName,
                style: const TextStyle(
                  fontSize: 11,
                  color: Colors.white,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          if (_videoHover[photo.fileName] == true)
            Positioned.fill(
              child: IgnorePointer(
                ignoring: true,
                child: VideoSurface(
                  key: ValueKey(
                      'picker-vs-${photo.fileName}-${ui.duration.inMilliseconds}'),
                  filePath: fullPath,
                  startTime: _fracToTime(ui.duration, ui.startFrac),
                  endTime: ui.duration == Duration.zero
                      ? null
                      : _fracToTime(ui.duration, ui.endFrac),
                  volume: ui.volume,
                  speed: ui.speed,
                  autoplay: true,
                  onDuration: (d) {
                    setState(() => ui.duration = d);
                  },
                  onPosition: (p) {
                    setState(() => ui.posFrac = _timeToFrac(ui.duration, p));
                  },
                  externalPositionFrac: ui.posFrac,
                  externalSeekId: ui.seekRequestId,
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MouseRegion(
              onEnter: (_) =>
                  setState(() => _controlsHover[photo.fileName] = true),
              onExit: (_) =>
                  setState(() => _controlsHover[photo.fileName] = false),
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 150),
                opacity: visible ? 1.0 : 0.0,
                child: IgnorePointer(
                  ignoring: !visible,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6)
                        .copyWith(left: 34),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black45, Colors.transparent],
                      ),
                    ),
                    child: VideoControls(
                      startFrac: ui.startFrac,
                      endFrac: ui.endFrac,
                      positionFrac: ui.posFrac,
                      volume: ui.volume,
                      speed: ui.speed,
                      onSeekFrac: (f) => setState(() {
                        ui.posFrac = f.clamp(0.0, 1.0);
                        ui.seekRequestId++;
                      }),
                      onChangeRange: (rv) => setState(() {
                        ui.startFrac = rv.start;
                        ui.endFrac = rv.end;
                      }),
                      onChangeVolume: (v) => setState(() => ui.volume = v),
                      onChangeSpeed: (s) => setState(() => ui.speed = s),
                      totalDuration: ui.duration,
                      showLoopRange: false,
                      showVolume: false,
                      showSpeed: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onTap(Photo p, List<Photo> context) {
    if (_multiSelect) {
      _toggle(p);
    } else {
      _addSingle(p, context);
    }
  }

  void _addSingle(Photo p, List<Photo> context) {
    final contextFileNames =
        context.map((e) => e.fileName).toList(growable: false);
    final indexInContext = context.indexWhere((e) => e.fileName == p.fileName);
    widget.onPhotoSelected(
      PhotoPickResult(
        photo: p,
        contextId: const Uuid().v4(),
        contextFileNames: contextFileNames,
        indexInContext: indexInContext,
      ),
    );
  }

  void _onLongPress(Photo p) {
    if (!_multiSelect) {
      setState(() => _multiSelect = true);
    }
    _toggle(p);
  }

  void _toggle(Photo p) {
    setState(() {
      _selectedPhotos.contains(p)
          ? _selectedPhotos.remove(p)
          : _selectedPhotos.add(p);
      if (_selectedPhotos.isEmpty) _exitMultiSelect();
    });
  }

  void _exitMultiSelect() {
    setState(() {
      _multiSelect = false;
      _selectedPhotos.clear();
    });
  }

  @override
  void dispose() {
    super.dispose();
  }
}

@visibleForTesting
List<T> orderPhotoPickerItems<T>(
  Iterable<T> source, {
  required bool descending,
}) {
  final items = source.toList(growable: false);
  return descending ? items : items.reversed.toList(growable: false);
}

enum _PickerLayoutMode { grid, masonry }

class _ViewQuickButton extends StatelessWidget {
  final VoidCallback onTap;

  const _ViewQuickButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Icon(
          Icons.visibility,
          size: 14,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _SelectionIndicator extends StatelessWidget {
  final bool selected;

  const _SelectionIndicator({required this.selected});

  @override
  Widget build(BuildContext context) {
    final color = selected ? Colors.blue : Colors.white70;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: selected ? Colors.blue.withOpacity(0.25) : Colors.white10,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color, width: 1),
      ),
      child: Icon(
        selected ? Icons.check_circle : Icons.check_circle_outline,
        color: color,
        size: 18,
      ),
    );
  }
}

class _EmbeddedPhotoViewer extends StatefulWidget {
  final List<Photo> photos;
  final int startIndex;
  final bool Function(Photo) isSelected;
  final List<Photo> selectedPhotos;
  final bool isMultiSelect;
  final VoidCallback onClose;
  final void Function(Photo) onAddCurrent;
  final VoidCallback onFolderAdded;
  final VoidCallback onToggleMulti;
  final void Function(Photo) onToggleSelect;
  final VoidCallback onAddSelected;
  final void Function(int) onIndexChanged;
  final Future<void> Function(Photo) onShowTags;

  const _EmbeddedPhotoViewer({
    required this.photos,
    required this.startIndex,
    required this.isSelected,
    required this.selectedPhotos,
    required this.isMultiSelect,
    required this.onClose,
    required this.onAddCurrent,
    required this.onFolderAdded,
    required this.onToggleMulti,
    required this.onToggleSelect,
    required this.onAddSelected,
    required this.onIndexChanged,
    required this.onShowTags,
  });

  @override
  State<_EmbeddedPhotoViewer> createState() => _EmbeddedPhotoViewerState();
}

class _EmbeddedPhotoViewerState extends State<_EmbeddedPhotoViewer> {
  late int _currentIndex;
  final FocusNode _focusNode = FocusNode();
  final GlobalKey _bottomBarKey = GlobalKey();
  double _bottomBarHeight = 0.0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.startIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_focusNode.hasFocus) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.photos.isEmpty) {
      return const SizedBox.shrink();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _bottomBarKey.currentContext;
      final box = ctx?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final nextHeight = box.size.height;
      if ((nextHeight - _bottomBarHeight).abs() < 0.5) return;
      if (!mounted) return;
      setState(() => _bottomBarHeight = nextHeight);
    });

    return Positioned.fill(
      child: Container(
        color: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(bottom: _bottomBarHeight),
                child: PhotoGalleryCore(
                  photos: widget.photos,
                  initialIndex: _currentIndex,
                  pageViewScrollable: true,
                  miniatureWidth: 20,
                  nonceOf: (_) => 0,
                  isFlipped: false,
                  showThumbnails: false,
                  enableKeyboardNavigation: true,
                  focusNode: _focusNode,
                  autofocus: true,
                  onTap: () {},
                  onIndexChanged: (i) {
                    setState(() => _currentIndex = i);
                    widget.onIndexChanged(i);
                  },
                  onThumbnailTap: (i) {
                    setState(() => _currentIndex = i);
                    widget.onIndexChanged(i);
                  },
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: widget.onClose,
                    ),
                    const Spacer(),
                    if (!widget.isMultiSelect)
                      IconButton(
                        onPressed: widget.onToggleMulti,
                        tooltip: 'Enable multi-select',
                        icon: const Icon(
                          Icons.collections_outlined,
                          color: Colors.white,
                        ),
                      )
                    else
                      IconButton(
                        onPressed: () => widget.onToggleSelect(
                          widget.photos[_currentIndex],
                        ),
                        tooltip: 'Add/remove from multi',
                        icon: _SelectionIndicator(
                          selected:
                              widget.isSelected(widget.photos[_currentIndex]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Container(
                  key: _bottomBarKey,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  color: Colors.black54,
                  child: Row(
                    children: [
                      Expanded(
                        child: PhotoTagsViewWidget(
                          photo: widget.photos[_currentIndex],
                        ),
                      ),
                      AddToFolderWidget(
                        photos: widget.selectedPhotos.isNotEmpty
                            ? widget.selectedPhotos
                            : [widget.photos[_currentIndex]],
                        onFolderAdded: widget.onFolderAdded,
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.check,
                          color:
                              widget.isMultiSelect ? Colors.blue : Colors.white,
                        ),
                        tooltip: widget.isMultiSelect
                            ? 'Add selected photos'
                            : 'Add photo',
                        onPressed: () {
                          if (widget.isMultiSelect) {
                            widget.onAddSelected();
                          } else {
                            widget.onAddCurrent(
                              widget.photos[_currentIndex],
                            );
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.tag, color: Colors.white),
                        tooltip: 'Edit tags',
                        onPressed: () =>
                            widget.onShowTags(widget.photos[_currentIndex]),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// Виджеты/хелперы
// ============================================================================

class _Loader extends StatelessWidget {
  const _Loader();

  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator());
}

/// Заголовок секции фильтров с тогглом свернуть/развернуть
class _FiltersHeader extends StatelessWidget {
  final bool open;
  final VoidCallback onToggle;

  const _FiltersHeader({
    required this.open,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black87,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.filter_list, color: Colors.white70, size: 18),
              const SizedBox(width: 8),
              Text(
                'Filters',
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(color: Colors.white),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  open ? 'Hide' : 'Show',
                  style: const TextStyle(color: Colors.white70, fontSize: 11),
                ),
              ),
              const Spacer(),
              Icon(
                open ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                color: Colors.white70,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Кнопка "Tag" на карточке фото
class _TagQuickButton extends StatelessWidget {
  final VoidCallback onTap;
  const _TagQuickButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Iconsax.tag, size: 10, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }
}

/// Слайдер изменения размера грида (кол-во столбцов)
class _GridSizeSlider extends StatelessWidget {
  final double value;
  final ValueChanged<double> onChanged;

  const _GridSizeSlider({
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final sliderTheme = SliderTheme.of(context).copyWith(
      trackHeight: 4,
      activeTrackColor: Colors.redAccent,
      inactiveTrackColor: Colors.white,
      thumbColor: Colors.transparent,
      overlayColor: Colors.transparent,
      thumbShape: SliderComponentShape.noThumb,
      overlayShape: SliderComponentShape.noOverlay,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.35),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Cols ${value.round()}',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 160,
            child: SliderTheme(
              data: sliderTheme,
              child: Slider(
                value: value,
                min: 2,
                max: 8,
                divisions: 6,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Группа тегов: сначала по категориям, затем «Без категории»
class _FilterPanel extends StatelessWidget {
  final List<Folder> folders;
  final List<Tag> allTags;
  final List<TagCategory> categories;

  final String? folderId;
  final ValueChanged<String?> onFolderChanged;

  final Set<String> selectedTagIds;
  final bool tagLogicAnd;
  final VoidCallback onToggleLogic;
  final VoidCallback onClearAllTags;
  final ValueChanged<String> onToggleTag;

  const _FilterPanel({
    Key? key,
    required this.folders,
    required this.allTags,
    required this.categories,
    required this.folderId,
    required this.onFolderChanged,
    required this.selectedTagIds,
    required this.tagLogicAnd,
    required this.onToggleLogic,
    required this.onClearAllTags,
    required this.onToggleTag,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final grouped = _groupTagsByCategoryId(allTags);
    final appColors = context.appThemeColors;

    String _catName(String? id) {
      if (id == null) return 'No category';
      final cat = categories.firstWhere(
        (c) => c.id == id,
        orElse: () => TagCategory(
          id: '',
          name: 'Unknown',
          sortOrder: 0,
          dateCreated: DateTime.now(),
        ),
      );
      return cat.name;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // --- Folder row
        Row(
          children: [
            Text('Folder:', style: TextStyle(color: appColors.text)),
            const SizedBox(width: 8),
            Expanded(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: appColors.surface.withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: appColors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: DropdownButton<String?>(
                    value: folderId,
                    dropdownColor: appColors.surface,
                    style: TextStyle(color: appColors.text, fontSize: 15),
                    iconEnabledColor: appColors.text,
                    underline: const SizedBox.shrink(),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('All Folders'),
                      ),
                      ...folders.map(
                        (f) => DropdownMenuItem(
                          value: f.id,
                          child: Text(f.name),
                        ),
                      ),
                    ],
                    onChanged: onFolderChanged,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // --- Сначала категории
        for (final entry in grouped.byCat.entries) ...[
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Text(
              _catName(entry.key), // <-- здесь теперь имя категории
              style: TextStyle(color: appColors.subtle, fontSize: 12),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: entry.value.map((t) {
              final id = t.id; // id тут точно String
              final selected = selectedTagIds.contains(id);
              return _TagBadge(
                label: t.name,
                color: t.colorValue,
                selected: selected,
                onTap: () => onToggleTag(id),
              );
            }).toList(),
          ),
        ],

        // --- Потом некатегоризированные
        if (grouped.uncategorized.isNotEmpty) ...[
          Padding(
            padding: EdgeInsets.only(top: 12, bottom: 4),
            child: Text(
              'No category',
              style: TextStyle(color: appColors.subtle, fontSize: 12),
            ),
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: grouped.uncategorized.map((t) {
              final id = t.id;
              final selected = selectedTagIds.contains(id);
              return _TagBadge(
                label: t.name,
                color: t.colorValue,
                selected: selected,
                onTap: () => onToggleTag(id),
              );
            }).toList(),
          ),
        ],
      ],
    );
  }
}

/// Группировка тегов по tagCategoryId
class _GroupedTags {
  final Map<String, List<Tag>> byCat;
  final List<Tag> uncategorized;
  _GroupedTags(this.byCat, this.uncategorized);
}

_GroupedTags _groupTagsByCategoryId(List<Tag> all) {
  final byCat = <String, List<Tag>>{};
  final uncategorized = <Tag>[];

  for (final t in all) {
    final catId = t.tagCategoryId; // предполагается поле в Tag
    if (catId == null || (catId is String && catId.isEmpty)) {
      uncategorized.add(t);
    } else {
      final key = catId.toString();
      (byCat[key] ??= []).add(t);
    }
  }

  // сортируем по имени
  for (final e in byCat.entries) {
    e.value.sort((a, b) => a.name.compareTo(b.name));
  }
  uncategorized.sort((a, b) => a.name.compareTo(b.name));

  // при желании — сортировка порядков категорий по ключу
  final sortedByCat = Map.fromEntries(
    byCat.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );

  return _GroupedTags(sortedByCat, uncategorized);
}

class _TagBadge extends StatelessWidget {
  final String label;
  final int color;
  final bool selected;
  final VoidCallback onTap;

  const _TagBadge({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bg = Color(color);
    final appColors = context.appThemeColors;
    final text = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : const Color(0xFF171412);

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? bg : bg.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? Colors.white : appColors.border,
            width: selected ? 1.6 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: text,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            shadows: text == Colors.white
                ? const [
                    Shadow(
                      color: Color(0xCC000000),
                      blurRadius: 2,
                      offset: Offset(0, 1),
                    ),
                    Shadow(
                      color: Color(0x88000000),
                      blurRadius: 6,
                      offset: Offset(0, 0),
                    ),
                  ]
                : null,
          ),
        ),
      ),
    );
  }
}
