import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/concept_canvas_placement.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:uuid/uuid.dart';

/// A deliberately separate, per-tab working surface. It never changes the
/// structured reference gallery: a card exists here only after an explicit
/// add, and removing it deletes the instance rather than its source.
class ConceptCanvasScreen extends StatefulWidget {
  const ConceptCanvasScreen({
    super.key,
    required this.concept,
    required this.tabKey,
  });

  final Concept concept;
  final String tabKey;

  @override
  State<ConceptCanvasScreen> createState() => _ConceptCanvasScreenState();
}

class _ConceptCanvasScreenState extends State<ConceptCanvasScreen> {
  final _transform = TransformationController();
  final _viewerKey = GlobalKey();
  final _canvasFocus = FocusNode(debugLabel: 'concept-canvas-workspace');
  late ConceptRepository _repository;
  late Future<_CanvasData> _data;
  bool _drawMode = false;
  bool _movingInstance = false;
  bool _spacePanning = false;
  bool _studioActive = false;
  Offset? _edgeBackSwipeStart;
  String? _selectedInstanceId;
  List<CanvasInstance> _visibleInstances = const <CanvasInstance>[];
  final Map<String, CanvasInstance> _studioInstanceOverrides =
      <String, CanvasInstance>{};
  // Revisions must remain per-card. A properties update for one selected card
  // must never make another card reconcile against an older board snapshot
  // while that other card is still serializing a local drag.
  final Map<String, int> _studioInstanceVersions = <String, int>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository = context.read<ConceptRepository>();
    _data = _load();
  }

  Future<_CanvasData> _load() async {
    final values = await Future.wait<Object?>([
      _repository.getReferences(widget.concept.id),
      _repository.getTodos(widget.concept.id),
      _repository.getCanvasDocument(widget.concept.id, widget.tabKey),
      _repository.getTabs(widget.concept.id),
      _repository.getConcepts(),
    ]);
    final references = values[0] as List<ConceptReference>;
    final todos = values[1] as List<ConceptTodo>;
    final document = values[2] as CanvasDocument?;
    final allowed = _referencesForTab(references, todos, widget.tabKey);
    final instances = document == null
        ? const <CanvasInstance>[]
        : await _repository.getCanvasInstances(document.id);
    return _CanvasData(
      references: allowed,
      document: document,
      instances: instances,
      tabs: values[3] as List<ConceptTab>,
      concepts: values[4] as List<Concept>,
    );
  }

  @override
  void dispose() {
    _transform.dispose();
    _canvasFocus.dispose();
    super.dispose();
  }

  void _fitToContent([List<CanvasInstance>? instances]) {
    final renderBox =
        _viewerKey.currentContext?.findRenderObject() as RenderBox?;
    final currentInstances = instances ?? _visibleInstances;
    if (renderBox == null || currentInstances.isEmpty) {
      // Empty canvases deliberately retain a predictable origin rather than
      // inventing an arbitrary camera position.
      _transform.value = Matrix4.identity();
      return;
    }
    _transform.value = _fitCanvasTransform(currentInstances, renderBox.size);
  }

  KeyEventResult _handleCanvasKey(FocusNode _, KeyEvent event) {
    if (!_studioActive) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent || event is KeyRepeatEvent) {
        if (!_spacePanning) setState(() => _spacePanning = true);
      } else if (event is KeyUpEvent && _spacePanning) {
        setState(() => _spacePanning = false);
      }
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.keyF ||
            event.logicalKey == LogicalKeyboardKey.digit0)) {
      _fitToContent();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _beginEdgeBackSwipe(PointerDownEvent event) {
    // Do not compete with the canvas pan/zoom arena. A raw left-edge gesture
    // is a separate, familiar route-back affordance on mobile.
    _edgeBackSwipeStart = !isMacOSDesktopPlatform && event.position.dx <= 28
        ? event.position
        : null;
  }

  void _finishEdgeBackSwipe(PointerUpEvent event) {
    final start = _edgeBackSwipeStart;
    _edgeBackSwipeStart = null;
    if (start == null) return;
    final delta = event.position - start;
    if (delta.dx >= 84 && delta.dy.abs() <= 72) {
      Navigator.of(context).maybePop();
    }
  }

  Future<CanvasDocument> _ensureDocument(_CanvasData data) async {
    return _repository.getOrCreateCanvasDocument(
      widget.concept.id,
      widget.tabKey,
      data.document?.id ?? const Uuid().v4(),
    );
  }

  Future<void> _addReference(
    _CanvasData data,
    Map<String, Photo> photos,
  ) async {
    final alreadyPresent =
        data.instances.map((item) => item.referenceId).toSet();
    final choices = data.references.where((reference) {
      final photo = photos[reference.photoId];
      return !reference.isOrphaned &&
          photo != null &&
          _photoFile(photo).existsSync();
    }).toList(growable: false);
    if (choices.isEmpty) return;
    final reference = await showModalBottomSheet<ConceptReference>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Add to canvas')),
            for (final item in choices)
              ListTile(
                title: Text(photos[item.photoId]!.fileName),
                subtitle: alreadyPresent.contains(item.id)
                    ? const Text('Add another instance')
                    : null,
                onTap: () => Navigator.of(context).pop(item),
              ),
          ],
        ),
      ),
    );
    if (reference == null) return;
    final document = await _ensureDocument(data);
    // Transforms may have changed locally since the canvas itself was opened.
    // Read the durable current board before finding a free explicit placement.
    final currentInstances = await _repository.getCanvasInstances(document.id);
    final position = ConceptCanvasPlacement.firstAvailable(currentInstances);
    await _repository.saveCanvasInstance(CanvasInstance(
      id: const Uuid().v4(),
      documentId: document.id,
      referenceId: reference.id,
      x: position.x,
      y: position.y,
      scale: 1,
      rotation: 0,
      zIndex: currentInstances.isEmpty
          ? 0
          : currentInstances.map((item) => item.zIndex).reduce(math.max) + 1,
    ));
    final reloaded = _load();
    if (mounted) {
      setState(() {
        _data = reloaded;
      });
    }
  }

  // Individual cards keep their transform draft locally while serializing
  // writes. Reloading the whole board here would reintroduce an older instance
  // between two quick control taps.
  Future<void> _saveInstance(
    CanvasInstance instance, {
    bool updateStudioDraft = false,
  }) async {
    // A card owns its live drag draft, while Studio owns the contextual
    // Properties panel. Mirror completed card writes into Studio before the
    // durable await so the next Scale/Rotate action starts from the latest
    // x/y/rotation rather than the original FutureBuilder snapshot.
    if (updateStudioDraft && _studioActive && mounted) {
      setState(() {
        _studioInstanceOverrides[instance.id] = instance;
      });
    }
    await _repository.saveCanvasInstance(instance);
  }

  Future<void> _removeInstance(CanvasInstance instance) async {
    await _repository.removeCanvasInstance(instance.id);
    final reloaded = _load();
    if (mounted) {
      setState(() {
        _studioInstanceOverrides.remove(instance.id);
        _data = reloaded;
      });
    }
  }

  Future<void> _saveStroke(_CanvasData data, CanvasStroke stroke) async {
    await _repository.appendCanvasStroke(
      widget.concept.id,
      widget.tabKey,
      stroke,
      data.document?.id ?? const Uuid().v4(),
    );
    final reloaded = _load();
    if (mounted) {
      setState(() {
        _data = reloaded;
      });
    }
  }

  /// Converts a global pointer location through the same viewport transform
  /// that [InteractiveViewer] applies to the board. Card drag deltas must be
  /// scene-space, otherwise a 10px drag at 2x zoom would move a card 10 canvas
  /// units (and can jump when zoom changes) instead of 5.
  Offset _toScene(Offset globalPosition) {
    final renderBox =
        _viewerKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return globalPosition;
    return _transform.toScene(renderBox.globalToLocal(globalPosition));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_CanvasData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          if (snapshot.hasError) {
            return const Scaffold(
                body: Center(child: Text('Could not open canvas.')));
          }
          final data = snapshot.data!;
          _visibleInstances = data.instances;
          final photos = context.select<PhotoBloc, List<Photo>>(
            (bloc) => bloc.state is PhotoLoaded
                ? (bloc.state as PhotoLoaded).photos
                : const <Photo>[],
          );
          final photoById = {for (final photo in photos) photo.id: photo};
          final referenceById = {
            for (final ref in data.references) ref.id: ref
          };
          final studioActive =
              isMacOSDesktopPlatform && MediaQuery.sizeOf(context).width >= 900;
          _studioActive = studioActive;
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'References',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back),
              ),
              title: Text(_canvasTitle(widget.tabKey)),
              actions: [
                if (studioActive)
                  IconButton(
                    key: const Key('concept-canvas-fit'),
                    tooltip: 'Fit to content (F)',
                    onPressed: () => _fitToContent(data.instances),
                    icon: const Icon(Icons.fit_screen_outlined),
                  ),
                IconButton(
                  key: const Key('concept-canvas-draw'),
                  tooltip: _drawMode ? 'Finish drawing' : 'Draw',
                  isSelected: _drawMode,
                  onPressed: () => setState(() => _drawMode = !_drawMode),
                  icon: const Icon(Icons.draw_outlined),
                ),
                IconButton(
                  key: const Key('concept-canvas-add'),
                  tooltip: 'Add to canvas',
                  onPressed: () => _addReference(data, photoById),
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                ),
              ],
            ),
            body: Listener(
              onPointerDown: _beginEdgeBackSwipe,
              onPointerUp: _finishEdgeBackSwipe,
              onPointerCancel: (_) => _edgeBackSwipeStart = null,
              child: studioActive
                  ? _StudioWorkspace(
                      concept: widget.concept,
                      tabKey: widget.tabKey,
                      concepts: data.concepts,
                      tabs: data.tabs,
                      selectedInstance: _selectedInstanceId == null
                          ? null
                          : data.instances
                              .where((item) => item.id == _selectedInstanceId)
                              .map((item) =>
                                  _studioInstanceOverrides[item.id] ?? item)
                              .firstOrNull,
                      onFit: () => _fitToContent(data.instances),
                      onSelectConcept: (concept) {
                        if (concept.id == widget.concept.id) return;
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => ConceptCanvasScreen(
                              concept: concept,
                              tabKey: ConceptTabKey.all,
                            ),
                          ),
                        );
                      },
                      onSelectTab: (tabKey) {
                        if (tabKey == widget.tabKey) return;
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute(
                            builder: (_) => ConceptCanvasScreen(
                              concept: widget.concept,
                              tabKey: tabKey,
                            ),
                          ),
                        );
                      },
                      onUpdateSelected: (instance) async {
                        await _saveInstance(instance);
                        if (mounted) {
                          setState(() {
                            // The visible card receives this explicitly-versioned
                            // value below. Avoid reloading a stale board snapshot
                            // over a card with an in-flight local drag write.
                            _studioInstanceOverrides[instance.id] = instance;
                            _studioInstanceVersions[instance.id] =
                                (_studioInstanceVersions[instance.id] ?? 0) + 1;
                          });
                        }
                      },
                      onRemoveSelected: (instance) => _removeInstance(instance),
                      workspace: _buildCanvasSurface(
                        data,
                        photoById,
                        referenceById,
                        studioActive,
                      ),
                    )
                  : _buildCanvasSurface(
                      data,
                      photoById,
                      referenceById,
                      studioActive,
                    ),
            ),
          );
        },
      );

  Widget _buildCanvasSurface(
    _CanvasData data,
    Map<String, Photo> photoById,
    Map<String, ConceptReference> referenceById,
    bool studioActive,
  ) =>
      Focus(
        focusNode: _canvasFocus,
        autofocus: studioActive,
        onKeyEvent: _handleCanvasKey,
        child: Stack(
          children: [
            InteractiveViewer(
              key: _viewerKey,
              transformationController: _transform,
              constrained: false,
              panEnabled: !_drawMode &&
                  !_movingInstance &&
                  (!studioActive || _spacePanning),
              boundaryMargin: const EdgeInsets.all(1200),
              minScale: .35,
              maxScale: 4,
              child: SizedBox(
                width: 2600,
                height: 2600,
                child: _CanvasSurface(
                  drawEnabled: _drawMode,
                  strokes: data.document?.strokes ?? const <CanvasStroke>[],
                  onStroke: (stroke) => _saveStroke(data, stroke),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      for (final instance in data.instances)
                        if (referenceById[instance.referenceId] case final ref?)
                          _CanvasReferenceInstance(
                            key: Key('canvas-instance-${instance.id}'),
                            instance: _studioInstanceOverrides[instance.id] ??
                                instance,
                            photo: photoById[ref.photoId],
                            selected: instance.id == _selectedInstanceId,
                            spacePanning: studioActive && _spacePanning,
                            externalVersion:
                                _studioInstanceVersions[instance.id] ?? 0,
                            onSelected: () => setState(
                              () => _selectedInstanceId = instance.id,
                            ),
                            onChanged: (updated) => _saveInstance(
                              updated,
                              updateStudioDraft: studioActive,
                            ),
                            onRemove: () => _removeInstance(instance),
                            onMoveStart: () => setState(() {
                              _movingInstance = true;
                              _selectedInstanceId = instance.id;
                            }),
                            onMoveEnd: () => setState(() {
                              _movingInstance = false;
                            }),
                            toScene: _toScene,
                          ),
                      if (data.instances.isEmpty && !_drawMode)
                        const Positioned(
                          left: 120,
                          top: 120,
                          child: Text('Add a reference to start arranging.'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _CanvasHint(
                _drawMode
                    ? 'Draw mode — draw on the workspace'
                    : studioActive
                        ? 'Drag a handle to move · hold Space and drag to pan · F to fit'
                        : 'Drag the handle to move · pinch the workspace to pan and zoom',
              ),
            ),
          ],
        ),
      );
}

/// macOS keeps the same durable Canvas document as mobile, but gives it a
/// desktop-native working layout: navigation on the left, an unoccluded board
/// in the middle and the selected item's properties on the right. Nothing in
/// this shell owns references or instances, so opening Studio cannot create a
/// second canvas or mutate the structured gallery.
class _StudioWorkspace extends StatelessWidget {
  const _StudioWorkspace({
    required this.concept,
    required this.tabKey,
    required this.concepts,
    required this.tabs,
    required this.workspace,
    required this.selectedInstance,
    required this.onFit,
    required this.onSelectConcept,
    required this.onSelectTab,
    required this.onUpdateSelected,
    required this.onRemoveSelected,
  });

  final Concept concept;
  final String tabKey;
  final List<Concept> concepts;
  final List<ConceptTab> tabs;
  final Widget workspace;
  final CanvasInstance? selectedInstance;
  final VoidCallback onFit;
  final ValueChanged<Concept> onSelectConcept;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function(CanvasInstance) onUpdateSelected;
  final Future<void> Function(CanvasInstance) onRemoveSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final sortedConcepts = List<Concept>.of(concepts)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return Row(
      key: const Key('concept-studio'),
      children: [
        SizedBox(
          width: 206,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(right: BorderSide(color: colors.border)),
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 16),
              children: [
                Text('CONCEPTS', style: _studioCaption(context)),
                const SizedBox(height: 8),
                for (final item in sortedConcepts)
                  _StudioConceptRow(
                    concept: item,
                    selected: item.id == concept.id,
                    onTap: () => onSelectConcept(item),
                  ),
                const SizedBox(height: 18),
                Text('TABS', style: _studioCaption(context)),
                const SizedBox(height: 8),
                _StudioTabRow(
                  label: 'All',
                  selected: tabKey == ConceptTabKey.all,
                  onTap: () => onSelectTab(ConceptTabKey.all),
                ),
                _StudioTabRow(
                  label: 'To-do',
                  selected: tabKey == ConceptTabKey.todo,
                  onTap: () => onSelectTab(ConceptTabKey.todo),
                ),
                for (final tab in tabs)
                  _StudioTabRow(
                    label: tab.name,
                    selected: tabKey == ConceptTabKey.named(tab.id),
                    onTap: () => onSelectTab(ConceptTabKey.named(tab.id)),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: ColoredBox(
            color: colors.canvas,
            child: workspace,
          ),
        ),
        SizedBox(
          width: 236,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(left: BorderSide(color: colors.border)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: _StudioProperties(
                instance: selectedInstance,
                onFit: onFit,
                onUpdate: onUpdateSelected,
                onRemove: onRemoveSelected,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

TextStyle _studioCaption(BuildContext context) => TextStyle(
      color: context.appThemeColors.subtle,
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.1,
    );

class _StudioConceptRow extends StatelessWidget {
  const _StudioConceptRow({
    required this.concept,
    required this.selected,
    required this.onTap,
  });
  final Concept concept;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        key: Key('concept-studio-concept-${concept.id}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          margin: const EdgeInsets.only(bottom: 3),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? context.appThemeColors.accent.withValues(alpha: .14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            concept.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      );
}

class _StudioTabRow extends StatelessWidget {
  const _StudioTabRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: '$label canvas tab',
        child: InkWell(
          key: Key('concept-studio-tab-$label'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(7),
          child: Container(
            margin: const EdgeInsets.only(bottom: 3),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected
                  ? context.appThemeColors.accent.withValues(alpha: .14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Text(label),
          ),
        ),
      );
}

class _StudioProperties extends StatelessWidget {
  const _StudioProperties({
    required this.instance,
    required this.onFit,
    required this.onUpdate,
    required this.onRemove,
  });
  final CanvasInstance? instance;
  final VoidCallback onFit;
  final Future<void> Function(CanvasInstance) onUpdate;
  final Future<void> Function(CanvasInstance) onRemove;

  @override
  Widget build(BuildContext context) {
    final selected = instance;
    return Column(
      key: const Key('concept-studio-properties'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('PROPERTIES', style: _studioCaption(context)),
        const SizedBox(height: 14),
        if (selected == null)
          Text(
            'Select a reference to adjust it. Right-click a card for quick actions.',
            style:
                TextStyle(color: context.appThemeColors.subtle, height: 1.35),
          )
        else ...[
          Text('Reference', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 12),
          Text('Scale  ${selected.scale.toStringAsFixed(1)}×'),
          Row(children: [
            IconButton(
              tooltip: 'Scale down',
              onPressed: () => onUpdate(selected.copyWith(
                scale: (selected.scale - .1).clamp(.4, 3.0),
              )),
              icon: const Icon(Icons.remove),
            ),
            IconButton(
              tooltip: 'Scale up',
              onPressed: () => onUpdate(selected.copyWith(
                scale: (selected.scale + .1).clamp(.4, 3.0),
              )),
              icon: const Icon(Icons.add),
            ),
            IconButton(
              tooltip: 'Rotate',
              onPressed: () => onUpdate(selected.copyWith(
                rotation: selected.rotation + .1309,
              )),
              icon: const Icon(Icons.rotate_right),
            ),
          ]),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => onRemove(selected),
            icon: const Icon(Icons.close),
            label: const Text('Remove from canvas'),
          ),
        ],
        const Spacer(),
        OutlinedButton.icon(
          key: const Key('concept-studio-fit'),
          onPressed: onFit,
          icon: const Icon(Icons.fit_screen_outlined),
          label: const Text('Fit to content'),
        ),
        const SizedBox(height: 8),
        Text(
          'Space + drag pans the board\nF fits the workspace',
          style: TextStyle(color: context.appThemeColors.subtle, fontSize: 12),
        ),
      ],
    );
  }
}

class _CanvasSurface extends StatefulWidget {
  const _CanvasSurface({
    required this.child,
    required this.drawEnabled,
    required this.strokes,
    required this.onStroke,
  });
  final Widget child;
  final bool drawEnabled;
  final List<CanvasStroke> strokes;
  final ValueChanged<CanvasStroke> onStroke;

  @override
  State<_CanvasSurface> createState() => _CanvasSurfaceState();
}

class _CanvasSurfaceState extends State<_CanvasSurface> {
  final List<CanvasPoint> _draft = [];

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: !widget.drawEnabled
            ? null
            : (event) => setState(() {
                  _draft
                    ..clear()
                    ..add(CanvasPoint(
                        event.localPosition.dx, event.localPosition.dy));
                }),
        onPanUpdate: !widget.drawEnabled
            ? null
            : (event) => setState(() => _draft.add(
                  CanvasPoint(event.localPosition.dx, event.localPosition.dy),
                )),
        onPanEnd: !widget.drawEnabled
            ? null
            : (_) {
                if (_draft.isNotEmpty) {
                  widget.onStroke(CanvasStroke(
                    id: const Uuid().v4(),
                    points: _draft,
                  ));
                }
                setState(_draft.clear);
              },
        child: CustomPaint(
          painter: _CanvasPainter([
            ...widget.strokes,
            if (_draft.isNotEmpty) CanvasStroke(id: 'draft', points: _draft)
          ]),
          child: widget.child,
        ),
      );
}

class _CanvasReferenceInstance extends StatefulWidget {
  const _CanvasReferenceInstance({
    super.key,
    required this.instance,
    required this.photo,
    required this.onChanged,
    required this.onRemove,
    required this.onMoveStart,
    required this.onMoveEnd,
    required this.toScene,
    required this.selected,
    required this.onSelected,
    required this.spacePanning,
    required this.externalVersion,
  });
  final CanvasInstance instance;
  final Photo? photo;
  final Future<void> Function(CanvasInstance) onChanged;
  final Future<void> Function() onRemove;
  final VoidCallback onMoveStart;
  final VoidCallback onMoveEnd;
  final Offset Function(Offset globalPosition) toScene;
  final bool selected;
  final VoidCallback onSelected;
  final bool spacePanning;
  final int externalVersion;

  @override
  State<_CanvasReferenceInstance> createState() =>
      _CanvasReferenceInstanceState();
}

class _CanvasReferenceInstanceState extends State<_CanvasReferenceInstance> {
  late CanvasInstance _instance;
  Offset? _lastMoveScenePoint;
  Future<void> _writeTail = Future<void>.value();
  int _pendingLocalWrites = 0;
  CanvasInstance? _deferredExternalInstance;

  @override
  void initState() {
    super.initState();
    _instance = widget.instance;
  }

  @override
  void didUpdateWidget(covariant _CanvasReferenceInstance oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A parent rebuild can still carry the snapshot from before a local
    // transform write. The instance state is therefore authoritative for this
    // mounted card; a different card identity always adopts its source state.
    if (oldWidget.instance.id != widget.instance.id) {
      _instance = widget.instance;
      _deferredExternalInstance = null;
    } else if (oldWidget.externalVersion != widget.externalVersion) {
      _applyExternalInstance(widget.instance);
    }
  }

  CanvasInstance _snapped(double x, double y) => _instance.copyWith(
        x: (x / 8).round() * 8.0,
        y: (y / 8).round() * 8.0,
      );

  void _updateLocal(CanvasInstance next) {
    setState(() => _instance = next);
  }

  void _changeAndPersist(CanvasInstance next) {
    _updateLocal(next);
    _persist(next);
  }

  void _persist(CanvasInstance instance) {
    _pendingLocalWrites++;
    _writeTail = _writeTail.catchError((_) {}).then((_) async {
      try {
        await widget.onChanged(instance);
      } finally {
        _pendingLocalWrites--;
        if (_pendingLocalWrites == 0 && _deferredExternalInstance != null) {
          final external = _deferredExternalInstance!;
          _deferredExternalInstance = null;
          // An external Properties edit that arrived while drag writes were
          // queued must become the final durable value, not merely a visual
          // correction that the tail overwrites afterwards.
          if (mounted) _updateLocal(external);
          // Queue after the current tail assignment has settled; recursing
          // synchronously here would attach to the previous Future and allow
          // the outer assignment to hide the new serialized write.
          Future<void>.microtask(() => _persist(external));
        }
      }
    });
  }

  void _applyExternalInstance(CanvasInstance instance) {
    if (_pendingLocalWrites > 0) {
      _deferredExternalInstance = instance;
      return;
    }
    _updateLocal(instance);
  }

  void _removeAfterPendingWrites() {
    _writeTail = _writeTail.catchError((_) {}).then((_) => widget.onRemove());
  }

  void _onMovePointer(PointerMoveEvent event) {
    final previous = _lastMoveScenePoint;
    final scenePoint = widget.toScene(event.position);
    _lastMoveScenePoint = scenePoint;
    if (previous == null) return;
    _updateLocal(_snapped(
      _instance.x + scenePoint.dx - previous.dx,
      _instance.y + scenePoint.dy - previous.dy,
    ));
  }

  @override
  Widget build(BuildContext context) => Positioned(
        left: _instance.x,
        top: _instance.y,
        child: Transform.rotate(
          key: Key('canvas-instance-rotation-${_instance.id}'),
          angle: _instance.rotation,
          child: Transform.scale(
            key: Key('canvas-instance-scale-${_instance.id}'),
            scale: _instance.scale,
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(10),
              color: widget.selected
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: .16)
                  : null,
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: 170,
                height: 210,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      key: Key('canvas-select-${_instance.id}'),
                      onTap: widget.onSelected,
                      onSecondaryTapDown: isMacOSDesktopPlatform
                          ? (details) => _showDesktopContextMenu(
                                context,
                                details.globalPosition,
                              )
                          : null,
                      child: widget.photo != null &&
                              _photoFile(widget.photo!).existsSync()
                          ? Image.file(_photoFile(widget.photo!),
                              fit: BoxFit.cover)
                          : const ColoredBox(
                              color: Color(0xFF282828),
                              child: Center(
                                  child:
                                      Icon(Icons.image_not_supported_outlined)),
                            ),
                    ),
                    if (widget.selected)
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2,
                            ),
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    Align(
                      alignment: Alignment.topLeft,
                      child: Listener(
                        key: Key('canvas-move-${_instance.id}'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (event) {
                          if (widget.spacePanning) {
                            widget.onSelected();
                            return;
                          }
                          _lastMoveScenePoint = widget.toScene(event.position);
                          widget.onMoveStart();
                        },
                        onPointerMove:
                            widget.spacePanning ? null : _onMovePointer,
                        onPointerUp: (_) {
                          if (widget.spacePanning) return;
                          _lastMoveScenePoint = null;
                          widget.onMoveEnd();
                          _persist(_instance);
                        },
                        onPointerCancel: (_) {
                          if (widget.spacePanning) return;
                          _lastMoveScenePoint = null;
                          widget.onMoveEnd();
                        },
                        child: const _CanvasControl(
                          icon: Icons.drag_indicator,
                          label: 'Move instance',
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment.topRight,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        _CanvasControl(
                          icon: Icons.remove,
                          label: 'Scale down',
                          onTap: () => _changeAndPersist(_instance.copyWith(
                            scale: (_instance.scale - .1).clamp(.4, 3.0),
                          )),
                        ),
                        _CanvasControl(
                          icon: Icons.add,
                          label: 'Scale up',
                          onTap: () => _changeAndPersist(_instance.copyWith(
                            scale: (_instance.scale + .1).clamp(.4, 3.0),
                          )),
                        ),
                        _CanvasControl(
                          icon: Icons.rotate_right,
                          label: 'Rotate instance',
                          onTap: () => _changeAndPersist(_instance.copyWith(
                            rotation: _instance.rotation + .1309,
                          )),
                        ),
                        _CanvasControl(
                          icon: Icons.close,
                          label: 'Remove from canvas',
                          onTap: _removeAfterPendingWrites,
                        ),
                      ]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Future<void> _showDesktopContextMenu(
    BuildContext context,
    Offset globalPosition,
  ) async {
    widget.onSelected();
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<_CanvasContextAction>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      items: const [
        PopupMenuItem(
          value: _CanvasContextAction.scaleUp,
          child: Text('Scale up'),
        ),
        PopupMenuItem(
          value: _CanvasContextAction.rotate,
          child: Text('Rotate'),
        ),
        PopupMenuDivider(),
        PopupMenuItem(
          value: _CanvasContextAction.remove,
          child: Text('Remove from canvas'),
        ),
      ],
    );
    if (choice == null) return;
    switch (choice) {
      case _CanvasContextAction.scaleUp:
        _changeAndPersist(_instance.copyWith(
          scale: (_instance.scale + .1).clamp(.4, 3.0),
        ));
      case _CanvasContextAction.rotate:
        _changeAndPersist(_instance.copyWith(
          rotation: _instance.rotation + .1309,
        ));
      case _CanvasContextAction.remove:
        _removeAfterPendingWrites();
    }
  }
}

class _CanvasControl extends StatelessWidget {
  const _CanvasControl({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        button: true,
        child: Material(
          color: Colors.black54,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(icon, size: 16, color: Colors.white),
            ),
          ),
        ),
      );
}

class _CanvasPainter extends CustomPainter {
  const _CanvasPainter(this.strokes);
  final List<CanvasStroke> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = const Color(0x11000000)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    for (var y = 0.0; y < size.height; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (final stroke in strokes) {
      final paint = Paint()
        ..color = Color(stroke.colorArgb)
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(stroke.points.first.x, stroke.points.first.y);
      for (final point in stroke.points.skip(1)) {
        path.lineTo(point.x, point.y);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_CanvasPainter oldDelegate) =>
      oldDelegate.strokes != strokes;
}

enum _CanvasContextAction { scaleUp, rotate, remove }

class _CanvasHint extends StatelessWidget {
  const _CanvasHint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .58),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(text, textAlign: TextAlign.center),
            ),
          ),
        ),
      );
}

class _CanvasData {
  const _CanvasData(
      {required this.references,
      required this.document,
      required this.instances,
      required this.tabs,
      required this.concepts});
  final List<ConceptReference> references;
  final CanvasDocument? document;
  final List<CanvasInstance> instances;
  final List<ConceptTab> tabs;
  final List<Concept> concepts;
}

/// Computes a viewport transform from durable instance geometry rather than
/// the full 2600px scene. This is intentionally derived only from stored
/// positions/scales/rotations: fitting never writes or normalizes a card.
Matrix4 _fitCanvasTransform(
  Iterable<CanvasInstance> instances,
  Size viewport,
) {
  final bounds = _CanvasBounds.fromInstances(instances);
  if (bounds == null || viewport.isEmpty) return Matrix4.identity();
  const padding = 72.0;
  final usableWidth = math.max(1.0, viewport.width - padding * 2);
  final usableHeight = math.max(1.0, viewport.height - padding * 2);
  final scale = math
      .min(usableWidth / bounds.width, usableHeight / bounds.height)
      .clamp(.35, 4.0)
      .toDouble();
  final dx = (viewport.width - bounds.width * scale) / 2 - bounds.left * scale;
  final dy = (viewport.height - bounds.height * scale) / 2 - bounds.top * scale;
  return Matrix4.diagonal3Values(scale, scale, 1)..setTranslationRaw(dx, dy, 0);
}

class _CanvasBounds {
  const _CanvasBounds(this.left, this.top, this.right, this.bottom);
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => math.max(1, right - left);
  double get height => math.max(1, bottom - top);

  static _CanvasBounds? fromInstances(Iterable<CanvasInstance> instances) {
    var hasInstance = false;
    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = -double.infinity;
    var maxY = -double.infinity;
    for (final instance in instances) {
      hasInstance = true;
      final width = 170 * instance.scale;
      final height = 210 * instance.scale;
      final cosine = math.cos(instance.rotation);
      final sine = math.sin(instance.rotation);
      for (final point in <Offset>[
        Offset.zero,
        Offset(width, 0),
        Offset(0, height),
        Offset(width, height),
      ]) {
        final x = instance.x + point.dx * cosine - point.dy * sine;
        final y = instance.y + point.dx * sine + point.dy * cosine;
        minX = math.min(minX, x);
        minY = math.min(minY, y);
        maxX = math.max(maxX, x);
        maxY = math.max(maxY, y);
      }
    }
    return hasInstance ? _CanvasBounds(minX, minY, maxX, maxY) : null;
  }
}

List<ConceptReference> _referencesForTab(
  List<ConceptReference> references,
  List<ConceptTodo> todos,
  String tabKey,
) {
  if (tabKey == ConceptTabKey.all) return references;
  if (tabKey == ConceptTabKey.todo) {
    final todoIds = todos.map((todo) => todo.referenceId).toSet();
    return references
        .where((reference) => todoIds.contains(reference.id))
        .toList();
  }
  final tabId = tabKey.substring(4);
  return references.where((reference) => reference.tabId == tabId).toList();
}

String _canvasTitle(String tabKey) => tabKey == ConceptTabKey.all
    ? 'Canvas · All'
    : tabKey == ConceptTabKey.todo
        ? 'Canvas · To-do'
        : 'Canvas';

File _photoFile(Photo photo) => File(photo.isStoredInApp
    ? PhotoPathHelper().getFullPath(photo.fileName)
    : photo.path);
