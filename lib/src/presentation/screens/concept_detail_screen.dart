import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_canvas_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/camera_viewfinder_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/mobile_multi_select_bar.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_view_overlay.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:uuid/uuid.dart';

/// The read-first Concept surface.
///
/// The content-first Concept surface. C07 gives its sticky tabs durable
/// meaning; move and reframing gestures deliberately remain C08 work.
class ConceptDetailScreen extends StatefulWidget {
  const ConceptDetailScreen({
    super.key,
    required this.concept,
    this.editorBuilder,
    this.viewerBuilder,
    this.cameraViewerBuilder,
    this.referenceImageBuilder,
  });

  final Concept concept;

  /// C04 keeps ownership of the editor. Keeping the entry injectable prevents
  /// a detail-to-list import cycle while still preserving the existing edit
  /// path when a Concept is opened from its list.
  final Widget Function(Concept concept)? editorBuilder;

  /// Test seam for asserting the exact viewer payload. Production deliberately
  /// leaves this null and always uses the shared [PhotoViewerScreen].
  final Widget Function(List<Photo> photos, int initialIndex)? viewerBuilder;

  /// Test seam for the Concept-only camera handoff. Production leaves this
  /// null and passes [CameraReferenceContext] to [PhotoViewerScreen].
  final Widget Function(
    List<Photo> photos,
    int initialIndex,
    CameraReferenceContext context,
  )? cameraViewerBuilder;

  /// Test seam for a platform image decoder failure. Production leaves this
  /// null, so references use [Image.file] and its normal error builder.
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  State<ConceptDetailScreen> createState() => _ConceptDetailScreenState();
}

class _ConceptDetailScreenState extends State<ConceptDetailScreen> {
  late Future<_ConceptDetailData> _detail;
  late Concept _concept;
  ConceptRepository? _repository;
  String _activeTabKey = ConceptTabKey.all;
  bool _showCompletedTodos = false;
  _ConceptInteractionMode _interactionMode = _ConceptInteractionMode.select;
  final Set<String> _selectedReferenceIds = <String>{};
  final Map<String, ConceptTodo> _todoOverrides = <String, ConceptTodo>{};
  final Map<String, NormalizedFrame> _reframeDrafts =
      <String, NormalizedFrame>{};
  String? _activeReframeReferenceId;
  final ScrollController _tabScrollController = ScrollController();
  final GlobalKey _tabStripKey = GlobalKey(debugLabel: 'concept-sticky-tabs');

  @override
  void initState() {
    super.initState();
    _concept = widget.concept;
    _activeTabKey = _concept.lastActiveTabKey;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= context.read<ConceptRepository>();
    _detail = _load(_repository!);
  }

  Future<_ConceptDetailData> _load(ConceptRepository repository) async {
    final values = await Future.wait<Object>([
      repository.getReferences(widget.concept.id),
      repository.getTabs(widget.concept.id),
      repository.getTodos(widget.concept.id),
    ]);
    return _ConceptDetailData(
      references: values[0] as List<ConceptReference>,
      tabs: values[1] as List<ConceptTab>,
      todos: values[2] as List<ConceptTodo>,
    );
  }

  Future<void> _selectTab(String key, List<ConceptTab> tabs) async {
    final isValid = key == ConceptTabKey.all ||
        key == ConceptTabKey.todo ||
        tabs.any((tab) => ConceptTabKey.named(tab.id) == key);
    final nextKey = isValid ? key : ConceptTabKey.all;
    if (_activeTabKey == nextKey) return;
    final updated = _concept.copyWith(lastActiveTabKey: nextKey);
    await _repository!.saveConcept(updated);
    if (!mounted) return;
    setState(() {
      _concept = updated;
      _activeTabKey = nextKey;
    });
  }

