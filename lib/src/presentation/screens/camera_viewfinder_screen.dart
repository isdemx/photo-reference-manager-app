import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/services/camera/camera_viewfinder_controls.dart';
import 'package:photographers_reference_app/src/services/camera/hive_camera_viewfinder_preferences.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

/// Mobile-only, capability-first camera foundation.
///
/// This screen owns permission, controller lifetime and app interruption
/// recovery. Lens-strip/UI polish, reference overlays, frozen stills and save
/// actions intentionally belong to C13–C15 rather than leaking partial state
/// into the platform layer.
class CameraViewfinderScreen extends StatefulWidget {
  const CameraViewfinderScreen({
    super.key,
    this.referenceContext,
    this.runtime,
    this.preferencesStore,
    this.mobilePlatformOverride,
  });

  final CameraReferenceContext? referenceContext;

  /// Injectable so platform error/lifecycle paths are testable without a real
  /// device camera.
  final CameraRuntime? runtime;

  /// C13 persists film-format and lens-rack choices independently of any
  /// Concept. Tests can supply a memory store without platform channels.
  final CameraViewfinderPreferencesStore? preferencesStore;

  /// Widget-test seam. Production always uses [isMobilePlatform].
  final bool? mobilePlatformOverride;

  @override
  State<CameraViewfinderScreen> createState() => _CameraViewfinderScreenState();
}

class _CameraViewfinderScreenState extends State<CameraViewfinderScreen>
    with WidgetsBindingObserver {
  late final CameraRuntime _runtime;
  CameraPreviewSession? _session;
  List<CameraModuleCapabilities> _modules = const <CameraModuleCapabilities>[];
  CameraAccessStatus? _status;
  String? _errorMessage;
  Future<void> _lifecycleQueue = Future<void>.value();
  int _generation = 0;
  bool _interrupted = false;
  bool _disposed = false;

  bool get _isMobile => widget.mobilePlatformOverride ?? isMobilePlatform;

  @override
  void initState() {
    super.initState();
    _runtime = widget.runtime ?? CameraPluginRuntime();
    WidgetsBinding.instance.addObserver(this);
    if (!_isMobile) {
      _status = CameraAccessStatus.unsupported;
      return;
    }
    // The rest of Refma is portrait-first. Reapply that rule both entering and
    // leaving a camera session so a platform preview cannot leak orientation.
    unawaited(SystemChrome.setPreferredOrientations(
      const <DeviceOrientation>[DeviceOrientation.portraitUp],
    ));
    _enqueueStart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isMobile) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _interrupted = true;
      _enqueueSuspend();
    } else if (state == AppLifecycleState.resumed && _interrupted) {
      _interrupted = false;
      _enqueueStart();
    }
  }

  /// Camera plugins do not permit a new controller while a previous native
  /// controller is releasing. Serialising every lifecycle transition prevents
  /// rapid inactive/paused/resumed notifications from opening both at once.
  void _enqueueStart({CameraModuleCapabilities? preferredModule}) {
    final generation = ++_generation;
    _lifecycleQueue = _lifecycleQueue
        .catchError((Object _) {})
        .then<void>((_) => _startSerial(generation, preferredModule));
  }

  void _enqueueSuspend() {
    ++_generation;
    _lifecycleQueue = _lifecycleQueue
        .catchError((Object _) {})
        .then<void>((_) => _suspendSerial());
  }

  Future<void> _startSerial(
    int generation,
    CameraModuleCapabilities? preferredModule,
  ) async {
    await _disposeCurrentSession();
    if (_isStale(generation)) return;
    _setState(() {
      _status = null;
      _errorMessage = null;
    });

    try {
      final permission = await _runtime.requestAccess();
      if (_isStale(generation)) return;
      if (permission != CameraAccessStatus.granted) {
        _setState(() {
          _status = permission;
          _errorMessage = _messageFor(permission);
        });
        return;
      }
      final modules = await _runtime.discoverModules();
      if (_isStale(generation)) return;
      if (modules.isEmpty) {
        _setState(() {
          _modules = modules;
          _status = CameraAccessStatus.noCamera;
          _errorMessage = _messageFor(CameraAccessStatus.noCamera);
        });
        return;
      }
      final preferred = preferredModule == null
          ? null
          : modules.where((item) => item.id == preferredModule.id).firstOrNull;
      final back = modules
          .where((item) => item.lensDirection.name == 'back')
          .firstOrNull;
      final module = preferred ?? back ?? modules.first;
      final session = await _runtime.start(module);
      if (_isStale(generation)) {
        await session.dispose();
        return;
      }
      _setState(() {
        _modules = modules;
        _session = session;
        _status = CameraAccessStatus.granted;
      });
    } on CameraRuntimeException catch (error) {
      if (_isStale(generation)) return;
      _setState(() {
        _status = error.status;
        _errorMessage = error.message;
      });
    } catch (_) {
      if (_isStale(generation)) return;
      _setState(() {
        _status = CameraAccessStatus.error;
        _errorMessage = _messageFor(CameraAccessStatus.error);
      });
    }
  }

  bool _isStale(int generation) => _disposed || generation != _generation;

  void _setState(VoidCallback update) {
    if (mounted) setState(update);
  }

  Future<void> _disposeCurrentSession() async {
    final session = _session;
    _session = null;
    if (session != null) await session.dispose();
  }

  /// Make the visual transition synchronous before waiting for a platform
  /// controller to release hardware. Otherwise an interrupted preview can
  /// remain painted for a frame while its controller is already disposed.
  Future<void> _suspendSerial() async {
    final session = _session;
    _session = null;
    _setState(() {
      _status = CameraAccessStatus.interrupted;
      _errorMessage = 'Camera paused while Refma was in the background.';
    });
    if (session != null) await session.dispose();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposed = true;
    _enqueueSuspend();
    if (_isMobile) {
      unawaited(SystemChrome.setPreferredOrientations(
        const <DeviceOrientation>[DeviceOrientation.portraitUp],
      ));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null && _status == CameraAccessStatus.granted) {
      return _LiveCameraViewfinder(
        session: session,
        modules: _modules,
        onSelectModule: (module) => _enqueueStart(preferredModule: module),
        referenceContext: widget.referenceContext,
        preferencesStore: widget.preferencesStore ??
            const HiveCameraViewfinderPreferencesStore(),
      );
    }
    return _CameraStatusScreen(
      status: _status,
      message: _errorMessage,
      onRetry: _isMobile ? _enqueueStart : null,
      onOpenSettings: _status == CameraAccessStatus.permanentlyDenied ||
              _status == CameraAccessStatus.restricted
          ? openAppSettings
          : null,
    );
  }
}

