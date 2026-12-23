import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:image_size_getter/file_input.dart';
import 'package:image_size_getter/image_size_getter.dart' as image_size;
import 'package:path/path.dart' as p;
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/collage_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_drag_payload.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_reorder.dart';
import 'package:photographers_reference_app/src/presentation/helpers/folders_helpers.dart';
import 'package:photographers_reference_app/src/presentation/helpers/images_helpers.dart';
import 'package:photographers_reference_app/src/presentation/helpers/tags_helpers.dart';
import 'package:photographers_reference_app/src/presentation/screens/camera_viewfinder_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_desktop_workspace.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_info_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_list_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_workspace_layout.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_gallery_context_menu.dart';
import 'package:photographers_reference_app/src/presentation/widgets/mobile_multi_select_bar.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_picker_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_view_overlay.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:photographers_reference_app/src/services/navigation_history_service.dart';
import 'package:photographers_reference_app/src/services/drag_drop_import_service.dart';
import 'package:photographers_reference_app/src/services/window_service.dart';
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
    this.desktopWorkspaceOverride,
    this.addPhotosLauncher,
    this.onCreateConcept,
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

  /// Test seam for exercising mobile navigation on a desktop test host.
  final bool? desktopWorkspaceOverride;

  /// Test/embed seam. Production leaves this null and uses the existing full
  /// [PhotoPickerWidget] import flow.
  final VoidCallback? addPhotosLauncher;

  /// Desktop sibling list uses the same editor flow as the Concepts screen.
  final VoidCallback? onCreateConcept;

  @override
  State<ConceptDetailScreen> createState() => _ConceptDetailScreenState();
}

class _ConceptDetailScreenState extends State<ConceptDetailScreen> {
  late Future<_ConceptDetailData> _detail;
  late Concept _concept;
  ConceptRepository? _repository;
  Future<List<Concept>>? _conceptList;
  String _activeTabKey = ConceptTabKey.all;
  bool _showCompletedTodos = false;
  bool _gallerySortDescending = false;
  _ConceptInteractionMode _interactionMode = _ConceptInteractionMode.select;
  final Set<String> _selectedReferenceIds = <String>{};
  final Map<String, ConceptTodo> _todoOverrides = <String, ConceptTodo>{};
  final Map<String, NormalizedFrame> _reframeDrafts =
      <String, NormalizedFrame>{};
  final Map<String, NormalizedFrame> _persistedReframeOverrides =
      <String, NormalizedFrame>{};
  final Map<String, List<String>> _referenceOrderOverrides =
      <String, List<String>>{};
  String? _activeReframeReferenceId;
  final ScrollController _pageScrollController = ScrollController();
  final ScrollController _tabScrollController = ScrollController();
  final PageController _surfacePageController = PageController();
  int _surfacePageIndex = 0;
  final GlobalKey _tabStripKey = GlobalKey(debugLabel: 'concept-sticky-tabs');
  int _tabTransitionDirection = 1;
  Timer? _canvasHandoffTimer;
  ConceptReferenceDragSession? _canvasDragSession;
  final Map<String, Future<Collage>> _canvasCollages =
      <String, Future<Collage>>{};
  String _canvasTabKey = ConceptTabKey.all;
  bool _canvasEdgeDragArmed = false;
  bool _canvasDragHandoffInProgress = false;
  Future<void> _conceptSaveTail = Future<void>.value();
  bool _canvasFullscreen = false;
  DragDropImportService? _importService;

  @override
  void initState() {
    super.initState();
    _concept = widget.concept;
    _activeTabKey = _concept.lastActiveTabKey;
    _canvasTabKey = _concept.canvasSourceFor(_concept.lastActiveTabKey);
    try {
      _importService = context.read<DragDropImportService>()
        ..registerConceptHandler(_addPhotosToConcept);
    } on ProviderNotFoundException {
      // Concept detail can be embedded in focused widget tests.
    }
  }