  Future<void> _createTab() async {
    final name = await _showTabNameDialog();
    if (name == null || !mounted) return;
    final detail = await _detail;
    await _repository!.saveTab(ConceptTab(
      id: const Uuid().v4(),
      conceptId: _concept.id,
      name: name,
      order: detail.tabs.length,
    ));
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  Future<String?> _showTabNameDialog() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New tab'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 48,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. Portraits'),
          onSubmitted: (_) => Navigator.of(dialogContext).pop(
            controller.text.trim(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              controller.text.trim(),
            ),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    // The route can still be unwinding for a frame after Cancel. Let Flutter
    // release the TextField controller with the dialog subtree; disposing it
    // synchronously here caused an inherited-widget assertion on iOS.
    final trimmed = result?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _deleteTab(ConceptTab tab) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Delete ${tab.name}?'),
            content: const Text(
              'References will remain in All and become unassigned. '
              'To-do items are kept.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    await _repository!.deleteTab(tab.id);
    if (!mounted) return;
    final wasActive = _activeTabKey == ConceptTabKey.named(tab.id);
    setState(() {
      if (wasActive) {
        _activeTabKey = ConceptTabKey.all;
        _concept = _concept.copyWith(lastActiveTabKey: ConceptTabKey.all);
      }
      _detail = _load(_repository!);
    });
  }

  Future<void> _toggleTodo(ConceptTodo todo) async {
    final updated = todo.copyWith(
      isDone: !todo.isDone,
      completedAt: !todo.isDone ? DateTime.now() : null,
    );
    // Never replace the Future for a checkbox: FutureBuilder would briefly
    // return to its loading state and make a tiny interaction jump the page.
    setState(() => _todoOverrides[updated.id] = updated);
    try {
      await _repository!.updateTodo(updated);
    } catch (_) {
      if (!mounted) return;
      setState(() => _todoOverrides.remove(updated.id));
    }
  }

  Future<void> _assignReferenceToTab(
    ConceptReference reference,
    String? tabId,
  ) async {
    await _repository!.assignReferenceToTab(reference.id, tabId);
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  Future<void> _addReferenceToTodo(ConceptReference reference) async {
    final detail = await _detail;
    await _repository!.addTodo(ConceptTodo(
      id: const Uuid().v4(),
      conceptId: _concept.id,
      referenceId: reference.id,
      order: detail.todos.length,
    ));
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  void _setInteractionMode(_ConceptInteractionMode mode) {
    final activeReframe = _activeReframeReferenceId;
    if (activeReframe != null && mode != _ConceptInteractionMode.reframe) {
      unawaited(_commitReframe(activeReframe));
    }
    setState(() {
      // A second tap on the active mode turns it off. Select is the neutral
      // state and deliberately remains the same long-press behaviour as a
      // Group's gallery.
      _interactionMode =
          _interactionMode == mode ? _ConceptInteractionMode.select : mode;
      if (_interactionMode != _ConceptInteractionMode.select) {
        _selectedReferenceIds.clear();
      }
    });
  }

  void _toggleSelection(ConceptReference reference) {
    setState(() {
      if (!_selectedReferenceIds.add(reference.id)) {
        _selectedReferenceIds.remove(reference.id);
      }
    });
  }

  void _clearSelection() => setState(_selectedReferenceIds.clear);

  Future<void> _addSelectedToTodo() async {
    if (_selectedReferenceIds.isEmpty) return;
    final detail = await _detail;
    final existing = detail.todos.map((todo) => todo.referenceId).toSet();
    var order = detail.todos.length;
    for (final reference in detail.references) {
      if (!_selectedReferenceIds.contains(reference.id) ||
          existing.contains(reference.id)) {
        continue;
      }
      await _repository!.addTodo(ConceptTodo(
        id: const Uuid().v4(),
        conceptId: _concept.id,
        referenceId: reference.id,
        order: order++,
      ));
    }
    if (!mounted) return;
    setState(() {
      _selectedReferenceIds.clear();
      _detail = _load(_repository!);
    });
  }

  /// LongPressDraggable reports global pointer coordinates. When the pointer
  /// reaches either edge of the pinned horizontal strip, advance it in small,
  /// clamped steps so off-screen tabs become droppable without auto-scrolling
  /// the reference grid itself.
  void _autoScrollTabsForDrag(Offset globalPosition) {
    final context = _tabStripKey.currentContext;
    if (context == null || !_tabScrollController.hasClients) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(globalPosition);
    const edge = 52.0;
    const step = 18.0;
    double? delta;
    if (local.dx <= edge) {
      delta = -step;
    } else if (local.dx >= box.size.width - edge) {
      delta = step;
    }
    if (delta == null) return;
    final position = _tabScrollController.position;
    final target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if (target != position.pixels) _tabScrollController.jumpTo(target);
  }

  @override
  void dispose() {
    _tabScrollController.dispose();
    super.dispose();
  }

  Future<void> _moveReferenceToTarget(
    ConceptReference reference,
    _MoveTarget target,
  ) async {
    if (target.isTodo) {
      await _addReferenceToTodo(reference);
    } else {
      await _assignReferenceToTab(reference, target.tabId);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(target.isTodo
            ? 'Added to To-do'
            : target.tabId == null
                ? 'Removed from tab'
                : 'Moved to tab'),
      ),
    );
  }

  void _beginReframe(ConceptReference reference) {
    final previousId = _activeReframeReferenceId;
    if (previousId != null && previousId != reference.id) {
      unawaited(_commitReframe(previousId));
    }
    setState(() {
      _activeReframeReferenceId = reference.id;
      _reframeDrafts.putIfAbsent(reference.id, () => reference.frame);
    });
  }

  void _updateReframe(ConceptReference reference, NormalizedFrame frame) {
    setState(() => _reframeDrafts[reference.id] = frame);
  }

  Future<void> _commitReframe(String referenceId) async {
    final draft = _reframeDrafts.remove(referenceId);
    if (mounted) {
      setState(() {
        if (_activeReframeReferenceId == referenceId) {
          _activeReframeReferenceId = null;
        }
      });
    }
    if (draft == null) return;
    final detail = await _detail;
    final reference =
        detail.references.where((item) => item.id == referenceId).firstOrNull;
    if (reference == null) return;
    await _repository!.updateReference(reference.copyWith(frame: draft));
  }

  void _openViewer(
    List<Photo> photos,
    int index,
    ConceptReference reference,
  ) {
    if (photos.isEmpty) return;
    final cameraContext = CameraReferenceContext(
      conceptId: _concept.id,
      referenceId: reference.id,
      photoId: photos[index].id,
      sourcePath: _pathFor(photos[index]),
      initialFrame: CameraReferenceFrame(
        cropLeft: reference.frame.cropLeft,
        cropTop: reference.frame.cropTop,
        cropRight: reference.frame.cropRight,
        cropBottom: reference.frame.cropBottom,
        scale: reference.frame.scale,
        offsetX: reference.frame.offsetX,
        offsetY: reference.frame.offsetY,
      ),
    );
    showPhotoViewerOverlay(
      context,
      widget.viewerBuilder?.call(photos, index) ??
          widget.cameraViewerBuilder?.call(photos, index, cameraContext) ??
          PhotoViewerScreen(
            photos: photos,
            initialIndex: index,
            cameraReferenceContext: cameraContext,
          ),
    );
  }

  void _openCameraWithoutReference() {
    if (!isMobilePlatform) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const CameraViewfinderScreen()),
    );
  }