String _messageFor(CameraAccessStatus status) {
  switch (status) {
    case CameraAccessStatus.denied:
      return 'Camera access is needed to open the viewfinder.';
    case CameraAccessStatus.permanentlyDenied:
    case CameraAccessStatus.restricted:
      return 'Allow camera access for Refma in system settings, then try again.';
    case CameraAccessStatus.noCamera:
      return 'No camera module is available on this device.';
    case CameraAccessStatus.interrupted:
      return 'Camera paused. Return to Refma to continue.';
    case CameraAccessStatus.unsupported:
      return 'The Concept camera is available on iPhone and Android only.';
    case CameraAccessStatus.error:
      return 'The camera could not start. Check the device and try again.';
    case CameraAccessStatus.granted:
      return '';
  }
}

String _formatLens(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);

class _LiveCameraViewfinder extends StatefulWidget {
  const _LiveCameraViewfinder({
    required this.session,
    required this.modules,
    required this.onSelectModule,
    required this.referenceContext,
    required this.preferencesStore,
  });

  final CameraPreviewSession session;
  final List<CameraModuleCapabilities> modules;
  final ValueChanged<CameraModuleCapabilities> onSelectModule;
  final CameraReferenceContext? referenceContext;
  final CameraViewfinderPreferencesStore preferencesStore;

  @override
  State<_LiveCameraViewfinder> createState() => _LiveCameraViewfinderState();
}

class _LiveCameraViewfinderState extends State<_LiveCameraViewfinder> {
  late CameraViewfinderPreferences _preferences;
  bool _preferencesReady = false;

  CameraModuleCapabilities get _capability => widget.session.capabilities;

  @override
  void initState() {
    super.initState();
    _preferences = const CameraViewfinderPreferences();
    _loadPreferences();
  }