  void _openSettings() {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: .7),
      builder: (_) => const SettingsDialog(appVersion: null),
    );
  }

  PreferredSizeWidget _desktopTopBar(Widget paneControls) {
    final navigation = NavigationHistoryService.instance;
    return MacosTopBar(
      // Concept Detail mirrors the standalone collage: it does not own the
      // global library navigation sidebar.
      onToggleSidebar: () {},
      onOpenNewWindow: () {
        WindowService.openWindow(
          route: '/concepts',
          args: const {},
          title: 'Refma - ${_concept.title}',
        );
      },
      onBack: () {
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        } else {
          navigation.goBack(context);
        }
      },
      onForward: () => navigation.goForward(context),
      canGoBack: true,
      canGoForward: true,
      onUpload: () => Navigator.of(context).push<void>(
        PageRouteBuilder<void>(
          pageBuilder: (_, __, ___) => const UploadScreen(),
          transitionsBuilder: (_, __, ___, child) => child,
        ),
      ),
      onAllPhotos: () => Navigator.pushNamed(context, '/all_photos'),
      onCollages: () => Navigator.pushNamed(context, '/my_collages'),
      onConcepts: () => Navigator.pushNamed(context, '/concepts'),
      onTags: () => Navigator.pushNamed(context, '/all_tags'),
      onSettings: _openSettings,
      title: _concept.title,
      centerActions: paneControls,
    );
  }

  Widget _desktopShell(
    Widget paneControls,
    Widget workspace, {
    bool fullscreen = false,
  }) {
    return Scaffold(
      appBar: fullscreen ? null : _desktopTopBar(paneControls),
      body: Row(
        children: [
          Expanded(
            key: const Key('concept-workspace-shell-body'),
            child: workspace,
          ),
        ],
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= context.read<ConceptRepository>();
    _conceptList ??= _repository!.getConcepts();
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
    final orderedKeys = <String>[
      ConceptTabKey.all,
      ConceptTabKey.todo,
      ...tabs.map((tab) => ConceptTabKey.named(tab.id)),
    ];
    final previousKey = _activeTabKey;
    final previousConcept = _concept;
    final updated = _concept.copyWith(lastActiveTabKey: nextKey);
    setState(() {
      _tabTransitionDirection =
          orderedKeys.indexOf(nextKey) >= orderedKeys.indexOf(previousKey)
              ? 1
              : -1;
      _concept = updated;
      _activeTabKey = nextKey;
      _selectedReferenceIds.clear();
    });
    try {
      await _repository!.saveConcept(updated);
    } catch (_) {
      if (!mounted || _activeTabKey != nextKey) return;
      setState(() {
        _concept = previousConcept;
        _activeTabKey = previousKey;
      });
    }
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
              'Shot list links are kept.',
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

  Future<void> _addReferencesToTodo(
    List<ConceptReference> references, {
    required bool consumeSelection,
  }) async {
    if (references.isEmpty) return;
    final detail = await _detail;
    final existing = detail.todos.map((todo) => todo.referenceId).toSet();
    final referenceIds = references.map((reference) => reference.id).toSet();
    var order = detail.todos.length;
    for (final reference in detail.references) {
      if (!referenceIds.contains(reference.id) ||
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
      if (consumeSelection) _selectedReferenceIds.clear();
      _detail = _load(_repository!);
    });
  }

  Future<void> _executeConceptReferenceAction(
    _ConceptReferenceAction action,
    List<_ConceptReferenceEntry> entries, {
    required bool consumeSelection,
  }) async {
    if (entries.isEmpty) return;
    final references =
        entries.map((entry) => entry.reference).toList(growable: false);
    final photos = entries
        .where((entry) => entry.isAvailable)
        .map((entry) => entry.photo!)
        .toList(growable: false);

    switch (action) {
      case _ConceptReferenceAction.view:
        if (photos.isNotEmpty) {
          final firstPhotoId = photos.first.id;
          final firstEntry = entries.firstWhere(
            (entry) => entry.photo?.id == firstPhotoId,
          );
          _openViewer(photos, 0, firstEntry.reference);
        }
        return;
      case _ConceptReferenceAction.tags:
        if (photos.isEmpty) return;
        final changed =
            await TagsHelpers.showAddTagToImagesDialog(context, photos);
        if (changed && mounted && consumeSelection) _clearSelection();
        return;
      case _ConceptReferenceAction.folder:
        if (photos.isEmpty) return;
        final changed =
            await FoldersHelpers.showAddToFolderDialog(context, photos);
        if (changed && mounted && consumeSelection) _clearSelection();
        return;
      case _ConceptReferenceAction.shotList:
        await _addReferencesToTodo(
          references,
          consumeSelection: consumeSelection,
        );
        return;
      case _ConceptReferenceAction.removeFromCurrentTab:
        await _removeReferencesFromCurrentTab(
          references,
          consumeSelection: consumeSelection,
        );
        return;
      case _ConceptReferenceAction.share:
        if (photos.isEmpty) return;
        final shared = await ImagesHelpers.sharePhotos(context, photos);
        if (shared && mounted && consumeSelection) _clearSelection();
        return;
      case _ConceptReferenceAction.removeFromConcept:
        await _confirmRemoveReferencesFromConcept(
          references,
          consumeSelection: consumeSelection,
        );
        return;
    }
  }

  Future<bool> _confirmRemoveReferencesFromConcept(
    List<ConceptReference> references, {
    required bool consumeSelection,
  }) async {
    if (references.isEmpty) return false;
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Remove from Concept?'),
            content: Text(
              references.length == 1
                  ? 'This photo will be removed from this Concept only. '
                      'The original remains in All Photos, folders and other Concepts.'
                  : 'These ${references.length} photos will be removed from this '
                      'Concept only. The originals remain in All Photos, folders '
                      'and other Concepts.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(
                  'Remove from Concept',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return false;

    // Keep the existing repository cascade for each reference. Running these
    // serially avoids racing the order normalisation performed by
    // removeReference after every deletion.
    for (final reference in references) {
      await _repository!.removeReference(reference.id);
    }
    final refreshed = await _repository!.getConcept(_concept.id);
    if (!mounted || refreshed == null) return false;
    setState(() {
      _concept = refreshed;
      _detail = _load(_repository!);
      if (consumeSelection) _selectedReferenceIds.clear();
    });
    return true;
  }

  /// Removes only the membership that makes a reference visible in the active
  /// tab. A Concept reference and its source Photo deliberately stay intact.
  Future<void> _removeReferencesFromCurrentTab(
    List<ConceptReference> references, {
    required bool consumeSelection,
  }) async {
    if (references.isEmpty || _activeTabKey == ConceptTabKey.all) return;
    await _repository!.moveReferencesBetweenTabs(
      _concept.id,
      _activeTabKey,
      ConceptTabKey.all,
      references.map((reference) => reference.id).toList(growable: false),
    );
    if (!mounted) return;
    setState(() {
      if (consumeSelection) _selectedReferenceIds.clear();
      _detail = _load(_repository!);
    });
  }

  Future<void> _showConceptReferenceContextMenu(
    List<_ConceptReferenceEntry> entries,
    Offset globalPosition, {
    required bool consumeSelection,
  }) async {
    final hasPhotos = entries.any((entry) => entry.isAvailable);
    final detail = await _detail;
    if (!mounted) return;
    final choice = await ConceptGalleryContextMenu.showReferenceActions(
      context: context,
      globalPosition: globalPosition,
      tabs: detail.tabs,
      currentTabKey: _activeTabKey,
      hasPhotos: hasPhotos,
    );
    if (choice == null || !mounted) return;
    if (choice.command == ConceptGalleryMenuCommand.addToTab ||
        choice.command == ConceptGalleryMenuCommand.moveToTab) {
      final destination = choice.destinationKey;
      if (destination == null) return;
      final referenceIds = entries
          .map((entry) => entry.reference.id)
          .toSet()
          .toList(growable: false);
      if (choice.command == ConceptGalleryMenuCommand.addToTab) {
        await _repository!.addReferencesToTab(
          _concept.id,
          destination,
          referenceIds,
        );
      } else {
        await _repository!.moveReferencesBetweenTabs(
          _concept.id,
          _activeTabKey,
          destination,
          referenceIds,
        );
      }
      if (!mounted) return;
      setState(() {
        if (consumeSelection) _selectedReferenceIds.clear();
        _detail = _load(_repository!);
      });
      return;
    }
    final action = switch (choice.command) {
      ConceptGalleryMenuCommand.view => _ConceptReferenceAction.view,
      ConceptGalleryMenuCommand.tags => _ConceptReferenceAction.tags,
      ConceptGalleryMenuCommand.folder => _ConceptReferenceAction.folder,
      ConceptGalleryMenuCommand.share => _ConceptReferenceAction.share,
      ConceptGalleryMenuCommand.removeFromConcept =>
        _ConceptReferenceAction.removeFromConcept,
      ConceptGalleryMenuCommand.removeFromCurrentTab =>
        _ConceptReferenceAction.removeFromCurrentTab,
      ConceptGalleryMenuCommand.addToTab ||
      ConceptGalleryMenuCommand.moveToTab =>
        null,
    };
    if (action == null) return;
    await _executeConceptReferenceAction(
      action,
      entries,
      consumeSelection: consumeSelection,
    );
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

  void _handleReferenceDragUpdate(
    List<ConceptReference> references,
    Offset globalPosition,
  ) {
    _canvasDragSession?.update(globalPosition);
    _autoScrollTabsForDrag(globalPosition);
    final size = MediaQuery.sizeOf(context);
    final atRightEdge = globalPosition.dx >= size.width - 40 &&
        globalPosition.dy >= 0 &&
        globalPosition.dy <= size.height;
    if (!atRightEdge) {
      _cancelCanvasHandoffTimer();
      return;
    }
    if (!_canvasEdgeDragArmed) {
      setState(() => _canvasEdgeDragArmed = true);
    }
    _canvasHandoffTimer ??= Timer(const Duration(milliseconds: 260), () {
      _canvasHandoffTimer = null;
      unawaited(
        _openCanvasFromDrag(references, _activeTabKey, globalPosition),
      );
    });
  }

  void _finishReferenceDrag() {
    _cancelCanvasHandoffTimer();
    _canvasDragSession?.finish();
  }

  void _finishSurfacePointerDrag(PointerEvent event) {
    _canvasDragSession?.update(event.position);
    _finishReferenceDrag();
  }

  void _cancelCanvasHandoffTimer() {
    _canvasHandoffTimer?.cancel();
    _canvasHandoffTimer = null;
    if (_canvasEdgeDragArmed && mounted) {
      setState(() => _canvasEdgeDragArmed = false);
    }
  }

  Future<void> _openCanvasFromDrag(
    List<ConceptReference> references,
    String tabKey,
    Offset globalPosition,
  ) async {
    if (_canvasDragHandoffInProgress || references.isEmpty || !mounted) return;
    _canvasDragHandoffInProgress = true;
    final session = ConceptReferenceDragSession(references, globalPosition);
    _cancelCanvasHandoffTimer();
    setState(() {
      _canvasDragSession = session;
    });
    if (!mounted || !_surfacePageController.hasClients) {
      _canvasDragHandoffInProgress = false;
      return;
    }
    await _surfacePageController.animateToPage(
      1,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    _canvasDragHandoffInProgress = false;
  }

  void _beginDesktopCanvasDrag(
    ConceptReferenceDragPayload payload,
    Offset globalPosition,
  ) {
    final references = payload.references;
    if (references.isEmpty) return;
    final current = _canvasDragSession;
    if (current != null) {
      current.update(globalPosition);
      return;
    }
    setState(() {
      _canvasDragSession = ConceptReferenceDragSession(
        references,
        globalPosition,
        sourceDisplaySizes: payload.sourceDisplaySizes,
        sourceDragAnchor: payload.sourceDragAnchor,
      );
    });
  }

  void _completeDesktopCanvasDrag(Offset globalPosition) {
    _canvasDragSession?.update(globalPosition);
    _canvasDragSession?.finish();
    _canvasDragSession = null;
  }

  void _cancelDesktopCanvasDrag() {
    final session = _canvasDragSession;
    if (session == null) return;
    session.cancel();
    setState(() => _canvasDragSession = null);
  }

  Future<void> _showCanvasPage(String tabKey) async {
    if (!mounted) return;
    if (!mounted || !_surfacePageController.hasClients) return;
    await _surfacePageController.animateToPage(
      1,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _showReferencesPage() async {
    if (!_surfacePageController.hasClients) return;
    await _surfacePageController.animateToPage(
      0,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _setCanvasSourceForActiveTab(
      {required bool useOwnCanvas}) async {
    final tabKey = _activeTabKey;
    if (tabKey == ConceptTabKey.all) return;
    final sources = Map<String, String>.of(_concept.canvasSourceByTabKey);
    if (useOwnCanvas) {
      sources.remove(tabKey);
    } else {
      sources[tabKey] = ConceptTabKey.all;
    }
    final updated = _concept.copyWith(
      canvasSourceByTabKey: sources,
      updatedAt: DateTime.now(),
    );
    setState(() {
      _concept = updated;
    });
    await _repository!.saveConcept(updated);
  }

  String _canvasCollageId(String tabKey) =>
      'concept-collage:${_concept.id}:$tabKey';

  Future<Collage> _loadCanvasCollage(String tabKey) async {
    // The desktop quick list may still hold the Concept instance that opened
    // this route. Always resolve the durable aggregate before hydrating the
    // Canvas so a switch away/back cannot resurrect a stale viewport.
    final durable = await _repository?.getConcept(_concept.id);
    final embedded =
        durable?.canvasCollages[tabKey] ?? _concept.canvasCollages[tabKey];
    if (embedded != null) return embedded;

    final id = _canvasCollageId(tabKey);
    try {
      final repository = context.read<CollageBloc>().collageRepository;
      final existing = await repository.getCollage(id);
      if (existing != null) {
        await _saveEmbeddedCanvas(tabKey, existing);
        try {
          await repository.deleteCollage(id);
        } catch (_) {
          // The embedded copy is already durable. A stale legacy record is
          // harmless and can be cleaned up on a later launch.
        }
        return existing;
      }
    } catch (_) {
      // Widget tests and lightweight embeds may omit collage persistence.
    }
    final detail = await _detail;
    final now = DateTime.now();
    return Collage(
      id: id,
      title: '${_concept.title} · ${_canvasTitleForTab(tabKey, detail.tabs)}',
      backgroundColorValue: Colors.black.toARGB32(),
      items: <CollageItem>[],
      dateCreated: now,
      dateUpdated: now,
    );
  }

  Future<void> _saveEmbeddedCanvas(String tabKey, Collage snapshot) {
    // Reopening a hidden Canvas pane must never reuse the original Future
    // captured before autosave. Keep the in-memory source in step with the
    // latest viewport immediately; the durable normalized snapshot replaces
    // it once repository persistence finishes.
    _canvasCollages[tabKey] = Future<Collage>.value(snapshot);
    final completion = Completer<void>();
    _conceptSaveTail = _conceptSaveTail.then((_) async {
      final durable = await _repository!.getConcept(_concept.id) ?? _concept;
      final allowedPhotoIds = (await _repository!.getReferences(_concept.id))
          .map((reference) => reference.photoId)
          .toSet();
      final allowedItems = snapshot.items
          .where(
            (item) =>
                item.photoId == null || allowedPhotoIds.contains(item.photoId),
          )
          .toList(growable: false);
      final persisted = Collage(
        id: _canvasCollageId(tabKey),
        title:
            '${durable.title} · ${_canvasTitleForTab(tabKey, (await _detail).tabs)}',
        backgroundColorValue: snapshot.backgroundColorValue,
        backgroundTextureId: snapshot.backgroundTextureId,
        backgroundTextureOpacity: snapshot.backgroundTextureOpacity,
        items: allowedItems,
        dateCreated: snapshot.dateCreated,
        dateUpdated: snapshot.dateUpdated,
        canvasOffsetX: snapshot.canvasOffsetX,
        canvasOffsetY: snapshot.canvasOffsetY,
        canvasScale: snapshot.canvasScale,
        viewZones: snapshot.viewZones,
        drawingStrokes: snapshot.drawingStrokes,
        textItems: snapshot.textItems,
      );
      final canvases = Map<String, Collage>.of(durable.canvasCollages)
        ..[tabKey] = persisted;
      final updated = durable.copyWith(
        canvasCollages: canvases,
        updatedAt: DateTime.now(),
      );
      await _repository!.saveConcept(updated);
      if (mounted) {
        setState(() {
          _concept = updated;
          _conceptList = _repository!.getConcepts();
          _canvasCollages[tabKey] = Future<Collage>.value(persisted);
        });
      }
      completion.complete();
    }).catchError((Object error, StackTrace stackTrace) {
      if (!completion.isCompleted) completion.completeError(error, stackTrace);
    });
    return completion.future;
  }

  Future<List<Photo>> _addPhotosToConcept(List<Photo> photos) async {
    if (photos.isEmpty) return const <Photo>[];
    final uniquePhotos = <Photo>[];
    final seenPhotoIds = <String>{};
    for (final photo in photos) {
      if (seenPhotoIds.add(photo.id)) uniquePhotos.add(photo);
    }
    final detail = await _detail;
    final existingByPhotoId = <String, ConceptReference>{
      for (final reference in detail.references) reference.photoId: reference,
    };
    var order = detail.references.length;
    final references = <ConceptReference>[
      for (final photo in uniquePhotos)
        existingByPhotoId[photo.id] ??
            ConceptReference(
              id: const Uuid().v4(),
              conceptId: _concept.id,
              photoId: photo.id,
              order: order++,
            ),
    ];
    final persisted = await _repository!.addReferencesAtomically(references);
    if (_activeTabKey != ConceptTabKey.all) {
      await _repository!.transferReferencesToTab(
        _concept.id,
        _activeTabKey,
        persisted.map((reference) => reference.id).toList(growable: false),
      );
    }
    await _synchronizeAddedPhotos(uniquePhotos);
    if (mounted) {
      setState(() {
        _detail = _load(_repository!);
      });
    }
    return uniquePhotos;
  }

  /// Ensures the viewer's photo has a Concept reference without changing an
  /// existing reference's named-tab membership. Gallery import intentionally
  /// keeps using [_addPhotosToConcept], whose active-tab assignment is part of
  /// that flow's contract.
  Future<void> _ensurePhotosInConceptForCanvas(List<Photo> photos) async {
    if (photos.isEmpty) return;
    final unique = <Photo>[];
    final seen = <String>{};
    for (final photo in photos) {
      if (seen.add(photo.id)) unique.add(photo);
    }
    final detail = await _detail;
    final existing =
        detail.references.map((reference) => reference.photoId).toSet();
    var order = detail.references.length;
    final missing = unique
        .where((photo) => !existing.contains(photo.id))
        .map(
          (photo) => ConceptReference(
            id: const Uuid().v4(),
            conceptId: _concept.id,
            photoId: photo.id,
            // Safe fallback for a photo first introduced from Canvas: it is
            // visible in All, but is not silently assigned to a named tab.
            order: order++,
          ),
        )
        .toList(growable: false);
    if (missing.isNotEmpty) {
      await _repository!.addReferencesAtomically(missing);
      await _synchronizeAddedPhotos(unique);
      if (mounted) setState(() => _detail = _load(_repository!));
    }
  }

  Future<bool> _removePhotoFromConceptViewer(Photo photo) async {
    final detail = await _detail;
    final reference =
        detail.references.where((item) => item.photoId == photo.id).firstOrNull;
    if (reference == null) return false;
    return _confirmRemoveReferencesFromConcept(
      <ConceptReference>[reference],
      consumeSelection: false,
    );
  }

  Future<void> _addPhotoToCurrentConceptCollage(Photo photo) async {
    // The viewer is concept-scoped: unlike the generic photo viewer this is
    // deliberately never allowed to choose another collage.
    // Capture the independent Canvas target before awaiting. Changing the
    // Gallery tab while this is in progress must not redirect the instance.
    final tabKey = _canvasTabKey;
    await _ensurePhotosInConceptForCanvas(<Photo>[photo]);
    final canvas = await _loadCanvasCollage(tabKey);
    if (canvas.items.any((item) => item.photoId == photo.id)) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Photo is already on this Canvas.')),
        );
      }
      return;
    }
    final maxZ = canvas.items.fold<int>(
      -1,
      (maximum, item) => item.zIndex > maximum ? item.zIndex : maximum,
    );
    final item = CollageItem(
      fileName: photo.fileName,
      photoId: photo.id,
      offsetX: 80.0 + (canvas.items.length % 4) * 48.0,
      offsetY: 80.0 + (canvas.items.length % 4) * 48.0,
      scale: 1,
      rotation: 0,
      baseWidth: 240,
      baseHeight: 240,
      internalOffsetX: 0,
      internalOffsetY: 0,
      brightness: 0,
      saturation: 0,
      temp: 0,
      hue: 0,
      cropRectLeft: 0,
      cropRectTop: 0,
      cropRectRight: 1,
      cropRectBottom: 1,
      zIndex: maxZ + 1,
    );
    final updated = Collage(
      id: canvas.id,
      title: canvas.title,
      backgroundColorValue: canvas.backgroundColorValue,
      backgroundTextureId: canvas.backgroundTextureId,
      backgroundTextureOpacity: canvas.backgroundTextureOpacity,
      items: <CollageItem>[...canvas.items, item],
      dateCreated: canvas.dateCreated,
      dateUpdated: DateTime.now(),
      previewPath: canvas.previewPath,
      isPrivate: canvas.isPrivate,
      canvasOffsetX: canvas.canvasOffsetX,
      canvasOffsetY: canvas.canvasOffsetY,
      canvasScale: canvas.canvasScale,
      viewZones: canvas.viewZones,
      drawingStrokes: canvas.drawingStrokes,
      textItems: canvas.textItems,
    );
    await _saveEmbeddedCanvas(tabKey, updated);
  }

  Future<void> _synchronizeAddedPhotos(List<Photo> photos) async {
    if (!mounted || photos.isEmpty) return;
    final bloc = context.read<PhotoBloc>();
    final requiredIds = photos.map((photo) => photo.id).toSet();
    bool containsAll(PhotoState state) =>
        state is PhotoLoaded &&
        requiredIds.every(
          (id) => state.photos.any((photo) => photo.id == id),
        );
    if (containsAll(bloc.state)) return;
    final synchronized = bloc.stream.firstWhere(containsAll);
    final currentIds = bloc.state is PhotoLoaded
        ? (bloc.state as PhotoLoaded).photos.map((photo) => photo.id).toSet()
        : const <String>{};
    bloc.add(PhotosAdded(
      photos
          .where((photo) => !currentIds.contains(photo.id))
          .toList(growable: false),
    ));
    try {
      await synchronized.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // The durable Photo store is authoritative. A normal LoadPhotos event
      // remains queued, while the Concept refresh must not deadlock the UI.
    }
  }

  void _showAddConceptPhotos() {
    final launcher = widget.addPhotosLauncher;
    if (launcher != null) {
      launcher();
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => FractionallySizedBox(
        widthFactor: 1,
        heightFactor: 1,
        child: DraggablePhotoPickerSheet(
          onPhotoSelected: (result) {
            Navigator.pop(sheetContext);
            unawaited(_addPhotosToConcept(<Photo>[result.photo]));
          },
          onMultiSelectDone: (results) {
            Navigator.pop(sheetContext);
            unawaited(_addPhotosToConcept(
              results.map((result) => result.photo).toList(),
            ));
          },
        ),
      ),
    );
  }

  String _canvasTitleForTab(String tabKey, List<ConceptTab> tabs) {
    if (tabKey == ConceptTabKey.all) return 'All';
    if (tabKey == ConceptTabKey.todo) return 'Shot list';
    if (!tabKey.startsWith('tab:')) return tabKey;
    final tabId = tabKey.substring(4);
    for (final tab in tabs) {
      if (tab.id == tabId) return tab.name;
    }
    return tabId;
  }

  /// Returns physical Canvas identities, not Gallery-tab aliases. Persisted
  /// snapshots are retained in the list even if their tab currently points at
  /// All, so switching a tab's source never hides work the user already made.
  List<String> _availableCanvasKeys(List<ConceptTab> tabs) {
    final keys = <String>{
      ConceptTabKey.all,
      _concept.canvasSourceFor(ConceptTabKey.todo),
      for (final tab in tabs)
        _concept.canvasSourceFor(ConceptTabKey.named(tab.id)),
      ..._concept.canvasCollages.keys,
      ..._canvasCollages.keys,
    };
    return keys.toList(growable: false);
  }

  Widget _canvasPaneHeader(List<ConceptTab> tabs) {
    final keys = _availableCanvasKeys(tabs);
    final title = _canvasTitleForTab(_canvasTabKey, tabs);
    final canSwitch = _canvasDragSession == null && keys.length > 1;
    return Material(
      color: context.appThemeColors.surface,
      child: SizedBox(
        height: 38,
        child: Row(
          children: [
            const SizedBox(width: 12),
            const Icon(Icons.dashboard_outlined, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Canvas · $title',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (keys.length > 1)
              PopupMenuButton<String>(
                key: const Key('concept-canvas-selector'),
                enabled: canSwitch,
                tooltip: canSwitch
                    ? 'Choose Canvas'
                    : 'Finish the current drag before changing Canvas',
                onSelected: (key) => setState(() => _canvasTabKey = key),
                itemBuilder: (context) => [
                  for (final key in keys)
                    CheckedPopupMenuItem<String>(
                      value: key,
                      checked: key == _canvasTabKey,
                      child: Text(_canvasTitleForTab(key, tabs)),
                    ),
                ],
              )
            else
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text('Only Canvas',
                    style: TextStyle(color: context.appThemeColors.subtle)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _importService?.unregisterConceptHandler(_addPhotosToConcept);
    _canvasHandoffTimer?.cancel();
    _canvasDragSession?.cancel();
    _pageScrollController.dispose();
    _tabScrollController.dispose();
    _surfacePageController.dispose();
    super.dispose();
  }

  Future<void> _moveReferencesToTarget(
    List<ConceptReference> references,
    _MoveTarget target,
  ) async {
    if (references.isEmpty) return;
    final targetTabKey = target.isTodo
        ? ConceptTabKey.todo
        : target.tabId == null
            ? ConceptTabKey.all
            : ConceptTabKey.named(target.tabId!);
    await _repository!.transferReferencesToTab(
      _concept.id,
      targetTabKey,
      references.map((reference) => reference.id).toList(growable: false),
    );
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _selectedReferenceIds.clear();
      _detail = _load(_repository!);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          target.isTodo
              ? references.length == 1
                  ? 'Added to Shot list'
                  : '${references.length} references added to Shot list'
              : target.tabId == null
                  ? references.length == 1
                      ? 'Removed from tab'
                      : '${references.length} references removed from tab'
                  : references.length == 1
                      ? 'Moved to tab'
                      : '${references.length} references moved to tab',
        ),
      ),
    );
  }

  Future<void> _reorderReferences(
    List<ConceptReference> draggedReferences,
    String? beforeReferenceId,
    List<ConceptReference> visibleReferences,
    String tabKey,
  ) async {
    if (draggedReferences.isEmpty || visibleReferences.isEmpty) return;
    final scopedReferences =
        await _repository!.getReferencesForTab(_concept.id, tabKey);
    if (scopedReferences.isEmpty) return;
    final reorderedIds = reorderConceptReferenceIds(
      currentOrder: scopedReferences.map((item) => item.id).toList(),
      draggedIds: draggedReferences.map((item) => item.id),
      beforeReferenceId: beforeReferenceId,
    );
    if (sameConceptReferenceOrder(
      reorderedIds,
      scopedReferences.map((item) => item.id).toList(),
    )) {
      return;
    }
    setState(() {
      _selectedReferenceIds.clear();
      _referenceOrderOverrides[tabKey] = reorderedIds;
    });
    try {
      await _repository!.reorderReferences(_concept.id, tabKey, reorderedIds);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _detail = _load(_repository!);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _referenceOrderOverrides.remove(tabKey));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not reorder these photos. Try again.'),
        ),
      );
    }
  }

  void _beginSelectionDrag(ConceptReference reference) {
    if (_selectedReferenceIds.contains(reference.id)) {
      HapticFeedback.mediumImpact();
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _selectedReferenceIds
        ..clear()
        ..add(reference.id);
    });
  }

  void _beginReframe(ConceptReference reference) {
    final previousId = _activeReframeReferenceId;
    if (previousId != null && previousId != reference.id) {
      unawaited(_commitReframe(previousId));
    }
    setState(() {
      _activeReframeReferenceId = reference.id;
      _reframeDrafts.putIfAbsent(
        reference.id,
        () => _persistedReframeOverrides[reference.id] ?? reference.frame,
      );
    });
  }

  void _updateReframe(ConceptReference reference, NormalizedFrame frame) {
    setState(() => _reframeDrafts[reference.id] = frame);
  }

  Future<void> _commitReframe(String referenceId) async {
    final draft = _reframeDrafts.remove(referenceId);
    if (mounted) {
      setState(() {
        if (draft != null) _persistedReframeOverrides[referenceId] = draft;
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
    final frame = _persistedReframeOverrides[reference.id] ?? reference.frame;
    final cameraContext = CameraReferenceContext(
      conceptId: _concept.id,
      referenceId: reference.id,
      photoId: photos[index].id,
      sourcePath: _pathFor(photos[index]),
      initialFrame: CameraReferenceFrame(
        cropLeft: frame.cropLeft,
        cropTop: frame.cropTop,
        cropRight: frame.cropRight,
        cropBottom: frame.cropBottom,
        scale: frame.scale,
        offsetX: frame.offsetX,
        offsetY: frame.offsetY,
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
            onRemoveFromConcept: _removePhotoFromConceptViewer,
            onAddToConceptCollage: _addPhotoToCurrentConceptCollage,
            conceptOverlay: isDesktopPlatform,
          ),
      dimBackground: isDesktopPlatform,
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

  Future<void> _saveConceptFromInfo(Concept updated) async {
    await _repository!.saveConcept(updated);
    if (!mounted) return;
    setState(() {
      _concept = updated;
      _conceptList = _repository!.getConcepts();
    });
  }

  Future<void> _switchDesktopConcept(Concept concept) async {
    if (concept.id == _concept.id) return;
    final durable = await _repository!.getConcept(concept.id) ?? concept;
    if (!mounted) return;
    Navigator.of(context).pushReplacement<void, void>(
      MaterialPageRoute<void>(
        builder: (_) => ConceptDetailScreen(
          concept: durable,
          editorBuilder: widget.editorBuilder,
          viewerBuilder: widget.viewerBuilder,
          cameraViewerBuilder: widget.cameraViewerBuilder,
          referenceImageBuilder: widget.referenceImageBuilder,
          desktopWorkspaceOverride: widget.desktopWorkspaceOverride,
        ),
      ),
    );
  }

  Future<void> _openCanvas(String tabKey) => _showCanvasPage(tabKey);

  Future<void> _removeReference(ConceptReference reference) async {
    await _repository!.removeReference(reference.id);
    final refreshed = await _repository!.getConcept(_concept.id);
    if (!mounted || refreshed == null) return;
    final reloaded = _load(_repository!);
    setState(() {
      _concept = refreshed;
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
        // Repository writes may replace [_detail]. FutureBuilder retains its
        // old data while the replacement resolves, so keep that content on
        // screen rather than flashing a loader and throwing the user back to
        // the top of the Concept.
        if (!snapshot.hasData) {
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
            final conceptPhotosById = <String, Photo>{
              for (final entry in entries)
                if (entry.isAvailable) entry.photo!.id: entry.photo!,
            };
            final conceptPhotos =
                conceptPhotosById.values.toList(growable: false);
            final selectedEntries = entries
                .where((entry) =>
                    _selectedReferenceIds.contains(entry.reference.id))
                .toList(growable: false);
            final useDesktopWorkspace =
                widget.desktopWorkspaceOverride ?? isDesktopPlatform;
            final conceptSurface = Stack(
              children: [
                _ConceptScrollView(
                  concept: _concept,
                  detail: detail,
                  activeTabKey: _validatedActiveTabKey(detail.tabs),
                  showCompletedTodos: _showCompletedTodos,
                  gallerySortDescending: _gallerySortDescending,
                  usesOwnCanvas: _concept.canvasSourceFor(
                        _validatedActiveTabKey(detail.tabs),
                      ) ==
                      _validatedActiveTabKey(detail.tabs),
                  entries: entries,
                  referenceOrderOverrides: _referenceOrderOverrides,
                  onOpenPhoto: _openViewer,
                  onAddPhotos: _showAddConceptPhotos,
                  onToggleGallerySort: () => setState(
                      () => _gallerySortDescending = !_gallerySortDescending),
                  onSetCanvasSourceForActiveTab: _setCanvasSourceForActiveTab,
                  onEdit: !useDesktopWorkspace && widget.editorBuilder != null
                      ? _openEditor
                      : null,
                  onRemoveReference: _removeReference,
                  onReplaceReference: (reference) =>
                      _replaceReference(reference, allPhotos),
                  onSelectTab: (key) => _selectTab(key, detail.tabs),
                  onCreateTab: _createTab,
                  onDeleteTab: _deleteTab,
                  onToggleTodo: _toggleTodo,
                  interactionMode: _interactionMode,
                  selectedReferenceIds: _selectedReferenceIds,
                  onSetInteractionMode: _setInteractionMode,
                  onToggleSelection: _toggleSelection,
                  onClearSelection: _clearSelection,
                  onShowReferenceContextMenu:
                      (menuEntries, globalPosition, consumeSelection) =>
                          _showConceptReferenceContextMenu(
                    menuEntries,
                    globalPosition,
                    consumeSelection: consumeSelection,
                  ),
                  onShowEmptyContextMenu: (globalPosition) =>
                      ConceptGalleryContextMenu.showEmptyGalleryMenu(
                    context: context,
                    globalPosition: globalPosition,
                    onAddPhotos: _showAddConceptPhotos,
                  ),
                  onMoveReferencesToTarget: _moveReferencesToTarget,
                  onReorderReferences: _reorderReferences,
                  onBeginSelectionDrag: _beginSelectionDrag,
                  activeReframeReferenceId: _activeReframeReferenceId,
                  reframeDrafts: _reframeDrafts,
                  persistedReframeFrames: _persistedReframeOverrides,
                  onBeginReframe: _beginReframe,
                  onUpdateReframe: _updateReframe,
                  onCommitReframe: _commitReframe,
                  onOpenCanvas: _openCanvas,
                  onDragToCanvas: (references, globalPosition) => unawaited(
                    _openCanvasFromDrag(
                      references,
                      _validatedActiveTabKey(detail.tabs),
                      globalPosition,
                    ),
                  ),
                  onOpenCamera: _openCameraWithoutReference,
                  pageScrollController: _pageScrollController,
                  tabScrollController: _tabScrollController,
                  tabStripKey: _tabStripKey,
                  onMoveDragUpdate: _handleReferenceDragUpdate,
                  onMoveDragEnd: _finishReferenceDrag,
                  tabTransitionDirection: _tabTransitionDirection,
                  onToggleCompleted: () => setState(
                    () => _showCompletedTodos = !_showCompletedTodos,
                  ),
                  useImmediateDrag: useDesktopWorkspace,
                  showIntro: !useDesktopWorkspace,
                  referenceImageBuilder: widget.referenceImageBuilder,
                ),
                if (_selectedReferenceIds.isNotEmpty)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: 0,
                    child: _ConceptSelectionActions(
                      onClear: _clearSelection,
                      entries: selectedEntries,
                      activeTabKey: _validatedActiveTabKey(detail.tabs),
                      onAction: (action) => _executeConceptReferenceAction(
                        action,
                        selectedEntries,
                        consumeSelection: true,
                      ),
                    ),
                  ),
                if (!useDesktopWorkspace && _selectedReferenceIds.isEmpty)
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: FilledButton.icon(
                      key: const Key('concept-bottom-add-photos'),
                      onPressed: _showAddConceptPhotos,
                      icon: const Icon(Icons.add),
                      label: const Text('Add photos'),
                    ),
                  ),
                if (_canvasEdgeDragArmed)
                  Positioned(
                    key: const Key('concept-canvas-edge-handoff'),
                    top: 0,
                    right: 0,
                    bottom: 0,
                    width: 40,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: context.appThemeColors.text
                              .withValues(alpha: .18),
                          border: Border(
                            left: BorderSide(
                              color: context.appThemeColors.text,
                              width: 2,
                            ),
                          ),
                        ),
                        child: Icon(
                          Icons.chevron_left,
                          color: context.appThemeColors.text,
                        ),
                      ),
                    ),
                  ),
              ],
            );
            final canvasTabKey = _canvasTabKey;
            final canvasFuture = _canvasCollages.putIfAbsent(
              canvasTabKey,
              () => _loadCanvasCollage(canvasTabKey),
            );
            final mobileWorkspace = Listener(
              onPointerUp: _finishSurfacePointerDrag,
              onPointerCancel: _finishSurfacePointerDrag,
              child: PageView(
                key: const Key('concept-surface-pager'),
                controller: _surfacePageController,
                // The Concept page may still be swiped into Canvas, but once
                // Canvas is open every non-edge gesture belongs to the
                // editor (moving photos, panning and drawing).
                physics: _surfacePageIndex == 0
                    ? const PageScrollPhysics()
                    : const NeverScrollableScrollPhysics(),
                onPageChanged: (index) {
                  if (_surfacePageIndex == index) return;
                  setState(() => _surfacePageIndex = index);
                },
                children: [
                  conceptSurface,
                  Stack(
                    children: [
                      Positioned.fill(
                        child: FutureBuilder<Collage>(
                          key: ValueKey(
                            'concept-collage-page-${_concept.id}-$_canvasTabKey',
                          ),
                          future: canvasFuture,
                          builder: (context, collageSnapshot) {
                            if (!collageSnapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            return PhotoCollageWidget(
                              key: ValueKey(
                                'concept-collage-${_concept.id}-$_canvasTabKey',
                              ),
                              photos: const <Photo>[],
                              allPhotos: conceptPhotos,
                              initialCollage: collageSnapshot.data,
                              incomingDrag: _canvasDragSession,
                              onClose: () => unawaited(_showReferencesPage()),
                              embeddedInConcept: true,
                              onEmbeddedChanged: (collage) =>
                                  _saveEmbeddedCanvas(canvasTabKey, collage),
                              onImportedPhotos: _addPhotosToConcept,
                            );
                          },
                        ),
                      ),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: 24,
                        child: _CanvasEdgeBackGesture(
                          onBack: () => unawaited(_showReferencesPage()),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
            if (!useDesktopWorkspace) {
              return Scaffold(body: mobileWorkspace);
            }
            return LayoutBuilder(
              builder: (context, constraints) {
                final canvas = ConceptCanvasDropRegion(
                  onDragEntered: _beginDesktopCanvasDrag,
                  onDragMoved: (position) =>
                      _canvasDragSession?.update(position),
                  onDropped: _completeDesktopCanvasDrag,
                  onDragLeft: _cancelDesktopCanvasDrag,
                  // The editor owns a nested Scaffold and can paint an
                  // oversized transformed Canvas. Keep the Concept-owned
                  // Canvas chrome above that surface instead of relying on a
                  // sibling Column layout: switching to an empty Canvas must
                  // never make its selector unreachable.
                  child: Stack(
                    children: [
                      Positioned.fill(
                        top: 38,
                        child: FutureBuilder<Collage>(
                          key: ValueKey(
                            'concept-desktop-collage-page-${_concept.id}-$_canvasTabKey',
                          ),
                          future: canvasFuture,
                          builder: (context, collageSnapshot) {
                            if (!collageSnapshot.hasData) {
                              return const Center(
                                  child: CircularProgressIndicator());
                            }
                            return PhotoCollageWidget(
                              key: ValueKey(
                                'concept-desktop-collage-${_concept.id}-$_canvasTabKey',
                              ),
                              photos: const <Photo>[],
                              allPhotos: conceptPhotos,
                              initialCollage: collageSnapshot.data,
                              incomingDrag: _canvasDragSession,
                              embeddedInConcept: true,
                              onEmbeddedChanged: (collage) =>
                                  _saveEmbeddedCanvas(canvasTabKey, collage),
                              onImportedPhotos: _addPhotosToConcept,
                              onFullscreenChanged: (fullscreen) {
                                if (_canvasFullscreen == fullscreen) return;
                                setState(() => _canvasFullscreen = fullscreen);
                              },
                            );
                          },
                        ),
                      ),
                      Positioned(
                        key: const Key('concept-canvas-pane-header'),
                        top: 0,
                        left: 0,
                        right: 0,
                        child: _canvasPaneHeader(detail.tabs),
                      ),
                    ],
                  ),
                );
                return ConceptDesktopWorkspace(
                  chromeBuilder: widget.desktopWorkspaceOverride == null
                      ? (_, paneControls, workspace) => _desktopShell(
                            paneControls,
                            workspace,
                            fullscreen: _canvasFullscreen,
                          )
                      : null,
                  concepts: FutureBuilder<List<Concept>>(
                    future: _conceptList,
                    builder: (context, conceptsSnapshot) {
                      if (conceptsSnapshot.hasError) {
                        return Center(
                          child: TextButton.icon(
                            onPressed: () => setState(() {
                              _conceptList = _repository!.getConcepts();
                            }),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Reload Concepts'),
                          ),
                        );
                      }
                      if (!conceptsSnapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }
                      return ConceptListPanel(
                        concepts: conceptsSnapshot.data!,
                        activeConceptId: _concept.id,
                        onSelect: _switchDesktopConcept,
                        onAddConcept: widget.onCreateConcept,
                      );
                    },
                  ),
                  gallery: conceptSurface,
                  canvas: canvas,
                  info: ConceptInfoPanel(
                    concept: _concept,
                    selectedCount: _selectedReferenceIds.length,
                    onSave: _saveConceptFromInfo,
                  ),
                  foregroundPane: _surfacePageIndex == 1
                      ? ConceptWorkspacePane.canvas
                      : ConceptWorkspacePane.gallery,
                );
              },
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

class _CanvasEdgeBackGesture extends StatefulWidget {
  const _CanvasEdgeBackGesture({required this.onBack});

  final VoidCallback onBack;

  @override
  State<_CanvasEdgeBackGesture> createState() => _CanvasEdgeBackGestureState();
}

class ConceptCanvasDropRegion extends StatelessWidget {
  const ConceptCanvasDropRegion({
    super.key,
    required this.child,
    required this.onDragEntered,
    required this.onDragMoved,
    required this.onDropped,
    required this.onDragLeft,
  });

  final Widget child;
  final void Function(ConceptReferenceDragPayload, Offset) onDragEntered;
  final ValueChanged<Offset> onDragMoved;
  final ValueChanged<Offset> onDropped;
  final VoidCallback onDragLeft;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return DragTarget<ConceptReferenceDragPayload>(
      onWillAcceptWithDetails: (details) {
        onDragEntered(details.data, details.offset);
        return true;
      },
      onMove: (details) => onDragMoved(details.offset),
      onAcceptWithDetails: (details) => onDropped(details.offset),
      onLeave: (_) => onDragLeft(),
      builder: (context, candidates, rejected) {
        final active = candidates.isNotEmpty;
        return AnimatedContainer(
          key: const Key('concept-desktop-canvas-drop-region'),
          duration: const Duration(milliseconds: 100),
          foregroundDecoration: BoxDecoration(
            border: Border.all(
              color: active ? colors.text : Colors.transparent,
              width: active ? 2 : 0,
            ),
            color: active ? colors.text.withValues(alpha: .04) : null,
          ),
          child: child,
        );
      },
    );
  }
}

class _CanvasEdgeBackGestureState extends State<_CanvasEdgeBackGesture> {
  double _distance = 0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('concept-canvas-edge-back-gesture'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => _distance = 0,
      onHorizontalDragUpdate: (details) {
        _distance = (_distance + details.delta.dx).clamp(0, 160);
      },
      onHorizontalDragEnd: (details) {
        final velocity = details.primaryVelocity ?? 0;
        if (_distance >= 44 || velocity >= 350) widget.onBack();
        _distance = 0;
      },
      onHorizontalDragCancel: () => _distance = 0,
    );
  }
}

class _ConceptScrollView extends StatelessWidget {
  const _ConceptScrollView({
    required this.concept,
    required this.detail,
    required this.activeTabKey,
    required this.showCompletedTodos,
    required this.gallerySortDescending,
    required this.usesOwnCanvas,
    required this.entries,
    required this.referenceOrderOverrides,
    required this.onOpenPhoto,
    required this.onAddPhotos,
    required this.onToggleGallerySort,
    required this.onSetCanvasSourceForActiveTab,
    required this.onEdit,
    required this.onRemoveReference,
    required this.onReplaceReference,
    required this.onSelectTab,
    required this.onCreateTab,
    required this.onDeleteTab,
    required this.onToggleTodo,
    required this.interactionMode,
    required this.selectedReferenceIds,
    required this.onSetInteractionMode,
    required this.onToggleSelection,
    required this.onClearSelection,
    required this.onShowReferenceContextMenu,
    required this.onShowEmptyContextMenu,
    required this.onMoveReferencesToTarget,
    required this.onReorderReferences,
    required this.onBeginSelectionDrag,
    required this.activeReframeReferenceId,
    required this.reframeDrafts,
    required this.persistedReframeFrames,
    required this.onBeginReframe,
    required this.onUpdateReframe,
    required this.onCommitReframe,
    required this.onOpenCanvas,
    required this.onDragToCanvas,
    required this.onOpenCamera,
    required this.pageScrollController,
    required this.tabScrollController,
    required this.tabStripKey,
    required this.onMoveDragUpdate,
    required this.onMoveDragEnd,
    required this.tabTransitionDirection,
    required this.onToggleCompleted,
    required this.useImmediateDrag,
    required this.showIntro,
    required this.referenceImageBuilder,
  });

  final Concept concept;
  final _ConceptDetailData detail;
  final String activeTabKey;
  final bool showCompletedTodos;
  final bool gallerySortDescending;
  final bool usesOwnCanvas;
  final List<_ConceptReferenceEntry> entries;
  final Map<String, List<String>> referenceOrderOverrides;
  final void Function(
    List<Photo> photos,
    int index,
    ConceptReference reference,
  ) onOpenPhoto;
  final VoidCallback onAddPhotos;
  final VoidCallback onToggleGallerySort;
  final Future<void> Function({required bool useOwnCanvas})
      onSetCanvasSourceForActiveTab;
  final VoidCallback? onEdit;
  final Future<void> Function(ConceptReference reference) onRemoveReference;
  final Future<void> Function(ConceptReference reference) onReplaceReference;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;
  final Future<void> Function(ConceptTodo todo) onToggleTodo;
  final _ConceptInteractionMode interactionMode;
  final Set<String> selectedReferenceIds;
  final ValueChanged<_ConceptInteractionMode> onSetInteractionMode;
  final ValueChanged<ConceptReference> onToggleSelection;
  final VoidCallback onClearSelection;
  final Future<void> Function(
    List<_ConceptReferenceEntry> entries,
    Offset globalPosition,
    bool consumeSelection,
  ) onShowReferenceContextMenu;
  final ValueChanged<Offset> onShowEmptyContextMenu;
  final Future<void> Function(
    List<ConceptReference> references,
    _MoveTarget target,
  ) onMoveReferencesToTarget;
  final Future<void> Function(
    List<ConceptReference> references,
    String? beforeReferenceId,
    List<ConceptReference> visibleReferences,
    String tabKey,
  ) onReorderReferences;
  final ValueChanged<ConceptReference> onBeginSelectionDrag;
  final String? activeReframeReferenceId;
  final Map<String, NormalizedFrame> reframeDrafts;
  final Map<String, NormalizedFrame> persistedReframeFrames;
  final ValueChanged<ConceptReference> onBeginReframe;
  final void Function(ConceptReference reference, NormalizedFrame frame)
      onUpdateReframe;
  final Future<void> Function(String referenceId) onCommitReframe;
  final ValueChanged<String> onOpenCanvas;
  final void Function(List<ConceptReference>, Offset) onDragToCanvas;
  final VoidCallback onOpenCamera;
  final ScrollController pageScrollController;
  final ScrollController tabScrollController;
  final GlobalKey tabStripKey;
  final void Function(
    List<ConceptReference> references,
    Offset globalPosition,
  ) onMoveDragUpdate;
  final VoidCallback onMoveDragEnd;
  final int tabTransitionDirection;
  final VoidCallback onToggleCompleted;
  final bool useImmediateDrag;
  final bool showIntro;
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildForWidth(context, constraints.maxWidth),
    );
  }

  Widget _buildForWidth(BuildContext context, double width) {
    final colors = context.appThemeColors;
    final sidePadding = width > 900 ? (width - 840) / 2 : 16.0;
    final compactDesktopControls = !isMobilePlatform;

    final tabData = _tabData(detail, activeTabKey);
    final scopedEntries = _entriesForTab(
      entries,
      tabData,
      showCompletedTodos: showCompletedTodos,
    );
    var visibleEntries = _applyReferenceOrderOverride(
      scopedEntries,
      referenceOrderOverrides[activeTabKey],
    );
    if (gallerySortDescending) {
      visibleEntries = visibleEntries.reversed.toList(growable: false);
    }
    final visiblePhotos = visibleEntries
        .where((entry) => entry.isAvailable)
        .map((entry) => entry.photo!)
        .toList(growable: false);
    final completedCount = detail.todos.where((todo) => todo.isDone).length;
    final content = CustomScrollView(
      key: const Key('concept-detail-scroll'),
      controller: pageScrollController,
      physics: activeReframeReferenceId == null
          ? const AlwaysScrollableScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      slivers: [
        SliverAppBar(
          key: const Key('concept-compact-header'),
          automaticallyImplyLeading: false,
          pinned: true,
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          toolbarHeight: compactDesktopControls ? 44 : 56,
          titleSpacing: 0,
          title: Padding(
            padding: EdgeInsets.only(left: sidePadding),
            child: Text(
              selectedReferenceIds.isNotEmpty
                  ? 'Selected: ${selectedReferenceIds.length}/${entries.length}'
                  : showIntro
                      ? '${concept.title} · ${entries.length}'
                      : 'Gallery · ${entries.length}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: compactDesktopControls
                  ? TextStyle(
                      color: colors.subtle,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      letterSpacing: .1,
                    )
                  : null,
            ),
          ),
          actions: [
            if (selectedReferenceIds.isNotEmpty)
              _GalleryHeaderIconButton(
                tooltip: 'Cancel selection',
                onPressed: onClearSelection,
                icon: Icons.close,
                compact: compactDesktopControls,
              )
            else ...[
              _GalleryHeaderIconButton(
                key: const Key('concept-add-photos'),
                tooltip: 'Add photos to Concept',
                onPressed: onAddPhotos,
                icon: Icons.add_photo_alternate_outlined,
                compact: compactDesktopControls,
              ),
              _GalleryHeaderIconButton(
                key: const Key('concept-gallery-sort-direction'),
                tooltip: gallerySortDescending
                    ? 'Sort oldest first'
                    : 'Sort newest first',
                onPressed: onToggleGallerySort,
                icon: gallerySortDescending
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded,
                compact: compactDesktopControls,
              ),
              if (activeTabKey != ConceptTabKey.all)
                PopupMenuButton<bool>(
                  key: const Key('concept-canvas-source-menu'),
                  tooltip: 'Canvas for this tab',
                  icon: Icon(
                    usesOwnCanvas
                        ? Icons.dashboard_customize_outlined
                        : Icons.link,
                    size: compactDesktopControls ? 18 : 22,
                  ),
                  onSelected: (value) => unawaited(
                      onSetCanvasSourceForActiveTab(useOwnCanvas: value)),
                  itemBuilder: (context) => <PopupMenuEntry<bool>>[
                    CheckedPopupMenuItem<bool>(
                      value: true,
                      checked: usesOwnCanvas,
                      child: const Text('Use separate Canvas'),
                    ),
                    CheckedPopupMenuItem<bool>(
                      value: false,
                      checked: !usesOwnCanvas,
                      child: const Text('Use All Canvas'),
                    ),
                  ],
                ),
              if (isMobilePlatform)
                _GalleryHeaderIconButton(
                  key: const Key('open-temporary-concept-camera'),
                  tooltip: 'Open camera',
                  onPressed: onOpenCamera,
                  icon: Icons.camera_alt_outlined,
                  compact: compactDesktopControls,
                ),
              if (!useImmediateDrag)
                _HeaderModeButton(
                  buttonKey: const Key('concept-move-mode'),
                  label: 'Move',
                  icon: Icons.drive_file_move_outline,
                  selected: interactionMode == _ConceptInteractionMode.move,
                  onPressed: () =>
                      onSetInteractionMode(_ConceptInteractionMode.move),
                  compact: compactDesktopControls,
                ),
              _HeaderModeButton(
                buttonKey: const Key('concept-reframe-mode'),
                label: 'Reframe',
                icon: Icons.crop,
                selected: interactionMode == _ConceptInteractionMode.reframe,
                onPressed: () =>
                    onSetInteractionMode(_ConceptInteractionMode.reframe),
                compact: compactDesktopControls,
              ),
              if (onEdit != null)
                TextButton(
                  key: const Key('edit-concept'),
                  onPressed: onEdit,
                  child: const Text('Edit'),
                ),
              SizedBox(width: compactDesktopControls ? 8 : 0),
            ],
          ],
        ),
        if (showIntro)
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePadding, 16, sidePadding, 8),
            sliver: SliverToBoxAdapter(
              child: KeyedSubtree(
                key: const Key('concept-intro'),
                child: _ConceptIntro(
                  concept: concept,
                  onOpenCanvas: () => onOpenCanvas(activeTabKey),
                  onDragToCanvas: onDragToCanvas,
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
            onMoveReferencesToTarget: onMoveReferencesToTarget,
            scrollController: tabScrollController,
            stripKey: tabStripKey,
            compact: compactDesktopControls,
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
                  ? 'No photos in Shot list.'
                  : 'No references yet.',
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePadding, 12, sidePadding, 32),
            sliver: SliverMasonryGrid.count(
              key: ValueKey<String>(
                'concept-reference-masonry-$activeTabKey-'
                '${visibleEntries.map((entry) => entry.reference.id).join('|')}',
              ),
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
                final dragReferences =
                    interactionMode == _ConceptInteractionMode.select &&
                            selectedReferenceIds.contains(entry.reference.id)
                        ? visibleEntries
                            .where((candidate) => selectedReferenceIds
                                .contains(candidate.reference.id))
                            .map((candidate) => candidate.reference)
                            .toList(growable: false)
                        : <ConceptReference>[entry.reference];
                final dragPhotos = <Photo?>[
                  for (final reference in dragReferences)
                    visibleEntries
                        .where((candidate) =>
                            candidate.reference.id == reference.id)
                        .firstOrNull
                        ?.photo,
                ];
                final contextMenuUsesSelection =
                    selectedReferenceIds.contains(entry.reference.id);
                final contextMenuEntries = contextMenuUsesSelection
                    ? visibleEntries
                        .where((candidate) => selectedReferenceIds
                            .contains(candidate.reference.id))
                        .toList(growable: false)
                    : <_ConceptReferenceEntry>[entry];
                final referenceCard = _ReferenceCard(
                  key: Key('concept-reference-${entry.reference.id}'),
                  entry: entry,
                  height: useImmediateDrag ? null : _cardHeightFor(index),
                  showFullImage: useImmediateDrag,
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
                  interactionMode: interactionMode,
                  isSelected: selectedReferenceIds.contains(entry.reference.id),
                  selectionActive: selectedReferenceIds.isNotEmpty,
                  onSelect: () => onToggleSelection(entry.reference),
                  onShowContextMenu: (globalPosition) =>
                      onShowReferenceContextMenu(
                    contextMenuEntries,
                    globalPosition,
                    contextMenuUsesSelection,
                  ),
                  dragReferences: dragReferences,
                  dragPhotos: dragPhotos,
                  onBeginSelectionDrag: () =>
                      onBeginSelectionDrag(entry.reference),
                  reframeActive: activeReframeReferenceId == entry.reference.id,
                  anotherReframeActive: activeReframeReferenceId != null &&
                      activeReframeReferenceId != entry.reference.id,
                  onDismissAnotherReframe: activeReframeReferenceId == null
                      ? null
                      : () => onCommitReframe(activeReframeReferenceId!),
                  reframeFrame: reframeDrafts[entry.reference.id] ??
                      persistedReframeFrames[entry.reference.id] ??
                      entry.reference.frame,
                  onBeginReframe: () => onBeginReframe(entry.reference),
                  onUpdateReframe: (frame) =>
                      onUpdateReframe(entry.reference, frame),
                  onCommitReframe: () => onCommitReframe(entry.reference.id),
                  onMoveDragUpdate: onMoveDragUpdate,
                  onMoveDragEnd: onMoveDragEnd,
                  useImmediateDrag: useImmediateDrag,
                  imageBuilder: referenceImageBuilder,
                );
                final card = useImmediateDrag
                    ? _DesktopNaturalAspectTile(
                        key: Key(
                          'concept-natural-aspect-${entry.reference.id}',
                        ),
                        photo: photo,
                        child: referenceCard,
                      )
                    : referenceCard;
                final reorderTarget = _ReferenceReorderDropTarget(
                  referenceId: entry.reference.id,
                  nextReferenceId: index + 1 < visibleEntries.length
                      ? visibleEntries[index + 1].reference.id
                      : null,
                  onAccept: (references, beforeReferenceId) =>
                      onReorderReferences(
                    references,
                    beforeReferenceId,
                    visibleEntries
                        .map((item) => item.reference)
                        .toList(growable: false),
                    activeTabKey,
                  ),
                  child: card,
                );
                return TweenAnimationBuilder<double>(
                  key: ValueKey(
                    'concept-tab-entry-$activeTabKey-${entry.reference.id}',
                  ),
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (context, progress, child) => Opacity(
                    opacity: progress,
                    child: Transform.translate(
                      offset: Offset(
                        (1 - progress) * 24 * tabTransitionDirection,
                        0,
                      ),
                      child: child,
                    ),
                  ),
                  child: reorderTarget,
                );
              },
            ),
          ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: useImmediateDrag
          ? (details) => onShowEmptyContextMenu(details.globalPosition)
          : null,
      onHorizontalDragEnd: activeReframeReferenceId == null
          ? (details) {
              // Canvas is the next workspace to the right of the structured
              // gallery. Resolve only a deliberate left swipe so vertical
              // scrolling and reference gestures keep their normal priority.
              if ((details.primaryVelocity ?? 0) < -420) {
                onOpenCanvas(activeTabKey);
              }
            }
          : null,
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
  const _ConceptIntro({
    required this.concept,
    required this.onOpenCanvas,
    required this.onDragToCanvas,
  });

  final Concept concept;
  final VoidCallback onOpenCanvas;
  final void Function(List<ConceptReference>, Offset) onDragToCanvas;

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
        ShootMemoReaderCard(conceptId: concept.id),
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
            _CanvasHandoffDropTarget(
              onHandoff: onDragToCanvas,
              child: TextButton.icon(
                key: const Key('concept-open-canvas'),
                onPressed: onOpenCanvas,
                icon: const Icon(Icons.dashboard_outlined, size: 18),
                label: const Text('Canvas'),
              ),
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

class _CanvasHandoffDropTarget extends StatelessWidget {
  const _CanvasHandoffDropTarget({
    required this.child,
    required this.onHandoff,
  });

  final Widget child;
  final void Function(List<ConceptReference>, Offset) onHandoff;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return DragTarget<ConceptReferenceDragPayload>(
      onWillAcceptWithDetails: (details) {
        onHandoff(details.data.references, details.offset);
        return true;
      },
      onAcceptWithDetails: (details) =>
          onHandoff(details.data.references, details.offset),
      builder: (context, candidates, _) {
        final highlighted = candidates.isNotEmpty;
        return AnimatedContainer(
          key: const Key('concept-canvas-handoff-highlight'),
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            color: highlighted
                ? colors.text.withValues(alpha: .10)
                : Colors.transparent,
            border: Border.all(
              color: highlighted ? colors.text : Colors.transparent,
              width: 2,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: colors.text.withValues(alpha: .18),
                      blurRadius: 12,
                    ),
                  ]
                : const [],
          ),
          child: child,
        );
      },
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
    required this.onMoveReferencesToTarget,
    required this.scrollController,
    required this.stripKey,
    required this.compact,
  });

  final List<ConceptTab> tabs;
  final double sidePadding;
  final String activeTabKey;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;
  final Future<void> Function(
    List<ConceptReference> references,
    _MoveTarget target,
  ) onMoveReferencesToTarget;
  final ScrollController scrollController;
  final GlobalKey stripKey;
  final bool compact;

  @override
  double get minExtent => compact ? 40 : 52;

  @override
  double get maxExtent => compact ? 40 : 52;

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
            padding: EdgeInsets.symmetric(
              horizontal: sidePadding,
              vertical: compact ? 5 : 8,
            ),
            scrollDirection: Axis.horizontal,
            children: [
              _ConceptTabDropTarget(
                target: const _MoveTarget.removeFromTab(),
                onMoveReferencesToTarget: onMoveReferencesToTarget,
                child: _ConceptTabChip(
                  label: 'All',
                  selected: activeTabKey == ConceptTabKey.all,
                  onTap: () => onSelectTab(ConceptTabKey.all),
                  compact: compact,
                ),
              ),
              SizedBox(width: compact ? 6 : 8),
              _ConceptTabDropTarget(
                target: const _MoveTarget.todo(),
                onMoveReferencesToTarget: onMoveReferencesToTarget,
                child: _ConceptTabChip(
                  label: 'Shot list',
                  selected: activeTabKey == ConceptTabKey.todo,
                  onTap: () => onSelectTab(ConceptTabKey.todo),
                  compact: compact,
                ),
              ),
              for (final tab in tabs) ...[
                SizedBox(width: compact ? 6 : 8),
                _ConceptTabDropTarget(
                  target: _MoveTarget.tab(tab.id),
                  onMoveReferencesToTarget: onMoveReferencesToTarget,
                  child: _ConceptTabChip(
                    label: tab.name,
                    selected: activeTabKey == ConceptTabKey.named(tab.id),
                    onTap: () => onSelectTab(ConceptTabKey.named(tab.id)),
                    onLongPress: () => onDeleteTab(tab),
                    compact: compact,
                  ),
                ),
              ],
              SizedBox(width: compact ? 4 : 6),
              IconButton(
                key: const Key('concept-add-tab'),
                tooltip: 'New tab',
                onPressed: onCreateTab,
                padding: EdgeInsets.zero,
                visualDensity: compact ? VisualDensity.compact : null,
                constraints: compact
                    ? const BoxConstraints.tightFor(width: 30, height: 30)
                    : null,
                iconSize: compact ? 18 : 24,
                color: colors.subtle,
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
      oldDelegate.stripKey != stripKey ||
      oldDelegate.compact != compact;
}

/// Drop targets are deliberately also available through the Move to tab…
/// fallback from a card. This keeps a long Concept usable when a target tab
/// is outside the horizontally visible strip (or with a keyboard/screen
/// reader) without stealing the gallery's scroll gesture.
class _ConceptTabDropTarget extends StatelessWidget {
  const _ConceptTabDropTarget({
    required this.child,
    required this.target,
    required this.onMoveReferencesToTarget,
  });

  final Widget child;
  final _MoveTarget target;
  final Future<void> Function(
    List<ConceptReference> references,
    _MoveTarget target,
  ) onMoveReferencesToTarget;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final targetKey = target.isTodo
        ? 'todo'
        : target.tabId == null
            ? 'all'
            : target.tabId!;
    return DragTarget<ConceptReferenceDragPayload>(
      onWillAcceptWithDetails: (details) => details.data.references.isNotEmpty,
      onAcceptWithDetails: (details) => onMoveReferencesToTarget(
        details.data.references,
        target,
      ),
      builder: (context, candidates, _) {
        final highlighted = candidates.isNotEmpty;
        return AnimatedContainer(
          key: Key('concept-tab-drop-highlight-$targetKey'),
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: highlighted
                ? [
                    BoxShadow(
                      color: colors.text.withValues(alpha: .18),
                      blurRadius: 12,
                      spreadRadius: 1,
                    ),
                  ]
                : const [],
          ),
          foregroundDecoration: BoxDecoration(
            color: highlighted
                ? colors.text.withValues(alpha: .10)
                : Colors.transparent,
            border: Border.all(
              color: highlighted ? colors.text : Colors.transparent,
              width: 2,
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: AnimatedScale(
            scale: highlighted ? 1.06 : 1,
            duration: const Duration(milliseconds: 120),
            child: child,
          ),
        );
      },
    );
  }
}

class _ConceptTabChip extends StatelessWidget {
  const _ConceptTabChip({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool compact;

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
        borderRadius: BorderRadius.circular(compact ? 14 : 18),
        child: Container(
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 14),
          decoration: BoxDecoration(
            color: selected
                ? colors.text.withValues(alpha: 0.12)
                : colors.surfaceAlt,
            border: Border.all(
              color: selected
                  ? colors.text.withValues(alpha: 0.65)
                  : colors.border,
            ),
            borderRadius: BorderRadius.circular(compact ? 14 : 18),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? colors.text : colors.subtle,
              fontWeight: FontWeight.w600,
              fontSize: compact ? 12 : null,
            ),
          ),
        ),
      ),
    );
  }
}

class _ReferenceReorderDropTarget extends StatefulWidget {
  const _ReferenceReorderDropTarget({
    required this.referenceId,
    required this.nextReferenceId,
    required this.onAccept,
    required this.child,
  });

  final String referenceId;
  final String? nextReferenceId;
  final Future<void> Function(
    List<ConceptReference> references,
    String? beforeReferenceId,
  ) onAccept;
  final Widget child;

  @override
  State<_ReferenceReorderDropTarget> createState() =>
      _ReferenceReorderDropTargetState();
}

class _ReferenceReorderDropTargetState
    extends State<_ReferenceReorderDropTarget> {
  bool _after = false;

  void _updateInsertionSide(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final next = box.globalToLocal(globalPosition).dy > box.size.height / 2;
    if (next != _after) setState(() => _after = next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return DragTarget<ConceptReferenceDragPayload>(
      onWillAcceptWithDetails: (details) => details.data.references.isNotEmpty,
      onMove: (details) => _updateInsertionSide(details.offset),
      onAcceptWithDetails: (details) => widget.onAccept(
        details.data.references,
        _after ? widget.nextReferenceId : widget.referenceId,
      ),
      builder: (context, candidates, _) {
        final highlighted = candidates.isNotEmpty;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            widget.child,
            if (highlighted)
              Positioned(
                key: Key(
                  'concept-reorder-divider-${widget.referenceId}-${_after ? 'after' : 'before'}',
                ),
                left: -4,
                right: -4,
                top: _after ? null : -5,
                bottom: _after ? -5 : null,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 90),
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.text,
                      borderRadius: BorderRadius.circular(99),
                      boxShadow: [
                        BoxShadow(
                          color: colors.surface.withValues(alpha: .9),
                          blurRadius: 0,
                          spreadRadius: 2,
                        ),
                        BoxShadow(
                          color: colors.text.withValues(alpha: .35),
                          blurRadius: 8,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DesktopNaturalAspectTile extends StatelessWidget {
  const _DesktopNaturalAspectTile({
    super.key,
    required this.photo,
    required this.child,
  });

  final Photo? photo;
  final Widget child;

  @override
  Widget build(BuildContext context) => AspectRatio(
        key: ValueKey<String>(
          'concept-natural-aspect-ratio-${photo?.id ?? 'unavailable'}',
        ),
        // Read only the image header once and cache it. The previous async
        // setState changed tile heights after they entered the viewport; a
        // masonry relayout then made neighbouring photos visibly jump while
        // scrolling and repeated whenever an off-screen tile was disposed.
        aspectRatio: photo == null ? 1 : _sourceAspectRatio(photo!),
        child: child,
      );
}

final Map<String, double> _sourceAspectRatioCache = <String, double>{};

double _sourceAspectRatio(Photo photo) {
  final cacheKey = '${photo.id}|${photo.path}|${photo.fileName}|'
      '${photo.videoWidth}|${photo.videoHeight}';
  final cached = _sourceAspectRatioCache[cacheKey];
  if (cached != null) return cached;
  if (photo.isVideo &&
      (photo.videoWidth ?? 0) > 0 &&
      (photo.videoHeight ?? 0) > 0) {
    return _sourceAspectRatioCache[cacheKey] =
        photo.videoWidth! / photo.videoHeight!;
  }
  final path = _referenceVisualPath(photo) ?? _pathFor(photo);
  try {
    final file = File(path);
    if (!file.existsSync()) return _sourceAspectRatioCache[cacheKey] = 1;
    const supportedExtensions = <String>{
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.gif',
      '.heic',
      '.heif',
    };
    if (!supportedExtensions.contains(p.extension(path).toLowerCase())) {
      return _sourceAspectRatioCache[cacheKey] = 1;
    }
    // ImageSizeGetter reads only the file header, so this does not decode the
    // full source image or retain a second bitmap in memory.
    final size = image_size.ImageSizeGetter.getSizeResult(FileInput(file)).size;
    if (size.width <= 0 || size.height <= 0) {
      return _sourceAspectRatioCache[cacheKey] = 1;
    }
    return _sourceAspectRatioCache[cacheKey] = size.width / size.height;
  } catch (_) {
    return _sourceAspectRatioCache[cacheKey] = 1;
  }
}

String? _referenceVisualPath(Photo photo) {
  if (!photo.isVideo) return _pathFor(photo);
  final preview = photo.videoPreview;
  if (preview == null || preview.isEmpty) return null;
  try {
    return PhotoPathHelper().getFullPath(preview);
  } catch (_) {
    return null;
  }
}

class _ReferenceCard extends StatefulWidget {
  const _ReferenceCard({
    super.key,
    required this.entry,
    required this.height,
    required this.showFullImage,
    required this.onTap,
    required this.onRemove,
    required this.onReplace,
    required this.todo,
    required this.onToggleTodo,
    required this.imageBuilder,
    required this.interactionMode,
    required this.isSelected,
    required this.selectionActive,
    required this.onSelect,
    required this.onShowContextMenu,
    required this.dragReferences,
    required this.dragPhotos,
    required this.onBeginSelectionDrag,
    required this.reframeActive,
    required this.anotherReframeActive,
    required this.onDismissAnotherReframe,
    required this.reframeFrame,
    required this.onBeginReframe,
    required this.onUpdateReframe,
    required this.onCommitReframe,
    required this.onMoveDragUpdate,
    required this.onMoveDragEnd,
    required this.useImmediateDrag,
  });

  final _ConceptReferenceEntry entry;
  final double? height;
  final bool showFullImage;
  final VoidCallback? onTap;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;
  final ConceptTodo? todo;
  final Future<void> Function()? onToggleTodo;
  final Widget Function(Photo photo, Widget unavailable)? imageBuilder;
  final _ConceptInteractionMode interactionMode;
  final bool isSelected;
  final bool selectionActive;
  final VoidCallback onSelect;
  final ValueChanged<Offset> onShowContextMenu;
  final List<ConceptReference> dragReferences;
  final List<Photo?> dragPhotos;
  final VoidCallback onBeginSelectionDrag;
  final bool reframeActive;
  final bool anotherReframeActive;
  final Future<void> Function()? onDismissAnotherReframe;
  final NormalizedFrame reframeFrame;
  final VoidCallback onBeginReframe;
  final ValueChanged<NormalizedFrame> onUpdateReframe;
  final Future<void> Function() onCommitReframe;
  final void Function(
    List<ConceptReference> references,
    Offset globalPosition,
  ) onMoveDragUpdate;
  final VoidCallback onMoveDragEnd;
  final bool useImmediateDrag;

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
                onSecondaryTapDown: widget.useImmediateDrag
                    ? (details) =>
                        widget.onShowContextMenu(details.globalPosition)
                    : null,
                onLongPress: widget.interactionMode ==
                            _ConceptInteractionMode.select &&
                        !widget.selectionActive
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
                    ? (details) {
                        final box = context.findRenderObject() as RenderBox?;
                        _updateReframeGesture(
                          details,
                          (box?.hasSize ?? false)
                              ? box!.size
                              : Size(1, (widget.height ?? 1).toDouble()),
                        );
                      }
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
                          showFullImage: widget.showFullImage,
                        ),
              ),
              if (widget.reframeActive)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.fromBorderSide(
                        BorderSide(color: colors.text, width: 3),
                      ),
                    ),
                  ),
                ),
              if (widget.isSelected)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.fromBorderSide(
                        BorderSide(color: colors.text, width: 3),
                      ),
                    ),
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
                        ? 'Mark shot list photo not done'
                        : 'Mark shot list photo done',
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
            ],
          ),
        ),
      ),
    );
    final canDrag = widget.entry.isAvailable &&
        ((widget.useImmediateDrag &&
                widget.interactionMode != _ConceptInteractionMode.reframe) ||
            widget.interactionMode == _ConceptInteractionMode.move ||
            (widget.interactionMode == _ConceptInteractionMode.select &&
                widget.selectionActive));
    if (!canDrag) {
      return card;
    }
    return LayoutBuilder(builder: (context, constraints) {
      final sourceWidth =
          constraints.maxWidth.isFinite ? constraints.maxWidth : 132.0;
      final sourceHeight = constraints.maxHeight.isFinite
          ? constraints.maxHeight
          : (widget.height ?? 240).toDouble();
      final sourceSizes = <Size>[
        for (final dragPhoto in widget.dragPhotos)
          dragPhoto == null
              ? Size(sourceWidth, sourceHeight)
              : Size(sourceWidth, sourceWidth / _sourceAspectRatio(dragPhoto)),
      ];
      final payload = ConceptReferenceDragPayload(
        widget.dragReferences,
        sourceDisplaySizes: sourceSizes,
      );
      final feedbackWidth = widget.useImmediateDrag ? sourceWidth : 132.0;
      final feedbackHeight =
          widget.useImmediateDrag ? sourceHeight : (widget.height ?? 240) * .55;
      final feedback = Material(
        color: Colors.transparent,
        child: SizedBox(
          width: feedbackWidth,
          height: feedbackHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Opacity(
                  opacity: .82,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: photo!.isVideo
                        ? _VideoReferencePreview(
                            photo: photo,
                            fit: BoxFit.cover,
                          )
                        : Image.file(
                            File(_pathFor(photo)),
                            fit: BoxFit.cover,
                          ),
                  ),
                ),
              ),
              if (widget.dragReferences.length > 1)
                Positioned(
                  right: -8,
                  top: -8,
                  child: CircleAvatar(
                    radius: 16,
                    backgroundColor: colors.text,
                    foregroundColor: colors.surface,
                    child: Text(
                      '${widget.dragReferences.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      void onDragStarted() {
        payload.captureSourceDisplaySizes(sourceSizes);
        if (widget.interactionMode == _ConceptInteractionMode.select &&
            widget.selectionActive) {
          widget.onBeginSelectionDrag();
        } else {
          HapticFeedback.mediumImpact();
        }
      }

      if (widget.useImmediateDrag) {
        return Draggable<ConceptReferenceDragPayload>(
          data: payload,
          onDragStarted: onDragStarted,
          dragAnchorStrategy: (draggable, context, position) {
            final anchor = childDragAnchorStrategy(
              draggable,
              context,
              position,
            );
            payload.captureSourceDragAnchor(anchor);
            return anchor;
          },
          rootOverlay: true,
          onDragUpdate: (details) => widget.onMoveDragUpdate(
            widget.dragReferences,
            details.globalPosition,
          ),
          onDragEnd: (_) => widget.onMoveDragEnd(),
          feedback: feedback,
          childWhenDragging: Opacity(opacity: .35, child: card),
          child: card,
        );
      }
      return LongPressDraggable<ConceptReferenceDragPayload>(
        data: payload,
        onDragStarted: onDragStarted,
        rootOverlay: true,
        onDragUpdate: (details) => widget.onMoveDragUpdate(
          widget.dragReferences,
          details.globalPosition,
        ),
        onDragEnd: (_) => widget.onMoveDragEnd(),
        feedback: feedback,
        childWhenDragging: Opacity(opacity: .35, child: card),
        child: card,
      );
    });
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
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final compact =
              constraints.maxHeight < 180 || constraints.maxWidth < 180;
          final label = compact
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      size: 20,
                      color: colors.subtle,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'Unavailable',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.subtle),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.broken_image_outlined, color: colors.subtle),
                    const SizedBox(height: 8),
                    Text(
                      'Unavailable',
                      style: TextStyle(color: colors.subtle),
                    ),
                  ],
                );
          final actions = <Widget>[
            if (onReplace != null)
              _recoveryButton(
                key: const Key('replace-unavailable-reference'),
                onPressed: onReplace!,
                label: 'Replace',
                compact: compact,
              ),
            if (onRemove != null)
              _recoveryButton(
                key: const Key('remove-unavailable-reference'),
                onPressed: onRemove!,
                label: 'Remove',
                compact: compact,
              ),
          ];
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                label,
                SizedBox(height: compact ? 4 : 0),
                if (compact)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 2,
                    runSpacing: 0,
                    children: actions,
                  )
                else
                  ...actions,
              ],
            ),
          );
        },
      );

  Widget _recoveryButton({
    required Key key,
    required Future<void> Function() onPressed,
    required String label,
    required bool compact,
  }) {
    return TextButton(
      key: key,
      onPressed: onPressed,
      style: compact
          ? TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            )
          : null,
      child: Text(label),
    );
  }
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
    required this.showFullImage,
  });

  final Photo photo;
  final NormalizedFrame frame;
  final Widget unavailable;
  final bool showFullImage;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final isIdentity = frame.cropLeft == 0 &&
              frame.cropTop == 0 &&
              frame.cropRight == 1 &&
              frame.cropBottom == 1 &&
              frame.scale == 1 &&
              frame.offsetX == 0 &&
              frame.offsetY == 0;
          final cropWidth = frame.cropRight - frame.cropLeft;
          final cropHeight = frame.cropBottom - frame.cropTop;
          final cropScale =
              1 / (cropWidth < cropHeight ? cropWidth : cropHeight);
          final cropCenterX = (frame.cropLeft + frame.cropRight - 1) * .5;
          final cropCenterY = (frame.cropTop + frame.cropBottom - 1) * .5;
          final fit =
              showFullImage && isIdentity ? BoxFit.contain : BoxFit.cover;
          return Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(
                child: Transform.translate(
                  offset: Offset(
                    (frame.offsetX + cropCenterX) * constraints.maxWidth * .5,
                    (frame.offsetY + cropCenterY) * constraints.maxHeight * .5,
                  ),
                  child: Transform.scale(
                    key: const Key('concept-reference-frame-transform'),
                    scale: frame.scale * cropScale,
                    child: photo.isVideo
                        ? _VideoReferencePreview(photo: photo, fit: fit)
                        : Image.file(
                            File(_pathFor(photo)),
                            fit: fit,
                            cacheWidth: 480,
                            errorBuilder: (_, __, ___) => unavailable,
                          ),
                  ),
                ),
              ),
              if (photo.isVideo)
                const Positioned(
                  key: Key('concept-video-preview-indicator'),
                  left: 8,
                  top: 8,
                  child: Icon(
                    Icons.play_circle_fill,
                    color: Colors.white,
                    shadows: [Shadow(color: Colors.black87, blurRadius: 6)],
                  ),
                ),
            ],
          );
        },
      );
}