  Future<void> _openEditor() async {
    final builder = widget.editorBuilder;
    if (builder == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => builder(_concept)),
    );
    final refreshed = await _repository!.getConcept(_concept.id);
    if (!mounted || refreshed == null) return;
    setState(() {
      _concept = refreshed;
      _activeTabKey = refreshed.lastActiveTabKey;
      _detail = _load(_repository!);
    });
  }

  Future<void> _openCanvas(String tabKey) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConceptCanvasScreen(concept: _concept, tabKey: tabKey),
      ),
    );
    if (!mounted) return;
    final reloaded = _load(_repository!);
    setState(() {
      _detail = reloaded;
    });
  }

  Future<void> _removeReference(ConceptReference reference) async {
    await _repository!.removeReference(reference.id);
    if (!mounted) return;
    final reloaded = _load(_repository!);
    setState(() {
      _detail = reloaded;
    });
  }

  Future<void> _replaceReference(
    ConceptReference reference,
    List<Photo> photos,
  ) async {
    final candidate = await showModalBottomSheet<Photo>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _ReplacementPhotoPicker(photos: photos),
    );
    if (candidate == null || !mounted) return;
    try {
      await _repository!
          .replaceUnavailableReferencePhoto(reference.id, candidate.id);
      if (!mounted) return;
      final reloaded = _load(_repository!);
      setState(() {
        _detail = reloaded;
      });
    } on StateError {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('This reference can no longer be replaced.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ConceptDetailData>(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('Could not load this Concept.')),
          );
        }
        final stored = snapshot.data!;
        final detail = _todoOverrides.isEmpty
            ? stored
            : _ConceptDetailData(
                references: stored.references,
                tabs: stored.tabs,
                todos: stored.todos
                    .map((todo) => _todoOverrides[todo.id] ?? todo)
                    .toList(growable: false),
              );
        return BlocBuilder<PhotoBloc, PhotoState>(
          builder: (context, photoState) {
            final allPhotos =
                photoState is PhotoLoaded ? photoState.photos : const <Photo>[];
            final entries = _resolvedEntries(detail.references, allPhotos);
            return Scaffold(
              body: Stack(
                children: [
                  _ConceptScrollView(
                    concept: _concept,
                    detail: detail,
                    activeTabKey: _validatedActiveTabKey(detail.tabs),
                    showCompletedTodos: _showCompletedTodos,
                    entries: entries,
                    onOpenPhoto: _openViewer,
                    onEdit: widget.editorBuilder == null ? null : _openEditor,
                    onRemoveReference: _removeReference,
                    onReplaceReference: (reference) =>
                        _replaceReference(reference, allPhotos),
                    onSelectTab: (key) => _selectTab(key, detail.tabs),
                    onCreateTab: _createTab,
                    onDeleteTab: _deleteTab,
                    onToggleTodo: _toggleTodo,
                    onAssignReferenceToTab: _assignReferenceToTab,
                    onAddReferenceToTodo: _addReferenceToTodo,
                    interactionMode: _interactionMode,
                    selectedReferenceIds: _selectedReferenceIds,
                    onSetInteractionMode: _setInteractionMode,
                    onToggleSelection: _toggleSelection,
                    onMoveReferenceToTarget: _moveReferenceToTarget,
                    activeReframeReferenceId: _activeReframeReferenceId,
                    reframeDrafts: _reframeDrafts,
                    onBeginReframe: _beginReframe,
                    onUpdateReframe: _updateReframe,
                    onCommitReframe: _commitReframe,
                    onOpenCanvas: _openCanvas,
                    onOpenCamera: _openCameraWithoutReference,
                    tabScrollController: _tabScrollController,
                    tabStripKey: _tabStripKey,
                    onMoveDragUpdate: _autoScrollTabsForDrag,
                    onToggleCompleted: () => setState(
                      () => _showCompletedTodos = !_showCompletedTodos,
                    ),
                    referenceImageBuilder: widget.referenceImageBuilder,
                  ),
                  if (_selectedReferenceIds.isNotEmpty)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 0,
                      child: _ConceptSelectionActions(
                        onClear: _clearSelection,
                        onAddToTodo: _addSelectedToTodo,
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  String _validatedActiveTabKey(List<ConceptTab> tabs) {
    final valid = _activeTabKey == ConceptTabKey.all ||
        _activeTabKey == ConceptTabKey.todo ||
        tabs.any((tab) => ConceptTabKey.named(tab.id) == _activeTabKey);
    if (valid) return _activeTabKey;
    // This covers a deleted tab from another open screen without writing while
    // build is in progress. The next user tab action persists the fallback.
    return ConceptTabKey.all;
  }
}

class _ConceptScrollView extends StatelessWidget {
  const _ConceptScrollView({
    required this.concept,
    required this.detail,
    required this.activeTabKey,
    required this.showCompletedTodos,
    required this.entries,
    required this.onOpenPhoto,
    required this.onEdit,
    required this.onRemoveReference,
    required this.onReplaceReference,
    required this.onSelectTab,
    required this.onCreateTab,
    required this.onDeleteTab,
    required this.onToggleTodo,
    required this.onAssignReferenceToTab,
    required this.onAddReferenceToTodo,
    required this.interactionMode,
    required this.selectedReferenceIds,
    required this.onSetInteractionMode,
    required this.onToggleSelection,
    required this.onMoveReferenceToTarget,
    required this.activeReframeReferenceId,
    required this.reframeDrafts,
    required this.onBeginReframe,
    required this.onUpdateReframe,
    required this.onCommitReframe,
    required this.onOpenCanvas,
    required this.onOpenCamera,
    required this.tabScrollController,
    required this.tabStripKey,
    required this.onMoveDragUpdate,
    required this.onToggleCompleted,
    required this.referenceImageBuilder,
  });

  final Concept concept;
  final _ConceptDetailData detail;
  final String activeTabKey;
  final bool showCompletedTodos;
  final List<_ConceptReferenceEntry> entries;
  final void Function(
    List<Photo> photos,
    int index,
    ConceptReference reference,
  ) onOpenPhoto;
  final VoidCallback? onEdit;
  final Future<void> Function(ConceptReference reference) onRemoveReference;
  final Future<void> Function(ConceptReference reference) onReplaceReference;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;
  final Future<void> Function(ConceptTodo todo) onToggleTodo;
  final Future<void> Function(ConceptReference reference, String? tabId)
      onAssignReferenceToTab;
  final Future<void> Function(ConceptReference reference) onAddReferenceToTodo;
  final _ConceptInteractionMode interactionMode;
  final Set<String> selectedReferenceIds;
  final ValueChanged<_ConceptInteractionMode> onSetInteractionMode;
  final ValueChanged<ConceptReference> onToggleSelection;
  final Future<void> Function(ConceptReference reference, _MoveTarget target)
      onMoveReferenceToTarget;
  final String? activeReframeReferenceId;
  final Map<String, NormalizedFrame> reframeDrafts;
  final ValueChanged<ConceptReference> onBeginReframe;
  final void Function(ConceptReference reference, NormalizedFrame frame)
      onUpdateReframe;
  final Future<void> Function(String referenceId) onCommitReframe;
  final ValueChanged<String> onOpenCanvas;
  final VoidCallback onOpenCamera;
  final ScrollController tabScrollController;
  final GlobalKey tabStripKey;
  final ValueChanged<Offset> onMoveDragUpdate;
  final VoidCallback onToggleCompleted;
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final width = MediaQuery.sizeOf(context).width;
    final sidePadding = width > 900 ? (width - 840) / 2 : 16.0;

    final tabData = _tabData(detail, activeTabKey);
    final visibleEntries = _entriesForTab(
      entries,
      tabData,
      showCompletedTodos: showCompletedTodos,
    );
    final visiblePhotos = visibleEntries
        .where((entry) => entry.isAvailable)
        .map((entry) => entry.photo!)
        .toList(growable: false);
    final completedCount = detail.todos.where((todo) => todo.isDone).length;
    final content = CustomScrollView(
      key: const Key('concept-detail-scroll'),
      slivers: [
        SliverAppBar(
          key: const Key('concept-compact-header'),
          pinned: true,
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 0,
          title: Text(
            '${concept.title} · ${entries.length}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (isMobilePlatform)
              IconButton(
                key: const Key('open-temporary-concept-camera'),
                tooltip: 'Open camera',
                onPressed: onOpenCamera,
                icon: const Icon(Icons.camera_alt_outlined),
              ),
            _HeaderModeButton(
              buttonKey: const Key('concept-move-mode'),
              label: 'Move',
              icon: Icons.drive_file_move_outline,
              selected: interactionMode == _ConceptInteractionMode.move,
              onPressed: () =>
                  onSetInteractionMode(_ConceptInteractionMode.move),
            ),
            _HeaderModeButton(
              buttonKey: const Key('concept-reframe-mode'),
              label: 'Reframe',
              icon: Icons.crop,
              selected: interactionMode == _ConceptInteractionMode.reframe,
              onPressed: () =>
                  onSetInteractionMode(_ConceptInteractionMode.reframe),
            ),
            TextButton(
              key: const Key('edit-concept'),
              onPressed: onEdit,
              child: const Text('Edit Concept'),
            ),
          ],
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePadding, 16, sidePadding, 8),
          sliver: SliverToBoxAdapter(
            child: KeyedSubtree(
              key: const Key('concept-intro'),
              child: _ConceptIntro(
                concept: concept,
                onOpenCanvas: () => onOpenCanvas(activeTabKey),
              ),
            ),
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _TabsHeaderDelegate(
            tabs: detail.tabs,
            sidePadding: sidePadding,
            activeTabKey: activeTabKey,
            onSelectTab: onSelectTab,
            onCreateTab: onCreateTab,
            onDeleteTab: onDeleteTab,
            onMoveReferenceToTarget: onMoveReferenceToTarget,
            scrollController: tabScrollController,
            stripKey: tabStripKey,
          ),
        ),
        if (activeTabKey == ConceptTabKey.todo)
          SliverToBoxAdapter(
            child: _TodoControls(
              completedCount: completedCount,
              showCompleted: showCompletedTodos,
              onToggle: onToggleCompleted,
              sidePadding: sidePadding,
            ),
          ),
        if (visibleEntries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyReferences(
              key: Key(activeTabKey == ConceptTabKey.todo
                  ? 'concept-empty-todo'
                  : 'concept-empty-references'),
              colors: colors,
              message: activeTabKey == ConceptTabKey.todo
                  ? 'No to-do references here.'
                  : 'No references yet.',
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePadding, 12, sidePadding, 32),
            sliver: SliverMasonryGrid.count(
              key: const Key('concept-reference-masonry'),
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childCount: visibleEntries.length,
              itemBuilder: (context, index) {
                final entry = visibleEntries[index];
                final photo = entry.photo;
                // A To-do relation is intentionally a separate Concept
                // entity. Its completion UI only exists in the To-do tab;
                // All and named tabs remain clean reference galleries.
                final todo = activeTabKey == ConceptTabKey.todo
                    ? tabData.todoByReferenceId[entry.reference.id]
                    : null;
                return _ReferenceCard(
                  key: Key('concept-reference-${entry.reference.id}'),
                  entry: entry,
                  height: _cardHeightFor(index),
                  onTap: !entry.isAvailable
                      ? null
                      : () => onOpenPhoto(
                            visiblePhotos,
                            visiblePhotos.indexWhere(
                              (candidate) => candidate.id == photo!.id,
                            ),
                            entry.reference,
                          ),
                  // Image.file may fail after a source passed the filesystem
                  // check, so recovery callbacks must also reach errorBuilder.
                  onRemove: () => onRemoveReference(entry.reference),
                  onReplace: () => onReplaceReference(entry.reference),
                  todo: todo,
                  onToggleTodo: todo == null ? null : () => onToggleTodo(todo),
                  tabs: detail.tabs,
                  onAssignToTab: (tabId) =>
                      onAssignReferenceToTab(entry.reference, tabId),
                  onAddToTodo: todo == null
                      ? () => onAddReferenceToTodo(entry.reference)
                      : null,
                  interactionMode: interactionMode,
                  isSelected: selectedReferenceIds.contains(entry.reference.id),
                  selectionActive: selectedReferenceIds.isNotEmpty,
                  onSelect: () => onToggleSelection(entry.reference),
                  onMoveFallback: () => _showMoveToTabSheet(
                    context,
                    reference: entry.reference,
                    tabs: detail.tabs,
                    onMove: onMoveReferenceToTarget,
                  ),
                  reframeActive: activeReframeReferenceId == entry.reference.id,
                  anotherReframeActive: activeReframeReferenceId != null &&
                      activeReframeReferenceId != entry.reference.id,
                  onDismissAnotherReframe: activeReframeReferenceId == null
                      ? null
                      : () => onCommitReframe(activeReframeReferenceId!),
                  reframeFrame: reframeDrafts[entry.reference.id] ??
                      entry.reference.frame,
                  onBeginReframe: () => onBeginReframe(entry.reference),
                  onUpdateReframe: (frame) =>
                      onUpdateReframe(entry.reference, frame),
                  onCommitReframe: () => onCommitReframe(entry.reference.id),
                  onMoveDragUpdate: onMoveDragUpdate,
                  imageBuilder: referenceImageBuilder,
                );
              },
            ),
          ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: activeReframeReferenceId == null
          ? null
          : () => unawaited(onCommitReframe(activeReframeReferenceId!)),
      child: Stack(
        children: [
          content,
          if (activeReframeReferenceId != null)
            const IgnorePointer(
              child: ColoredBox(color: Color(0x24000000)),
            ),
        ],
      ),
    );
  }

  double _cardHeightFor(int index) {
    // Stable differing card heights create the fixed, two-column masonry
    // rhythm without reading full-size source images during layout.
    return switch (index % 5) {
      0 => 248,
      1 => 170,
      2 => 214,
      3 => 284,
      _ => 192,
    };
  }
}

class _ConceptIntro extends StatelessWidget {
  const _ConceptIntro({required this.concept, required this.onOpenCanvas});

  final Concept concept;
  final VoidCallback onOpenCanvas;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final meta = <Widget>[
      if (concept.shootDate != null)
        _MetaItem(
          icon: Icons.calendar_today_outlined,
          label: DateFormat.yMMMMd().format(concept.shootDate!),
        ),
      if (concept.location?.trim().isNotEmpty ?? false)
        _MetaItem(
          icon: Icons.location_on_outlined,
          label: concept.location!.trim(),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ConceptCoverImage(concept: concept),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          concept.title,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        if (concept.shortBrief.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            concept.shortBrief,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: colors.subtle,
                  height: 1.35,
                ),
          ),
        ],
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 14, runSpacing: 8, children: meta),
        ],
        if (concept.shootNotes.trim().isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            concept.shootNotes,
            style: TextStyle(color: colors.subtle, height: 1.35),
          ),
        ],
        const SizedBox(height: 16),
        const ShootMemoReaderCard(),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text(
                'References',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            TextButton.icon(
              key: const Key('concept-open-canvas'),
              onPressed: onOpenCanvas,
              icon: const Icon(Icons.dashboard_outlined, size: 18),
              label: const Text('Canvas'),
            ),
          ],
        ),
      ],
    );
  }
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: context.appThemeColors.subtle),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: context.appThemeColors.subtle)),
      ],
    );
  }
}