  @override
  void didUpdateWidget(covariant _LiveCameraViewfinder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      _ensureReachableSelection();
    }
  }

  Future<void> _loadPreferences() async {
    try {
      final loaded = await widget.preferencesStore.load();
      if (!mounted) return;
      setState(() {
        _preferences = loaded;
        _preferencesReady = true;
      });
      await _ensureReachableSelection();
    } catch (_) {
      if (!mounted) return;
      setState(() => _preferencesReady = true);
    }
  }

  List<double> get _selectableLenses => selectableFilmFocalLengths(
        calibration: _capability.fovCalibration,
        minimumZoom: _capability.minZoom,
        maximumZoom: _capability.maxZoom,
        preferred: _preferences.requestedLenses,
      );

  Future<void> _ensureReachableSelection() async {
    if (!_preferencesReady) return;
    final reachable = _selectableLenses;
    if (reachable.isEmpty) return;
    final selected = reachable.contains(_preferences.selectedLensMm)
        ? _preferences.selectedLensMm
        : nearestFilmFocalLength(reachable, _preferences.selectedLensMm);
    if (selected == _preferences.selectedLensMm) {
      await _applySelectedLens(selected);
      return;
    }
    final next = _preferences.copyWith(selectedLensMm: selected);
    if (mounted) setState(() => _preferences = next);
    await widget.preferencesStore.save(next);
    await _applySelectedLens(selected);
  }

  Future<void> _applySelectedLens(double focalLengthMm) async {
    final zoom = zoomForFilmFocalLength(
      calibration: _capability.fovCalibration,
      focalLengthMm: focalLengthMm,
      minimumZoom: _capability.minZoom,
      maximumZoom: _capability.maxZoom,
    );
    final session = widget.session;
    if (zoom != null && session is CameraZoomPreviewSession) {
      try {
        await session.setZoomLevel(zoom);
      } catch (_) {
        // The selected calibrated mark stays visible, but a plugin-specific
        // zoom failure must never substitute an invented camera angle.
      }
    }
  }

  Future<void> _selectLens(double focalLengthMm, {bool haptic = true}) async {
    if (!_selectableLenses.contains(focalLengthMm) ||
        focalLengthMm == _preferences.selectedLensMm) {
      return;
    }
    final next = _preferences.copyWith(selectedLensMm: focalLengthMm);
    setState(() => _preferences = next);
    if (haptic && !MediaQuery.disableAnimationsOf(context)) {
      unawaited(HapticFeedback.selectionClick());
    }
    await _applySelectedLens(focalLengthMm);
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {
      // Preference persistence is not allowed to interrupt a live preview.
    }
  }

  Future<void> _changeFormat(FilmWindowFormat format) async {
    final next = _preferences.copyWith(format: format);
    setState(() => _preferences = next);
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {}
  }

  Future<void> _setCustomWindow(CameraFilmWindow window) async {
    final next = _preferences.copyWith(
      format: FilmWindowFormat.custom,
      customWindow: window,
    );
    setState(() => _preferences = next);
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {}
  }

  Future<void> _addCustomLens() async {
    final result = await _showAddLensDialog(context);
    if (result == null) return;
    final custom = <double>{..._preferences.customLenses, result}.toList()
      ..sort();
    final quick = <double>{..._preferences.quickLenses, result}.toList()
      ..sort();
    final next = _preferences.copyWith(
      customLenses: custom,
      quickLenses: quick,
    );
    setState(() => _preferences = next);
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {}
    await _ensureReachableSelection();
  }

  Future<void> _manageLensRack() async {
    final updated = await _showLensRackDialog(
      context,
      quickLenses: _preferences.quickLenses,
      customLenses: _preferences.customLenses,
    );
    if (updated == null) return;
    final next = _preferences.copyWith(quickLenses: updated);
    setState(() => _preferences = next);
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {}
    await _ensureReachableSelection();
  }

  void _openFormatPicker() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final format in FilmWindowFormat.values)
              ListTile(
                title: Text(format.label),
                subtitle: format == FilmWindowFormat.custom
                    ? Text(_preferences.customWindow?.label ??
                        'Set a real film-gate width and height')
                    : null,
                trailing: _preferences.format == format
                    ? const Icon(Icons.check)
                    : null,
                onTap: () async {
                  if (format == FilmWindowFormat.custom) {
                    final custom = await _showCustomWindowDialog(sheetContext,
                        initial: _preferences.customWindow);
                    if (custom == null) return;
                    await _setCustomWindow(custom);
                  } else {
                    await _changeFormat(format);
                  }
                  if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final capability = _capability;
    final aspectRatio = _preferences.format.aspectRatio(
      customWindow: _preferences.customWindow,
    );
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
                child: ColoredBox(
                    color: Colors.black, child: widget.session.buildPreview())),
            Positioned.fill(
              child: IgnorePointer(
                child: _FilmWindowGuide(aspectRatio: aspectRatio),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _CameraTopBar(
                module: capability,
                hasReference: widget.referenceContext != null,
                formatLabel: _preferences.format == FilmWindowFormat.custom
                    ? _preferences.customWindow?.label ?? 'Custom'
                    : _preferences.format.label,
                onFormat: _openFormatPicker,
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _ViewfinderControls(
                capability: capability,
                modules: widget.modules,
                onSelectModule: widget.onSelectModule,
                preferencesReady: _preferencesReady,
                focalLengths: _selectableLenses,
                selectedFocalLength: _preferences.selectedLensMm,
                onSelectLens: _selectLens,
                onAddLens: _addCustomLens,
                onManageLenses: _manageLensRack,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraTopBar extends StatelessWidget {
  const _CameraTopBar({
    required this.module,
    required this.hasReference,
    required this.formatLabel,
    required this.onFormat,
  });

  final CameraModuleCapabilities module;
  final bool hasReference;
  final String formatLabel;
  final VoidCallback onFormat;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          IconButton(
            tooltip: 'Close camera',
            onPressed: () => Navigator.of(context).maybePop(),
            color: Colors.white,
            icon: const Icon(Icons.close),
          ),
          const Spacer(),
          TextButton(
            onPressed: onFormat,
            style: TextButton.styleFrom(foregroundColor: Colors.white),
            child: Text(formatLabel),
          ),
          if (hasReference)
            Semantics(
              label: 'Concept reference is attached',
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10),
                child: Icon(Icons.image_outlined, color: Colors.white),
              ),
            ),
          const SizedBox(width: 12),
          Semantics(
            label:
                '${module.label}, FOV calibration ${module.fovCalibration.isCalibrated ? 'available' : 'unavailable'}',
            child: const Icon(Icons.camera_alt_outlined, color: Colors.white),
          ),
        ],
      );
}

class _ViewfinderControls extends StatefulWidget {
  const _ViewfinderControls({
    required this.capability,
    required this.modules,
    required this.onSelectModule,
    required this.preferencesReady,
    required this.focalLengths,
    required this.selectedFocalLength,
    required this.onSelectLens,
    required this.onAddLens,
    required this.onManageLenses,
  });

  final CameraModuleCapabilities capability;
  final List<CameraModuleCapabilities> modules;
  final ValueChanged<CameraModuleCapabilities> onSelectModule;
  final bool preferencesReady;
  final List<double> focalLengths;
  final double selectedFocalLength;
  final ValueChanged<double> onSelectLens;
  final VoidCallback onAddLens;
  final VoidCallback onManageLenses;

  @override
  State<_ViewfinderControls> createState() => _ViewfinderControlsState();
}

class _ViewfinderControlsState extends State<_ViewfinderControls> {
  static const double _lensExtent = 64;
  double? _lastCrossedFocal;
  int _dragStartIndex = 0;
  double _dragDistance = 0;

  @override
  void initState() {
    super.initState();
    _lastCrossedFocal = widget.selectedFocalLength;
  }

  @override
  void didUpdateWidget(covariant _ViewfinderControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedFocalLength != widget.selectedFocalLength) {
      _lastCrossedFocal = widget.selectedFocalLength;
    }
  }

  void _selectCrossedLens(int index) {
    if (widget.focalLengths.isEmpty) return;
    final focal = widget.focalLengths[index];
    if (focal == _lastCrossedFocal) return;
    _lastCrossedFocal = focal;
    widget.onSelectLens(focal);
  }

  void _startLensDrag() {
    _dragStartIndex = widget.focalLengths.indexOf(widget.selectedFocalLength);
    if (_dragStartIndex < 0) _dragStartIndex = 0;
    _dragDistance = 0;
  }

  void _updateLensDrag(double deltaX, {required double visualLensExtent}) {
    if (widget.focalLengths.isEmpty) return;
    _dragDistance += deltaX;
    // The rack may be scaled down on a narrow device. Use its rendered mark
    // width rather than the unscaled layout width, so selection follows the
    // finger at the point it visibly crosses a mark.
    final index = (_dragStartIndex - _dragDistance / visualLensExtent)
        .round()
        .clamp(0, widget.focalLengths.length - 1);
    _selectCrossedLens(index);
  }

  void _stepLens(int delta) {
    if (widget.focalLengths.isEmpty) return;
    var index = widget.focalLengths.indexOf(widget.selectedFocalLength);
    if (index < 0) index = 0;
    _selectCrossedLens(
        (index + delta).clamp(0, widget.focalLengths.length - 1));
  }

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.modules.length > 1)
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: widget.capability.id,
                    isExpanded: true,
                    dropdownColor: Colors.grey.shade900,
                    iconEnabledColor: Colors.white,
                    style: const TextStyle(color: Colors.white),
                    items: widget.modules
                        .map((module) => DropdownMenuItem<String>(
                              value: module.id,
                              child: Text(module.label),
                            ))
                        .toList(growable: false),
                    onChanged: (id) {
                      if (id == null || id == widget.capability.id) return;
                      widget.onSelectModule(
                        widget.modules.firstWhere((module) => module.id == id),
                      );
                    },
                  ),
                )
              else
                Text(widget.capability.label,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                widget.capability.fovCalibration.isCalibrated
                    ? 'Calibrated field of view'
                    : 'FOV is not calibrated for this module yet.',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              if (!widget.preferencesReady)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  // Deliberately static: preference I/O must not keep the
                  // live camera render loop animating while the preview is
                  // already usable (and remains deterministic in tests).
                  child: Text(
                    'Loading camera controls…',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                )
              else if (widget.focalLengths.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Film lens controls are unavailable until this module is calibrated.',
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                )
              else ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        label: 'Film lens selector',
                        hint: 'Swipe to choose a calibrated film focal length',
                        onIncrease: () => _stepLens(1),
                        onDecrease: () => _stepLens(-1),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final visualLensExtent = math.min(
                              _lensExtent,
                              constraints.maxWidth / widget.focalLengths.length,
                            );
                            return Listener(
                              key: const Key('film-lens-drag-surface'),
                              behavior: HitTestBehavior.opaque,
                              onPointerDown: (_) => _startLensDrag(),
                              onPointerMove: (details) => _updateLensDrag(
                                details.delta.dx,
                                visualLensExtent: visualLensExtent,
                              ),
                              child: SizedBox(
                                height: 44,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (final focal in widget.focalLengths)
                                        _LensMark(
                                          focalLength: focal,
                                          selected: focal ==
                                              widget.selectedFocalLength,
                                          onTap: () =>
                                              widget.onSelectLens(focal),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Edit lens rack',
                      onPressed: widget.onManageLenses,
                      color: Colors.white,
                      icon: const Icon(Icons.tune),
                    ),
                    IconButton(
                      tooltip: 'Add custom lens',
                      onPressed: widget.onAddLens,
                      color: Colors.white,
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ],
              if (widget.capability.minZoom != null &&
                  widget.capability.maxZoom != null)
                Text(
                  'Device zoom ${widget.capability.minZoom!.toStringAsFixed(1)}–${widget.capability.maxZoom!.toStringAsFixed(1)}×',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
            ],
          ),
        ),
      );
}