class _VideoReferencePreview extends StatelessWidget {
  const _VideoReferencePreview({required this.photo, required this.fit});

  final Photo photo;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final previewPath = _referenceVisualPath(photo);
    if (previewPath == null) return const _VideoReferencePlaceholder();
    return Image.file(
      File(previewPath),
      key: Key('concept-video-preview-${photo.id}'),
      fit: fit,
      cacheWidth: 480,
      errorBuilder: (_, __, ___) => const _VideoReferencePlaceholder(),
    );
  }
}

class _VideoReferencePlaceholder extends StatelessWidget {
  const _VideoReferencePlaceholder();

  @override
  Widget build(BuildContext context) => ColoredBox(
        key: const Key('concept-video-preview-placeholder'),
        color: Colors.black,
        child: Center(
          child: Icon(
            Icons.videocam_outlined,
            size: 36,
            color: Colors.white.withValues(alpha: .72),
          ),
        ),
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
  final visible = all
      .where((entry) => entry.reference.belongsToNamedTab(id))
      .toList(growable: false);
  visible.sort(
    (first, second) => first.reference
        .namedTabOrder(id)
        .compareTo(second.reference.namedTabOrder(id)),
  );
  return visible;
}

List<_ConceptReferenceEntry> _applyReferenceOrderOverride(
  List<_ConceptReferenceEntry> entries,
  List<String>? orderedReferenceIds,
) {
  if (orderedReferenceIds == null || orderedReferenceIds.isEmpty) {
    return entries;
  }
  final byId = <String, _ConceptReferenceEntry>{
    for (final entry in entries) entry.reference.id: entry,
  };
  final ordered = <_ConceptReferenceEntry>[
    for (final id in orderedReferenceIds)
      if (byId.remove(id) case final entry?) entry,
  ];
  ordered.addAll(
    entries.where((entry) => byId.containsKey(entry.reference.id)),
  );
  return ordered;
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

enum _ConceptReferenceAction {
  view,
  tags,
  folder,
  shotList,
  share,
  removeFromCurrentTab,
  removeFromConcept,
}

/// A move target is intentionally not just a nullable tab id: dropping on
/// To-do creates a checklist relation and must never clear a named-tab
/// assignment. Dropping on All removes named-tab membership while preserving
/// the independent All order.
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
    this.compact = false,
  });

  final String label;
  final Key buttonKey;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return IconButton(
      key: buttonKey,
      tooltip: selected ? '$label mode on' : label,
      isSelected: selected,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        foregroundColor: selected ? colors.text : colors.subtle,
        backgroundColor:
            selected ? colors.text.withValues(alpha: .12) : Colors.transparent,
        side: selected
            ? BorderSide(color: colors.text.withValues(alpha: .58))
            : null,
        padding: EdgeInsets.zero,
        minimumSize: compact ? const Size.square(32) : null,
        maximumSize: compact ? const Size.square(32) : null,
        iconSize: compact ? 19 : 24,
      ),
      icon: Icon(icon),
    );
  }
}