class _TabsHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _TabsHeaderDelegate({
    required this.tabs,
    required this.sidePadding,
    required this.activeTabKey,
    required this.onSelectTab,
    required this.onCreateTab,
    required this.onDeleteTab,
    required this.onMoveReferenceToTarget,
    required this.scrollController,
    required this.stripKey,
  });

  final List<ConceptTab> tabs;
  final double sidePadding;
  final String activeTabKey;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;
  final Future<void> Function(ConceptReference reference, _MoveTarget target)
      onMoveReferenceToTarget;
  final ScrollController scrollController;
  final GlobalKey stripKey;

  @override
  double get minExtent => 52;

  @override
  double get maxExtent => 52;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final colors = context.appThemeColors;
    return Material(
      color: colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: KeyedSubtree(
          key: const Key('concept-sticky-tabs'),
          child: ListView(
            key: stripKey,
            controller: scrollController,
            padding: EdgeInsets.symmetric(horizontal: sidePadding, vertical: 8),
            scrollDirection: Axis.horizontal,
            children: [
              _ConceptTabDropTarget(
                target: const _MoveTarget.removeFromTab(),
                acceptsMove: false,
                onMoveReferenceToTarget: onMoveReferenceToTarget,
                child: _ConceptTabChip(
                  label: 'All',
                  selected: activeTabKey == ConceptTabKey.all,
                  onTap: () => onSelectTab(ConceptTabKey.all),
                ),
              ),
              const SizedBox(width: 8),
              _ConceptTabDropTarget(
                target: const _MoveTarget.todo(),
                onMoveReferenceToTarget: onMoveReferenceToTarget,
                child: _ConceptTabChip(
                  label: 'To-do',
                  selected: activeTabKey == ConceptTabKey.todo,
                  onTap: () => onSelectTab(ConceptTabKey.todo),
                ),
              ),
              for (final tab in tabs) ...[
                const SizedBox(width: 8),
                _ConceptTabDropTarget(
                  target: _MoveTarget.tab(tab.id),
                  onMoveReferenceToTarget: onMoveReferenceToTarget,
                  child: _ConceptTabChip(
                    label: tab.name,
                    selected: activeTabKey == ConceptTabKey.named(tab.id),
                    onTap: () => onSelectTab(ConceptTabKey.named(tab.id)),
                    onLongPress: () => onDeleteTab(tab),
                  ),
                ),
              ],
              const SizedBox(width: 6),
              IconButton(
                key: const Key('concept-add-tab'),
                tooltip: 'New tab',
                onPressed: onCreateTab,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_TabsHeaderDelegate oldDelegate) =>
      oldDelegate.tabs != tabs ||
      oldDelegate.sidePadding != sidePadding ||
      oldDelegate.activeTabKey != activeTabKey ||
      oldDelegate.scrollController != scrollController ||
      oldDelegate.stripKey != stripKey;
}

/// Drop targets are deliberately also available through the Move to tab…
/// fallback from a card. This keeps a long Concept usable when a target tab
/// is outside the horizontally visible strip (or with a keyboard/screen
/// reader) without stealing the gallery's scroll gesture.
class _ConceptTabDropTarget extends StatelessWidget {
  const _ConceptTabDropTarget({
    required this.child,
    required this.target,
    required this.onMoveReferenceToTarget,
    this.acceptsMove = true,
  });

  final Widget child;
  final _MoveTarget target;
  final bool acceptsMove;
  final Future<void> Function(ConceptReference reference, _MoveTarget target)
      onMoveReferenceToTarget;

  @override
  Widget build(BuildContext context) => DragTarget<ConceptReference>(
        onWillAcceptWithDetails: (details) => acceptsMove,
        onAcceptWithDetails: (details) => onMoveReferenceToTarget(
          details.data,
          target,
        ),
        builder: (context, candidates, _) => AnimatedScale(
          scale: candidates.isEmpty ? 1 : 1.06,
          duration: const Duration(milliseconds: 120),
          child: child,
        ),
      );
}

class _ConceptTabChip extends StatelessWidget {
  const _ConceptTabChip({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label tab',
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected
                ? colors.accent.withValues(alpha: 0.16)
                : colors.surfaceAlt,
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.65)
                  : colors.border,
            ),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.accent : colors.subtle,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReferenceCard extends StatefulWidget {
  const _ReferenceCard({
    super.key,
    required this.entry,
    required this.height,
    required this.onTap,
    required this.onRemove,
    required this.onReplace,
    required this.todo,
    required this.onToggleTodo,
    required this.tabs,
    required this.onAssignToTab,
    required this.onAddToTodo,
    required this.imageBuilder,
    required this.interactionMode,
    required this.isSelected,
    required this.selectionActive,
    required this.onSelect,
    required this.onMoveFallback,
    required this.reframeActive,
    required this.anotherReframeActive,
    required this.onDismissAnotherReframe,
    required this.reframeFrame,
    required this.onBeginReframe,
    required this.onUpdateReframe,
    required this.onCommitReframe,
    required this.onMoveDragUpdate,
  });

  final _ConceptReferenceEntry entry;
  final double height;
  final VoidCallback? onTap;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;
  final ConceptTodo? todo;
  final Future<void> Function()? onToggleTodo;
  final List<ConceptTab> tabs;
  final Future<void> Function(String? tabId) onAssignToTab;
  final Future<void> Function()? onAddToTodo;
  final Widget Function(Photo photo, Widget unavailable)? imageBuilder;
  final _ConceptInteractionMode interactionMode;
  final bool isSelected;
  final bool selectionActive;
  final VoidCallback onSelect;
  final VoidCallback onMoveFallback;
  final bool reframeActive;
  final bool anotherReframeActive;
  final Future<void> Function()? onDismissAnotherReframe;
  final NormalizedFrame reframeFrame;
  final VoidCallback onBeginReframe;
  final ValueChanged<NormalizedFrame> onUpdateReframe;
  final Future<void> Function() onCommitReframe;
  final ValueChanged<Offset> onMoveDragUpdate;

  @override
  State<_ReferenceCard> createState() => _ReferenceCardState();
}

class _ReferenceCardState extends State<_ReferenceCard> {
  late double _gestureStartScale;
  late double _gestureStartOffsetX;
  late double _gestureStartOffsetY;
  late Offset _gestureStartFocal;

  void _startReframeGesture(ScaleStartDetails details) {
    _gestureStartScale = widget.reframeFrame.scale;
    _gestureStartOffsetX = widget.reframeFrame.offsetX;
    _gestureStartOffsetY = widget.reframeFrame.offsetY;
    _gestureStartFocal = details.focalPoint;
  }

  void _updateReframeGesture(ScaleUpdateDetails details, Size size) {
    widget.onUpdateReframe(NormalizedFrame.validated(
      cropLeft: widget.reframeFrame.cropLeft,
      cropTop: widget.reframeFrame.cropTop,
      cropRight: widget.reframeFrame.cropRight,
      cropBottom: widget.reframeFrame.cropBottom,
      scale: (_gestureStartScale * details.scale).clamp(1.0, 4.0).toDouble(),
      offsetX: (_gestureStartOffsetX +
              (details.focalPoint.dx - _gestureStartFocal.dx) /
                  (size.width / 2))
          .clamp(-1.0, 1.0)
          .toDouble(),
      offsetY: (_gestureStartOffsetY +
              (details.focalPoint.dy - _gestureStartFocal.dy) /
                  (size.height / 2))
          .clamp(-1.0, 1.0)
          .toDouble(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final photo = widget.entry.photo;
    final unavailable = _UnavailableReference(
      colors: colors,
      onRemove: widget.onRemove,
      onReplace: widget.onReplace,
    );
    final effectiveTap = widget.reframeActive
        ? () => unawaited(widget.onCommitReframe())
        : widget.anotherReframeActive
            ? () => unawaited(
                widget.onDismissAnotherReframe?.call() ?? Future<void>.value())
            : widget.interactionMode == _ConceptInteractionMode.select &&
                    widget.selectionActive
                ? widget.onSelect
                : widget.onTap;
    final card = Semantics(
      button: widget.entry.isAvailable,
      label:
          widget.entry.isAvailable ? 'Open reference' : 'Unavailable reference',
      child: Material(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: widget.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                key: Key('open-concept-reference-${widget.entry.reference.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: effectiveTap,
                onLongPress: widget.interactionMode ==
                        _ConceptInteractionMode.select
                    ? widget.onSelect
                    : widget.interactionMode == _ConceptInteractionMode.reframe
                        ? widget.onBeginReframe
                        : null,
                onDoubleTap: widget.reframeActive
                    ? () => widget.onUpdateReframe(NormalizedFrame.identity())
                    : null,
                onScaleStart:
                    widget.reframeActive ? _startReframeGesture : null,
                onScaleUpdate: widget.reframeActive
                    ? (details) => _updateReframeGesture(
                          details,
                          Size(
                            (MediaQuery.sizeOf(context).width - 40) / 2,
                            widget.height,
                          ),
                        )
                    : null,
                child: !widget.entry.isAvailable
                    ? unavailable
                    : widget.imageBuilder?.call(photo!, unavailable) ??
                        _FramedReferenceImage(
                          key: Key(
                              'concept-reference-frame-${widget.entry.reference.id}'),
                          photo: photo!,
                          frame: widget.reframeFrame,
                          unavailable: unavailable,
                        ),
              ),
              if (widget.reframeActive)
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.fromBorderSide(
                        BorderSide(color: Color(0xFF45A8EE), width: 3),
                      ),
                    ),
                  ),
                ),
              if (widget.isSelected)
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.fromBorderSide(
                        BorderSide(color: Color(0xFF45A8EE), width: 3),
                      ),
                    ),
                  ),
                ),
              if (widget.interactionMode == _ConceptInteractionMode.move &&
                  widget.entry.isAvailable)
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: IconButton(
                    key: Key('move-reference-${widget.entry.reference.id}'),
                    tooltip: 'Move to tab…',
                    onPressed: widget.onMoveFallback,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.48),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.drive_file_move_outline),
                  ),
                ),
              AnimatedOpacity(
                opacity: widget.todo?.isDone ?? false ? 1 : 0,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                child: const IgnorePointer(
                  child: ColoredBox(color: Color(0x99000000)),
                ),
              ),
              if (widget.todo != null)
                Positioned(
                  right: 6,
                  top: 6,
                  child: Semantics(
                    button: true,
                    label: widget.todo!.isDone
                        ? 'Mark to-do not done'
                        : 'Mark to-do done',
                    child: IconButton(
                      key: Key('concept-todo-done-${widget.todo!.id}'),
                      tooltip: widget.todo!.isDone ? 'Mark not done' : 'Done',
                      onPressed: widget.onToggleTodo,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.48),
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(
                        widget.todo!.isDone
                            ? Icons.check_circle
                            : Icons.check_circle_outline,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 4,
                top: 4,
                child: Semantics(
                  button: true,
                  label: 'Reference actions',
                  child: IconButton(
                    key: Key(
                        'concept-reference-actions-${widget.entry.reference.id}'),
                    tooltip: 'Reference actions',
                    onPressed: () => _showReferenceActions(
                      context,
                      reference: widget.entry.reference,
                      tabs: widget.tabs,
                      hasTodo: widget.todo != null,
                      onAssignToTab: widget.onAssignToTab,
                      onAddToTodo: widget.onAddToTodo,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.48),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (widget.interactionMode != _ConceptInteractionMode.move ||
        !widget.entry.isAvailable) {
      return card;
    }
    return LongPressDraggable<ConceptReference>(
      data: widget.entry.reference,
      onDragUpdate: (details) =>
          widget.onMoveDragUpdate(details.globalPosition),
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(
          width: 132,
          height: widget.height * .55,
          child: Opacity(
            opacity: .82,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.file(File(_pathFor(photo!)), fit: BoxFit.cover),
            ),
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: .35, child: card),
      child: card,
    );
  }
}

class _UnavailableReference extends StatelessWidget {
  const _UnavailableReference({
    required this.colors,
    this.onRemove,
    this.onReplace,
  });

  final AppThemeColors colors;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, color: colors.subtle),
            const SizedBox(height: 8),
            Text('Unavailable', style: TextStyle(color: colors.subtle)),
            if (onReplace != null)
              TextButton(
                key: const Key('replace-unavailable-reference'),
                onPressed: onReplace,
                child: const Text('Replace'),
              ),
            if (onRemove != null)
              TextButton(
                key: const Key('remove-unavailable-reference'),
                onPressed: onRemove,
                child: const Text('Remove'),
              ),
          ],
        ),
      );
}

/// Applies only ConceptReference presentation metadata. The source [Photo]
/// remains untouched, while a persisted normalized frame produces the same
/// crop on every card size and device.
class _FramedReferenceImage extends StatelessWidget {
  const _FramedReferenceImage({
    super.key,
    required this.photo,
    required this.frame,
    required this.unavailable,
  });

  final Photo photo;
  final NormalizedFrame frame;
  final Widget unavailable;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final cropWidth = frame.cropRight - frame.cropLeft;
          final cropHeight = frame.cropBottom - frame.cropTop;
          final cropScale =
              1 / (cropWidth < cropHeight ? cropWidth : cropHeight);
          final cropCenterX = (frame.cropLeft + frame.cropRight - 1) * .5;
          final cropCenterY = (frame.cropTop + frame.cropBottom - 1) * .5;
          return ClipRect(
            child: Transform.translate(
              offset: Offset(
                (frame.offsetX + cropCenterX) * constraints.maxWidth * .5,
                (frame.offsetY + cropCenterY) * constraints.maxHeight * .5,
              ),
              child: Transform.scale(
                key: const Key('concept-reference-frame-transform'),
                scale: frame.scale * cropScale,
                child: Image.file(
                  File(_pathFor(photo)),
                  fit: BoxFit.cover,
                  cacheWidth: 480,
                  errorBuilder: (_, __, ___) => unavailable,
                ),
              ),
            ),
          );
        },
      );
}