class _LensMark extends StatelessWidget {
  const _LensMark({
    required this.focalLength,
    required this.selected,
    required this.onTap,
  });

  final double focalLength;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: _ViewfinderControlsState._lensExtent,
        child: Center(
          child: Semantics(
            button: true,
            selected: selected,
            label: '${_formatLens(focalLength)} millimetres',
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onTap,
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white
                      : Colors.white.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  '${_formatLens(focalLength)} mm',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _FilmWindowGuide extends StatelessWidget {
  const _FilmWindowGuide({required this.aspectRatio});

  final double aspectRatio;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final fitted = fittedFilmWindow(
            availableWidth: constraints.maxWidth,
            availableHeight: constraints.maxHeight,
            aspectRatio: aspectRatio,
          );
          return Center(
            child: Semantics(
              label: 'Film framing guide',
              child: Container(
                width: fitted.width,
                height: fitted.height,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .72),
                    width: 1.25,
                  ),
                ),
              ),
            ),
          );
        },
      );
}

Future<double?> _showAddLensDialog(BuildContext context) async {
  final controller = TextEditingController();
  String? error;
  final result = await showDialog<double>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: const Text('Add custom lens'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Focal length (mm)',
            errorText: error,
          ),
          onSubmitted: (_) {
            final value = double.tryParse(controller.text.trim());
            if (value == null || !value.isFinite || value <= 0) {
              setDialogState(
                  () => error = 'Enter a positive millimetre value.');
              return;
            }
            Navigator.of(dialogContext).pop(value);
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final value = double.tryParse(controller.text.trim());
              if (value == null || !value.isFinite || value <= 0) {
                setDialogState(
                    () => error = 'Enter a positive millimetre value.');
                return;
              }
              Navigator.of(dialogContext).pop(value);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return result;
}

Future<List<double>?> _showLensRackDialog(
  BuildContext context, {
  required List<double> quickLenses,
  required List<double> customLenses,
}) async {
  final available =
      <double>{...standardFilmFocalLengths, ...customLenses}.toList()..sort();
  final selected = <double>{...quickLenses};
  return showDialog<List<double>>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: const Text('Lens rack'),
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Choose the lenses shown in the quick strip.'),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: available.length,
                  itemBuilder: (_, index) {
                    final focal = available[index];
                    return CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${_formatLens(focal)} mm'),
                      value: selected.contains(focal),
                      onChanged: (enabled) {
                        setDialogState(() {
                          if (enabled ?? false) {
                            selected.add(focal);
                          } else {
                            selected.remove(focal);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: selected.isEmpty
                ? null
                : () {
                    final result = selected.toList()..sort();
                    Navigator.of(dialogContext).pop(result);
                  },
            child: const Text('Done'),
          ),
        ],
      ),
    ),
  );
}

Future<CameraFilmWindow?> _showCustomWindowDialog(
  BuildContext context, {
  CameraFilmWindow? initial,
}) async {
  final width = TextEditingController(
      text: initial == null ? '' : _formatLens(initial.widthMm));
  final height = TextEditingController(
      text: initial == null ? '' : _formatLens(initial.heightMm));
  String? error;
  final result = await showDialog<CameraFilmWindow>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (_, setDialogState) => AlertDialog(
        title: const Text('Custom film window'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: width,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Width (mm)'),
            ),
            TextField(
              controller: height,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration:
                  InputDecoration(labelText: 'Height (mm)', errorText: error),
              onSubmitted: (_) => _completeCustomWindow(
                dialogContext,
                width,
                height,
                onError: (message) => setDialogState(() => error = message),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () => _completeCustomWindow(
              dialogContext,
              width,
              height,
              onError: (message) => setDialogState(() => error = message),
            ),
            child: const Text('Use window'),
          ),
        ],
      ),
    ),
  );
  width.dispose();
  height.dispose();
  return result;
}