class _GalleryHeaderIconButton extends StatelessWidget {
  const _GalleryHeaderIconButton({
    super.key,
    required this.tooltip,
    required this.onPressed,
    required this.icon,
    required this.compact,
  });

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints:
          compact ? const BoxConstraints.tightFor(width: 32, height: 32) : null,
      visualDensity: compact ? VisualDensity.compact : null,
      iconSize: compact ? 19 : 24,
      color: colors.subtle,
      splashRadius: compact ? 16 : null,
      icon: Icon(icon),
    );
  }
}

class _ConceptSelectionActions extends StatelessWidget {
  const _ConceptSelectionActions({
    required this.onClear,
    required this.entries,
    required this.activeTabKey,
    required this.onAction,
  });

  final VoidCallback onClear;
  final List<_ConceptReferenceEntry> entries;
  final String activeTabKey;
  final Future<void> Function(_ConceptReferenceAction action) onAction;

  @override
  Widget build(BuildContext context) {
    final hasPhotos = entries.any((entry) => entry.isAvailable);
    return MobileMultiSelectBar(
      actions: [
        IconButton(
          tooltip: 'View selected photos',
          onPressed: hasPhotos
              ? () => unawaited(onAction(_ConceptReferenceAction.view))
              : null,
          icon: const Icon(Iconsax.eye, color: Colors.white),
        ),
        IconButton(
          tooltip: 'Add / remove tags',
          onPressed: hasPhotos
              ? () => unawaited(onAction(_ConceptReferenceAction.tags))
              : null,
          icon: const Icon(Iconsax.tag, color: Colors.white),
        ),
        IconButton(
          tooltip: 'Add to folder',
          onPressed: hasPhotos
              ? () => unawaited(onAction(_ConceptReferenceAction.folder))
              : null,
          icon: const Icon(Iconsax.folder_add, color: Colors.white),
        ),
        IconButton(
          tooltip: 'Add selected to Shot list',
          onPressed: () =>
              unawaited(onAction(_ConceptReferenceAction.shotList)),
          icon: const Icon(Iconsax.task_square, color: Colors.white),
        ),
        IconButton(
          tooltip: 'Share selected photos',
          onPressed: hasPhotos
              ? () => unawaited(onAction(_ConceptReferenceAction.share))
              : null,
          icon: const Icon(Iconsax.export, color: Colors.white),
        ),
        if (activeTabKey != ConceptTabKey.all)
          IconButton(
            tooltip: activeTabKey == ConceptTabKey.todo
                ? 'Remove selected from Shot list'
                : 'Remove selected from this tab',
            onPressed: () => unawaited(
                onAction(_ConceptReferenceAction.removeFromCurrentTab)),
            icon: const Icon(Iconsax.minus, color: Color(0xFFFF0000)),
          ),
        IconButton(
          tooltip: 'Remove selected from Concept',
          onPressed: () =>
              unawaited(onAction(_ConceptReferenceAction.removeFromConcept)),
          icon: const Icon(Iconsax.trash, color: Color(0xFFFF0000)),
        ),
        IconButton(
          tooltip: 'Cancel selection',
          onPressed: onClear,
          icon: const Icon(Icons.close, color: Colors.white),
        ),
      ],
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