Future<void> _showReferenceActions(
  BuildContext context, {
  required ConceptReference reference,
  required List<ConceptTab> tabs,
  required bool hasTodo,
  required Future<void> Function(String? tabId) onAssignToTab,
  required Future<void> Function()? onAddToTodo,
}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: _ReferenceActionsSheet(
          reference: reference,
          tabs: tabs,
          hasTodo: hasTodo,
          onAssignToTab: onAssignToTab,
          onAddToTodo: onAddToTodo,
        ),
      ),
    );

class _ReferenceActionsSheet extends StatelessWidget {
  const _ReferenceActionsSheet({
    required this.reference,
    required this.tabs,
    required this.hasTodo,
    required this.onAssignToTab,
    required this.onAddToTodo,
  });

  final ConceptReference reference;
  final List<ConceptTab> tabs;
  final bool hasTodo;
  final Future<void> Function(String? tabId) onAssignToTab;
  final Future<void> Function()? onAddToTodo;

  Future<void> _assign(BuildContext context, String? tabId) async {
    await onAssignToTab(tabId);
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _addToTodo(BuildContext context) async {
    await onAddToTodo?.call();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('Reference actions')),
          if (onAddToTodo != null)
            ListTile(
              key: Key('add-reference-to-todo-${reference.id}'),
              leading: const Icon(Icons.check_circle_outline),
              title: const Text('Add to To-do'),
              onTap: () => _addToTodo(context),
            )
          else if (hasTodo)
            const ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('Already in To-do'),
            ),
          if (tabs.isNotEmpty) ...[
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Assign to tab'),
              ),
            ),
            for (final tab in tabs)
              ListTile(
                key: Key('assign-reference-${reference.id}-to-${tab.id}'),
                leading: Icon(reference.tabId == tab.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off),
                title: Text(tab.name),
                onTap: () => _assign(context, tab.id),
              ),
            if (reference.tabId != null)
              ListTile(
                key: Key('remove-reference-${reference.id}-from-tab'),
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Remove from tab'),
                onTap: () => _assign(context, null),
              ),
          ],
          const SizedBox(height: 8),
        ],
      );
}