void _completeCustomWindow(
  BuildContext context,
  TextEditingController width,
  TextEditingController height, {
  required ValueChanged<String> onError,
}) {
  final widthMm = double.tryParse(width.text.trim());
  final heightMm = double.tryParse(height.text.trim());
  if (widthMm == null ||
      heightMm == null ||
      !widthMm.isFinite ||
      !heightMm.isFinite ||
      widthMm <= 0 ||
      heightMm <= 0) {
    onError('Enter positive width and height in millimetres.');
    return;
  }
  Navigator.of(context)
      .pop(CameraFilmWindow(widthMm: widthMm, heightMm: heightMm));
}

class _CameraStatusScreen extends StatelessWidget {
  const _CameraStatusScreen({
    required this.status,
    required this.message,
    required this.onRetry,
    required this.onOpenSettings,
  });

  final CameraAccessStatus? status;
  final String? message;
  final VoidCallback? onRetry;
  final Future<bool> Function()? onOpenSettings;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Camera')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status == null) const CircularProgressIndicator(),
                if (status != null) ...[
                  Icon(_iconFor(status!), size: 44),
                  const SizedBox(height: 16),
                  Text(message ?? _messageFor(status!),
                      textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  if (onRetry != null)
                    FilledButton(
                        onPressed: onRetry, child: const Text('Try again')),
                  if (onOpenSettings != null)
                    TextButton(
                      onPressed: () => onOpenSettings!(),
                      child: const Text('Open settings'),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
}

IconData _iconFor(CameraAccessStatus status) => switch (status) {
      CameraAccessStatus.denied ||
      CameraAccessStatus.permanentlyDenied ||
      CameraAccessStatus.restricted =>
        Icons.no_photography_outlined,
      CameraAccessStatus.noCamera ||
      CameraAccessStatus.unsupported =>
        Icons.camera_alt_outlined,
      CameraAccessStatus.interrupted => Icons.pause_circle_outline,
      _ => Icons.error_outline,
    };

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
