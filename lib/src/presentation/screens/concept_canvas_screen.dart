import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/concept_canvas_placement.dart';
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
  late ConceptRepository _repository;
  late Future<_CanvasData> _data;
  bool _drawMode = false;
  bool _movingInstance = false;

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
    );
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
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
  Future<void> _saveInstance(CanvasInstance instance) =>
      _repository.saveCanvasInstance(instance);

  Future<void> _removeInstance(CanvasInstance instance) async {
    await _repository.removeCanvasInstance(instance.id);
    final reloaded = _load();
    if (mounted) {
      setState(() {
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
          final photos = context.select<PhotoBloc, List<Photo>>(
            (bloc) => bloc.state is PhotoLoaded
                ? (bloc.state as PhotoLoaded).photos
                : const <Photo>[],
          );
          final photoById = {for (final photo in photos) photo.id: photo};
          final referenceById = {
            for (final ref in data.references) ref.id: ref
          };
          return Scaffold(
            appBar: AppBar(
              leading: IconButton(
                tooltip: 'References',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.arrow_back),
              ),
              title: Text(_canvasTitle(widget.tabKey)),
              actions: [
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
            body: Stack(
              children: [
                InteractiveViewer(
                  key: _viewerKey,
                  transformationController: _transform,
                  constrained: false,
                  panEnabled: !_drawMode && !_movingInstance,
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
                            if (referenceById[instance.referenceId]
                                case final ref?)
                              _CanvasReferenceInstance(
                                key: Key('canvas-instance-${instance.id}'),
                                instance: instance,
                                photo: photoById[ref.photoId],
                                onChanged: _saveInstance,
                                onRemove: () => _removeInstance(instance),
                                onMoveStart: () => setState(() {
                                  _movingInstance = true;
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
                              child:
                                  Text('Add a reference to start arranging.'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (_drawMode)
                  const Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: _CanvasHint('Draw mode — draw on the workspace'),
                  )
                else
                  const Positioned(
                    left: 16,
                    right: 16,
                    bottom: 16,
                    child: _CanvasHint(
                        'Drag the handle to move · pinch the workspace to pan and zoom'),
                  ),
              ],
            ),
          );
        },
      );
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
  });
  final CanvasInstance instance;
  final Photo? photo;
  final Future<void> Function(CanvasInstance) onChanged;
  final Future<void> Function() onRemove;
  final VoidCallback onMoveStart;
  final VoidCallback onMoveEnd;
  final Offset Function(Offset globalPosition) toScene;

  @override
  State<_CanvasReferenceInstance> createState() =>
      _CanvasReferenceInstanceState();
}

class _CanvasReferenceInstanceState extends State<_CanvasReferenceInstance> {
  late CanvasInstance _instance;
  Offset? _lastMoveScenePoint;
  Future<void> _writeTail = Future<void>.value();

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
    _writeTail =
        _writeTail.catchError((_) {}).then((_) => widget.onChanged(instance));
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
          angle: _instance.rotation,
          child: Transform.scale(
            scale: _instance.scale,
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 3,
              borderRadius: BorderRadius.circular(10),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: 170,
                height: 210,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.photo != null &&
                        _photoFile(widget.photo!).existsSync())
                      Image.file(_photoFile(widget.photo!), fit: BoxFit.cover)
                    else
                      const ColoredBox(
                        color: Color(0xFF282828),
                        child: Center(
                            child: Icon(Icons.image_not_supported_outlined)),
                      ),
                    Align(
                      alignment: Alignment.topLeft,
                      child: Listener(
                        key: Key('canvas-move-${_instance.id}'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (event) {
                          _lastMoveScenePoint = widget.toScene(event.position);
                          widget.onMoveStart();
                        },
                        onPointerMove: _onMovePointer,
                        onPointerUp: (_) {
                          _lastMoveScenePoint = null;
                          widget.onMoveEnd();
                          _persist(_instance);
                        },
                        onPointerCancel: (_) {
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
      required this.instances});
  final List<ConceptReference> references;
  final CanvasDocument? document;
  final List<CanvasInstance> instances;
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