class _EmptyReferences extends StatelessWidget {
  const _EmptyReferences({
    super.key,
    required this.colors,
    required this.message,
  });

  final AppThemeColors colors;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.collections_outlined, size: 40, color: colors.subtle),
              const SizedBox(height: 12),
              Text(message),
              const SizedBox(height: 6),
              Text(
                'Add photos from Refma Gallery to start shaping this shoot.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.subtle),
              ),
            ],
          ),
        ),
      );
}

class _ConceptDetailData {
  const _ConceptDetailData({
    required this.references,
    required this.tabs,
    required this.todos,
  });

  final List<ConceptReference> references;
  final List<ConceptTab> tabs;
  final List<ConceptTodo> todos;
}

class _TabData {
  const _TabData({required this.key, required this.todoByReferenceId});

  final String key;
  final Map<String, ConceptTodo> todoByReferenceId;
}

_TabData _tabData(_ConceptDetailData detail, String activeTabKey) {
  final todoByReferenceId = {
    for (final todo in detail.todos) todo.referenceId: todo,
  };
  return _TabData(key: activeTabKey, todoByReferenceId: todoByReferenceId);
}

List<_ConceptReferenceEntry> _entriesForTab(
  List<_ConceptReferenceEntry> all,
  _TabData tab, {
  required bool showCompletedTodos,
}) {
  if (tab.key == ConceptTabKey.all) return all;
  if (tab.key == ConceptTabKey.todo) {
    final byId = {for (final entry in all) entry.reference.id: entry};
    final visible = tab.todoByReferenceId.values
        .where((todo) => showCompletedTodos || !todo.isDone)
        .toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    return visible
        .map((todo) => byId[todo.referenceId])
        .whereType<_ConceptReferenceEntry>()
        .toList(growable: false);
  }
  if (!tab.key.startsWith('tab:')) return all;
  final id = tab.key.substring(4);
  return all
      .where((entry) => entry.reference.tabId == id)
      .toList(growable: false);
}

class _TodoControls extends StatelessWidget {
  const _TodoControls({
    required this.completedCount,
    required this.showCompleted,
    required this.onToggle,
    required this.sidePadding,
  });

  final int completedCount;
  final bool showCompleted;
  final VoidCallback onToggle;
  final double sidePadding;

  @override
  Widget build(BuildContext context) {
    if (completedCount == 0) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(sidePadding, 10, sidePadding, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('concept-toggle-completed-todos'),
          onPressed: onToggle,
          icon: Icon(showCompleted
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined),
          label: Text(showCompleted
              ? 'Hide completed ($completedCount)'
              : 'Show completed ($completedCount)'),
        ),
      ),
    );
  }
}

class _ConceptReferenceEntry {
  const _ConceptReferenceEntry({required this.reference, required this.photo});

  final ConceptReference reference;
  final Photo? photo;

  bool get isAvailable =>
      photo != null &&
      !reference.isOrphaned &&
      File(_pathFor(photo!)).existsSync();
}

class _ReplacementPhotoPicker extends StatelessWidget {
  const _ReplacementPhotoPicker({required this.photos});

  final List<Photo> photos;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              const ListTile(title: Text('Replace reference')),
              Expanded(
                child: photos.isEmpty
                    ? const Center(child: Text('Your Gallery is empty.'))
                    : ListView.builder(
                        itemCount: photos.length,
                        itemBuilder: (_, index) {
                          final photo = photos[index];
                          return ListTile(
                            title: Text(photo.fileName),
                            onTap: () => Navigator.of(context).pop(photo),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
}

List<_ConceptReferenceEntry> _resolvedEntries(
  List<ConceptReference> references,
  List<Photo> photos,
) {
  final byId = {for (final photo in photos) photo.id: photo};
  final sorted = List<ConceptReference>.of(references)
    ..sort((a, b) => a.order.compareTo(b.order));
  return sorted
      .map((reference) => _ConceptReferenceEntry(
            reference: reference,
            photo: reference.isOrphaned ? null : byId[reference.photoId],
          ))
      .toList(growable: false);
}

String _pathFor(Photo photo) => photo.isStoredInApp
    ? PhotoPathHelper().getFullPath(photo.fileName)
    : photo.path;

enum _ConceptInteractionMode { select, move, reframe }

/// A move target is intentionally not just a nullable tab id: dropping on
/// To-do creates a checklist relation and must never clear a named-tab
/// assignment. All is deliberately absent because it is an aggregate, not a
/// destination.
class _MoveTarget {
  const _MoveTarget.tab(this.tabId) : isTodo = false;
  const _MoveTarget.todo()
      : tabId = null,
        isTodo = true;
  const _MoveTarget.removeFromTab()
      : tabId = null,
        isTodo = false;

  final String? tabId;
  final bool isTodo;
}

class _HeaderModeButton extends StatelessWidget {
  const _HeaderModeButton({
    required this.buttonKey,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final Key buttonKey;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return IconButton(
      key: buttonKey,
      tooltip: selected ? '$label mode on' : label,
      isSelected: selected,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: selected ? colors.accent : colors.subtle,
        backgroundColor: selected
            ? colors.accent.withValues(alpha: .18)
            : Colors.transparent,
        side: selected
            ? BorderSide(color: colors.accent.withValues(alpha: .58))
            : null,
      ),
      icon: Icon(icon),
    );
  }
}

class _ConceptSelectionActions extends StatelessWidget {
  const _ConceptSelectionActions({
    required this.onClear,
    required this.onAddToTodo,
  });

  final VoidCallback onClear;
  final Future<void> Function() onAddToTodo;

  @override
  Widget build(BuildContext context) => MobileMultiSelectBar(
        actions: [
          IconButton(
            tooltip: 'Cancel selection',
            onPressed: onClear,
            icon: const Icon(Iconsax.close_circle, color: Colors.white),
          ),
          IconButton(
            tooltip: 'Add selected to To-do',
            onPressed: () => unawaited(onAddToTodo()),
            icon: const Icon(Iconsax.task_square, color: Colors.white),
          ),
        ],
      );
}

Future<void> _showMoveToTabSheet(
  BuildContext context, {
  required ConceptReference reference,
  required List<ConceptTab> tabs,
  required Future<void> Function(ConceptReference reference, _MoveTarget target)
      onMove,
}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => _MoveToTabSheet(
        reference: reference,
        tabs: tabs,
        onMove: onMove,
      ),
    );

class _MoveToTabSheet extends StatefulWidget {
  const _MoveToTabSheet({
    required this.reference,
    required this.tabs,
    required this.onMove,
  });

  final ConceptReference reference;
  final List<ConceptTab> tabs;
  final Future<void> Function(ConceptReference reference, _MoveTarget target)
      onMove;

  @override
  State<_MoveToTabSheet> createState() => _MoveToTabSheetState();
}

class _MoveToTabSheetState extends State<_MoveToTabSheet> {
  String _query = '';

  Future<void> _move(_MoveTarget target) async {
    await widget.onMove(widget.reference, target);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final visibleTabs = widget.tabs
        .where((tab) => tab.name.toLowerCase().contains(_query.toLowerCase()))
        .toList(growable: false);
    return SafeArea(
      child: SizedBox(
        height: 460,
        child: Column(
          children: [
            const ListTile(
              title: Text('Move to tab'),
              subtitle: Text('Drag to a visible tab or search every tab here.'),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: const Key('move-to-tab-search'),
                autofocus: true,
                onChanged: (value) => setState(() => _query = value),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search tabs',
                ),
              ),
            ),
            ListTile(
              key: Key('move-reference-${widget.reference.id}-to-todo'),
              leading: const Icon(Icons.check_circle_outline),
              title: const Text('To-do'),
              subtitle: const Text('Copies this reference into the checklist'),
              onTap: () => _move(const _MoveTarget.todo()),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final tab in visibleTabs)
                    ListTile(
                      key: Key(
                          'move-reference-${widget.reference.id}-to-${tab.id}'),
                      leading: const Icon(Icons.drive_file_move_outline),
                      title: Text(tab.name),
                      onTap: () => _move(_MoveTarget.tab(tab.id)),
                    ),
                  if (visibleTabs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('No matching tabs')),
                    ),
                  if (widget.reference.tabId != null)
                    ListTile(
                      key: Key(
                          'remove-reference-${widget.reference.id}-from-tab-move'),
                      leading: const Icon(Icons.remove_circle_outline),
                      title: const Text('Remove from tab'),
                      onTap: () => _move(const _MoveTarget.removeFromTab()),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReframeDialog extends StatefulWidget {
  const _ReframeDialog({required this.photo, required this.initialFrame});

  final Photo photo;
  final NormalizedFrame initialFrame;

  @override
  State<_ReframeDialog> createState() => _ReframeDialogState();
}

class _ReframeDialogState extends State<_ReframeDialog> {
  final FocusNode _keyboardFocusNode = FocusNode(debugLabel: 'concept-reframe');
  late double _cropLeft;
  late double _cropTop;
  late double _cropRight;
  late double _cropBottom;
  late double _scale;
  late double _offsetX;
  late double _offsetY;
  late double _gestureStartScale;
  late double _gestureStartOffsetX;
  late double _gestureStartOffsetY;

  @override
  void initState() {
    super.initState();
    _restoreInitial();
  }

  void _restoreInitial() {
    _cropLeft = widget.initialFrame.cropLeft;
    _cropTop = widget.initialFrame.cropTop;
    _cropRight = widget.initialFrame.cropRight;
    _cropBottom = widget.initialFrame.cropBottom;
    _scale = widget.initialFrame.scale;
    _offsetX = widget.initialFrame.offsetX;
    _offsetY = widget.initialFrame.offsetY;
    _gestureStartScale = _scale;
    _gestureStartOffsetX = _offsetX;
    _gestureStartOffsetY = _offsetY;
  }

  void _resetToIdentity() {
    final identity = NormalizedFrame.identity();
    _cropLeft = identity.cropLeft;
    _cropTop = identity.cropTop;
    _cropRight = identity.cropRight;
    _cropBottom = identity.cropBottom;
    _scale = identity.scale;
    _offsetX = identity.offsetX;
    _offsetY = identity.offsetY;
    _gestureStartScale = _scale;
    _gestureStartOffsetX = _offsetX;
    _gestureStartOffsetY = _offsetY;
  }

  @override
  void dispose() {
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
    } else if (event.logicalKey == LogicalKeyboardKey.enter) {
      Navigator.of(context).pop(_frame);
    } else if (event.logicalKey == LogicalKeyboardKey.keyR) {
      setState(_resetToIdentity);
    } else if (event.logicalKey == LogicalKeyboardKey.add ||
        event.logicalKey == LogicalKeyboardKey.equal) {
      setState(() => _scale = (_scale + .1).clamp(1.0, 4.0));
    } else if (event.logicalKey == LogicalKeyboardKey.minus) {
      setState(() => _scale = (_scale - .1).clamp(1.0, 4.0));
    } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      setState(() => _offsetX = (_offsetX - .1).clamp(-1.0, 1.0));
    } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      setState(() => _offsetX = (_offsetX + .1).clamp(-1.0, 1.0));
    } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _offsetY = (_offsetY - .1).clamp(-1.0, 1.0));
    } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _offsetY = (_offsetY + .1).clamp(-1.0, 1.0));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  NormalizedFrame get _frame => NormalizedFrame.validated(
        cropLeft: _cropLeft,
        cropTop: _cropTop,
        cropRight: _cropRight,
        cropBottom: _cropBottom,
        scale: _scale,
        offsetX: _offsetX,
        offsetY: _offsetY,
      );

  @override
  Widget build(BuildContext context) => Focus(
        autofocus: true,
        focusNode: _keyboardFocusNode,
        onKeyEvent: _onKeyEvent,
        child: AlertDialog(
          title: const Text('Reframe'),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
          content: SizedBox(
            width: 300,
            height: 260,
            child: Column(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: LayoutBuilder(
                      builder: (context, constraints) => Listener(
                        onPointerSignal: (event) {
                          if (event is PointerScrollEvent) {
                            setState(() {
                              _scale = (_scale +
                                      (event.scrollDelta.dy < 0 ? .1 : -.1))
                                  .clamp(1.0, 4.0);
                            });
                          }
                        },
                        child: GestureDetector(
                          key: const Key('concept-reframe-viewport'),
                          behavior: HitTestBehavior.opaque,
                          onScaleStart: (_) {
                            _gestureStartScale = _scale;
                            _gestureStartOffsetX = _offsetX;
                            _gestureStartOffsetY = _offsetY;
                          },
                          onScaleUpdate: (details) => setState(() {
                            _scale = (_gestureStartScale * details.scale)
                                .clamp(1.0, 4.0);
                            // Offset values are normalized against the fixed card
                            // viewport, so the persisted frame is resolution- and
                            // device-independent. Extra pan is clamped by domain.
                            _offsetX = (_gestureStartOffsetX +
                                    details.focalPointDelta.dx /
                                        (constraints.maxWidth / 2))
                                .clamp(-1.0, 1.0);
                            _offsetY = (_gestureStartOffsetY +
                                    details.focalPointDelta.dy /
                                        (constraints.maxHeight / 2))
                                .clamp(-1.0, 1.0);
                          }),
                          child: ClipRect(
                            child: Transform.translate(
                              offset: Offset(
                                _offsetX * constraints.maxWidth * .25,
                                _offsetY * constraints.maxHeight * .25,
                              ),
                              child: Transform.scale(
                                scale: _scale,
                                child: Image.file(
                                  File(_pathFor(widget.photo)),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      const ColoredBox(
                                    color: Color(0xFF24262B),
                                    child:
                                        Center(child: Icon(Icons.broken_image)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                const Text('Pinch to zoom, drag to position'),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      key: const Key('concept-reframe-zoom-out'),
                      tooltip: 'Zoom out',
                      onPressed: () => setState(() {
                        _scale = (_scale - .1).clamp(1.0, 4.0);
                      }),
                      icon: const Icon(Icons.remove),
                    ),
                    IconButton(
                      key: const Key('concept-reframe-zoom-in'),
                      tooltip: 'Zoom in',
                      onPressed: () => setState(() {
                        _scale = (_scale + .1).clamp(1.0, 4.0);
                      }),
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const Key('concept-reframe-reset'),
              onPressed: () => setState(_resetToIdentity),
              child: const Text('Reset'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('concept-reframe-done'),
              onPressed: () => Navigator.of(context).pop(_frame),
              child: const Text('Done'),
            ),
          ],
        ),
      );
}
