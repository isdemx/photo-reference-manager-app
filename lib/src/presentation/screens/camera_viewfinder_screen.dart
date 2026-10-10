import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photographers_reference_app/src/data/repositories/photo_repository_impl.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/services/camera/camera_capture_persistence.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/services/camera/camera_reference_overlay.dart';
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
    this.referenceOverlayLoader,
    this.capturePersistence,
    this.phoneGalleryExporter,
    this.mobilePlatformOverride,
  });

  final CameraReferenceContext? referenceContext;

  /// Injectable so platform error/lifecycle paths are testable without a real
  /// device camera.
  final CameraRuntime? runtime;

  /// C13 persists film-format and lens-rack choices independently of any
  /// Concept. Tests can supply a memory store without platform channels.
  final CameraViewfinderPreferencesStore? preferencesStore;

  /// Injectable image decode seam. Production prepares a source image once
  /// per mode change; tests can supply an in-memory reference without files.
  final CameraReferenceOverlayLoader? referenceOverlayLoader;

  final CameraCapturePersistence? capturePersistence;
  final PhoneGalleryExporter? phoneGalleryExporter;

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
    unawaited(SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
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
      unawaited(SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: const <SystemUiOverlay>[SystemUiOverlay.bottom],
      ));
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
      final backModules = modules
          .where((item) => item.lensDirection.name == 'back')
          .toList(growable: false);
      // A planning finder should start at the widest real rear module. The
      // previous first-item choice usually selected the wide 1× camera, even
      // when iOS had already exposed a calibrated ultra-wide 0.5× module.
      final rankedBackModules = List<CameraModuleCapabilities>.of(backModules)
        ..sort((a, b) {
          final aMinimum = a.fovCalibration.minimumEquivalentFocalLengthMm ??
              double.infinity;
          final bMinimum = b.fovCalibration.minimumEquivalentFocalLengthMm ??
              double.infinity;
          return aMinimum.compareTo(bMinimum);
        });
      final back = rankedBackModules.firstOrNull;
      final module = preferred ?? back ?? modules.first;
      final session = await _runtime.start(module);
      if (_isStale(generation)) {
        await session.dispose();
        return;
      }
      _setState(() {
        // Refma's finder is explicitly a rear-camera planning tool. The
        // selfie camera is neither exposed nor offered as a module choice.
        _modules = backModules.isEmpty
            ? <CameraModuleCapabilities>[module]
            : backModules;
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
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge),
      );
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
        referenceOverlayLoader: widget.referenceOverlayLoader,
        capturePersistence: widget.capturePersistence,
        phoneGalleryExporter: widget.phoneGalleryExporter,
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
    required this.referenceOverlayLoader,
    required this.capturePersistence,
    required this.phoneGalleryExporter,
  });

  final CameraPreviewSession session;
  final List<CameraModuleCapabilities> modules;
  final ValueChanged<CameraModuleCapabilities> onSelectModule;
  final CameraReferenceContext? referenceContext;
  final CameraViewfinderPreferencesStore preferencesStore;
  final CameraReferenceOverlayLoader? referenceOverlayLoader;
  final CameraCapturePersistence? capturePersistence;
  final PhoneGalleryExporter? phoneGalleryExporter;

  @override
  State<_LiveCameraViewfinder> createState() => _LiveCameraViewfinderState();
}

class _LiveCameraViewfinderState extends State<_LiveCameraViewfinder> {
  late CameraViewfinderPreferences _preferences;
  bool _preferencesReady = false;
  CameraReferenceOverlayMode _referenceMode = CameraReferenceOverlayMode.color;
  CameraReferenceOverlayImage? _referenceImage;
  bool _referenceLoading = false;
  bool _referenceEnabled = true;
  bool _holdReferenceHidden = false;
  // A reference is intentionally quiet on first entry. Opacity, rather than a
  // second toggle, is its single source of truth: 0% means hidden.
  double _referenceOpacity = .1;
  double _referenceFit = 0;
  bool _referenceFlipped = false;
  bool _portraitGuide = false;
  bool _lensRailVisible = false;
  late CameraOverlayTransform _referenceTransform;
  CameraCapturedStill? _frozenStill;
  CameraOverlayTransform _frozenTransform = const CameraOverlayTransform();
  CameraOverlayTransform? _frozenTransformAtGestureStart;
  bool _capturingStill = false;
  bool _savingToRefma = false;
  bool _exportingToPhone = false;
  String? _savedRefmaPhotoId;
  bool _exportedToPhone = false;
  final Set<Future<void>> _pendingStillPersistence = <Future<void>>{};
  final Set<String> _retainedStillPaths = <String>{};
  int _referenceLoadGeneration = 0;
  late final CameraReferenceOverlayCache _referenceCache;

  CameraModuleCapabilities get _capability => widget.session.capabilities;

  @override
  void initState() {
    super.initState();
    _preferences = const CameraViewfinderPreferences();
    _referenceTransform = const CameraOverlayTransform();
    _referenceCache = CameraReferenceOverlayCache(
      loader: widget.referenceOverlayLoader,
    );
    _loadPreferences();
    _loadReferenceImage();
  }

  @override
  void didUpdateWidget(covariant _LiveCameraViewfinder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      _ensureReachableSelection();
    }
    if (oldWidget.referenceContext != widget.referenceContext) {
      if (oldWidget.referenceContext != null) {
        _referenceCache.invalidate(oldWidget.referenceContext!);
      }
      _referenceTransform = const CameraOverlayTransform();
      _referenceImage = null;
      _referenceEnabled = true;
      _referenceOpacity = .1;
      _referenceFit = 0;
      _loadReferenceImage();
    }
  }

  Future<void> _loadReferenceImage() async {
    final reference = widget.referenceContext;
    if (reference == null) return;
    final generation = ++_referenceLoadGeneration;
    setState(() => _referenceLoading = true);
    final image = await _referenceCache.load(reference, _referenceMode);
    if (!mounted || generation != _referenceLoadGeneration) return;
    setState(() {
      _referenceLoading = false;
      _referenceImage = image;
      _referenceEnabled = image != null && _referenceOpacity > 0;
    });
  }

  Future<void> _setReferenceMode(CameraReferenceOverlayMode mode) async {
    if (_referenceMode == mode) return;
    setState(() {
      _referenceMode = mode;
    });
    await _loadReferenceImage();
  }

  Future<void> _freezePreview() async {
    final session = widget.session;
    if (session is! CameraStillCaptureSession || _capturingStill) return;
    setState(() => _capturingStill = true);
    try {
      final still = await session.captureCleanStill();
      if (!mounted) return;
      setState(() {
        _frozenStill = still;
        _frozenTransform = const CameraOverlayTransform();
        _savedRefmaPhotoId = null;
        _exportedToPhone = false;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not freeze this preview.')),
        );
      }
    } finally {
      if (mounted) setState(() => _capturingStill = false);
    }
  }

  void _continueLivePreview() {
    final still = _frozenStill;
    setState(() {
      _frozenStill = null;
      _frozenTransform = const CameraOverlayTransform();
      _frozenTransformAtGestureStart = null;
      _savedRefmaPhotoId = null;
      _exportedToPhone = false;
    });
    if (still != null) unawaited(_cleanupAfterPersistence(still));
  }

  CameraCaptureSaveRequest? _saveRequest() {
    final still = _frozenStill;
    if (still == null) return null;
    return CameraCaptureSaveRequest(
      still: still,
      formatLabel: _preferences.format == FilmWindowFormat.custom
          ? _preferences.customWindow?.label ?? 'Custom'
          : _preferences.format.label,
      focalLengthMm: _preferences.selectedLensMm,
      referenceContext: widget.referenceContext,
    );
  }

  CameraCapturePersistence _resolveCapturePersistence() =>
      widget.capturePersistence ??
      RepositoryCameraCapturePersistence(
        RepositoryProvider.of<PhotoRepositoryImpl>(context),
      );

  Future<void> _saveToRefma() async {
    final request = _saveRequest();
    if (request == null || _savingToRefma || _savedRefmaPhotoId != null) return;
    setState(() => _savingToRefma = true);
    Future<Photo>? save;
    Future<void>? saveBarrier;
    try {
      save = _resolveCapturePersistence().saveToRefma(request).then((photo) {
        // This callback is deliberately part of the tracked operation, so a
        // simultaneous Continue cannot clean a managed-path capture in the
        // microtask gap between durable save and lifecycle bookkeeping.
        if (photo.path == request.still.path) {
          _retainedStillPaths.add(request.still.path);
        }
        return photo;
      });
      saveBarrier = _trackStillPersistence(save);
      final photo = await save;
      if (!mounted) return;
      // Most camera plugins return a cache file and the repository copies it.
      // A plugin is nevertheless allowed to return a file already in Refma's
      // managed media directory. In that case PhotoRepository deliberately
      // retains the same path, so Continue/dispose must not delete it.
      // Durable Gallery write succeeded. Refreshing its BLoC projection cannot
      // alter the save transaction or the clean source pixel data.
      try {
        context.read<PhotoBloc>().add(LoadPhotos());
      } on ProviderNotFoundException {
        // Lightweight viewfinder hosts (including platform/widget harnesses)
        // need not own the Gallery projection. The repository write remains
        // valid and the next normal Gallery entry will read it from storage.
      }
      setState(() => _savedRefmaPhotoId = photo.id);
      _showSaveMessage('Saved to Refma Gallery.');
    } on CameraCapturePersistenceException catch (error) {
      if (mounted) _showSaveMessage(error.message);
    } catch (_) {
      if (mounted) _showSaveMessage('Refma could not save this frame.');
    } finally {
      if (saveBarrier != null) {
        // A previously requested Continue/dispose may now safely clean a
        // non-retained cache still. No await is required for UI responsiveness.
        final still = _frozenStill;
        if (still == null) unawaited(_cleanupAfterPersistence(request.still));
      }
      if (mounted) setState(() => _savingToRefma = false);
    }
  }

  Future<void> _exportToPhoneGallery() async {
    final still = _frozenStill;
    if (still == null || _exportingToPhone || _exportedToPhone) return;
    setState(() => _exportingToPhone = true);
    Future<void>? export;
    Future<void>? exportBarrier;
    try {
      export =
          (widget.phoneGalleryExporter ?? const NativePhoneGalleryExporter())
              .exportCleanStill(still.path);
      exportBarrier = _trackStillPersistence(export);
      await export;
      if (!mounted) return;
      setState(() => _exportedToPhone = true);
      _showSaveMessage('Saved to phone gallery.');
    } on PhoneGalleryExportException catch (error) {
      if (mounted) _showGalleryExportError(error);
    } catch (_) {
      if (mounted) _showSaveMessage('Could not save to the phone gallery.');
    } finally {
      if (exportBarrier != null) {
        if (_frozenStill == null) unawaited(_cleanupAfterPersistence(still));
      }
      if (mounted) setState(() => _exportingToPhone = false);
    }
  }

  Future<void> _trackStillPersistence<T>(Future<T> operation) {
    // Normalise typed futures so both Refma and phone saves participate in
    // the same cleanup barrier without changing their original error flow.
    final barrier = operation.then<void>((_) {}, onError: (_, __) {});
    _pendingStillPersistence.add(barrier);
    // Do not make [barrier] wait on a callback which refers to itself. That
    // creates a circular completion dependency in a dispose/Continue race.
    unawaited(barrier.then<void>(
      (_) => _pendingStillPersistence.remove(barrier),
      onError: (_, __) => _pendingStillPersistence.remove(barrier),
    ));
    return barrier;
  }

  Future<void> _cleanupAfterPersistence(CameraCapturedStill still) async {
    if (_pendingStillPersistence.isNotEmpty) {
      await Future.wait<void>(_pendingStillPersistence.toList());
    }
    if (_retainedStillPaths.contains(still.path)) return;
    await _discardTemporaryStill(still);
  }

  void _showSaveMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _showGalleryExportError(PhoneGalleryExportException error) {
    final denied = error.failure == PhoneGalleryExportFailure.permissionDenied;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error.message),
        action: denied
            ? SnackBarAction(
                label: 'Settings',
                onPressed: () => unawaited(openAppSettings()),
              )
            : null,
      ),
    );
  }

  Future<void> _discardTemporaryStill(CameraCapturedStill still) async {
    // The plugin owns the clean frame until C15 offers an explicit save. Do
    // not touch injected in-memory previews, and tolerate platform cache
    // cleanup racing this best-effort discard.
    if (still.previewImage != null || still.path.isEmpty) return;
    try {
      final file = File(still.path);
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      // Cache cleanup must never prevent returning to a live preview.
    }
  }

  @override
  void dispose() {
    final still = _frozenStill;
    if (still != null) unawaited(_cleanupAfterPersistence(still));
    super.dispose();
  }

  void _onFrozenScaleStart(ScaleStartDetails details) {
    if (_frozenStill == null) return;
    _frozenTransformAtGestureStart = _frozenTransform;
  }

  void _onFrozenScaleUpdate(ScaleUpdateDetails details) {
    final initial = _frozenTransformAtGestureStart;
    if (_frozenStill == null || initial == null) return;
    final size = MediaQuery.sizeOf(context);
    setState(() {
      _frozenTransform = CameraOverlayTransform(
        scale: (initial.scale * details.scale).clamp(.5, 8).toDouble(),
        offsetX: initial.offsetX + details.focalPointDelta.dx / size.width,
        offsetY: initial.offsetY + details.focalPointDelta.dy / size.height,
      );
    });
  }

  Future<void> _loadPreferences() async {
    try {
      final loaded = await widget.preferencesStore.load();
      if (!mounted) return;
      setState(() {
        _preferences = loaded;
        _portraitGuide = loaded.portraitGuide;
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

  List<double> get _displayLenses {
    final base = _capability.fovCalibration.minimumEquivalentFocalLengthMm;
    final minimumZoom = _capability.minZoom;
    final maximumZoom = _capability.maxZoom;
    if (base != null &&
        minimumZoom != null &&
        maximumZoom != null &&
        base > 0) {
      final minimum = base * minimumZoom;
      final maximum = base * maximumZoom;
      return _preferences.requestedLenses
          .where((focal) => focal >= minimum - .001 && focal <= maximum + .001)
          .toList(growable: false);
    }
    return _selectableLenses.isEmpty
        ? _preferences.requestedLenses
        : _selectableLenses;
  }

  Future<void> _ensureReachableSelection() async {
    if (!_preferencesReady) return;
    final reachable = _displayLenses;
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
    final calibratedZoom = zoomForFilmFocalLength(
      calibration: _capability.fovCalibration,
      focalLengthMm: focalLengthMm,
      minimumZoom: _capability.minZoom,
      maximumZoom: _capability.maxZoom,
    );
    final zoom = calibratedZoom ??
        approximateZoomForFilmFocalLength(
          focalLengthMm: focalLengthMm,
          minimumZoom: _capability.minZoom,
          maximumZoom: _capability.maxZoom,
          baseEquivalentFocalLengthMm:
              _capability.fovCalibration.minimumEquivalentFocalLengthMm ?? 26,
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
    if (!_displayLenses.contains(focalLengthMm) ||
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
    const formats = <FilmWindowFormat>[
      FilmWindowFormat.format135,
      FilmWindowFormat.format16x9,
      FilmWindowFormat.format16x10,
      FilmWindowFormat.format1x1,
      FilmWindowFormat.format4x5,
      FilmWindowFormat.format6x7,
    ];
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final format in formats)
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

  Future<void> _toggleGuideOrientation() async {
    if (_preferences.format == FilmWindowFormat.format1x1) return;
    final portrait = !_portraitGuide;
    final next = _preferences.copyWith(portraitGuide: portrait);
    setState(() {
      _portraitGuide = portrait;
      _preferences = next;
    });
    if (!MediaQuery.disableAnimationsOf(context)) {
      unawaited(HapticFeedback.selectionClick());
    }
    try {
      await widget.preferencesStore.save(next);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final capability = _capability;
    final safePadding = MediaQuery.paddingOf(context);
    final baseAspectRatio = _preferences.format.aspectRatio(
      customWindow: _preferences.customWindow,
    );
    final aspectRatio = _portraitGuide && baseAspectRatio != 1
        ? 1 / baseAspectRatio
        : baseAspectRatio;
    final hasReference = widget.referenceContext != null;
    final frozen = _frozenStill != null;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // The controls are a fixed bottom dock, not part of the
                  // format-dependent viewfinder flow. This keeps the lens
                  // rail and reference panel anchored when a wide 3:2 frame
                  // is selected, while giving the frame the entire width.
                  final topClearance = safePadding.top + 44.0;
                  const lensRackHeight = 40.0;
                  final shutterBottom = safePadding.bottom + 8.0;
                  final shutterClearance = shutterBottom + 70.0 + 8.0;
                  const referenceHeight = 108.0;
                  const referenceGap = 8.0;
                  const guideGap = 8.0;
                  final referenceBottom = shutterClearance;
                  final controlsBottom = hasReference
                      ? referenceBottom + referenceHeight
                      : shutterClearance;
                  final lensBottom = controlsBottom + referenceGap;
                  final guideBottom = controlsBottom +
                      (_lensRailVisible
                          ? referenceGap + lensRackHeight + guideGap
                          : guideGap);
                  final guide = fittedFilmWindow(
                    availableWidth: constraints.maxWidth,
                    availableHeight:
                        (constraints.maxHeight - topClearance - guideBottom)
                            .clamp(1.0, constraints.maxHeight),
                    aspectRatio: aspectRatio,
                  );
                  final guideLeft = (constraints.maxWidth - guide.width) / 2;
                  final guideTop = topClearance;
                  final lensTop =
                      constraints.maxHeight - lensBottom - lensRackHeight;
                  final referenceTop =
                      constraints.maxHeight - referenceBottom - referenceHeight;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        left: guideLeft,
                        top: guideTop,
                        width: guide.width,
                        height: guide.height,
                        child: Semantics(
                          label: 'Film framing guide',
                          child: SizedBox(
                            width: guide.width,
                            height: guide.height,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: .88),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: _CameraReferencePreviewSurface(
                                    livePreview: widget.session.buildPreview(),
                                    frozenStill: _frozenStill,
                                    referenceImage: _referenceImage,
                                    referenceFrame:
                                        widget.referenceContext?.initialFrame,
                                    referenceEnabled: _referenceEnabled,
                                    referenceTemporarilyHidden:
                                        _holdReferenceHidden,
                                    referenceOpacity: _referenceOpacity,
                                    referenceFit: _referenceFit,
                                    referenceFlipped: _referenceFlipped,
                                    referenceTransform: _referenceTransform,
                                    sharedFrozenTransform: _frozenTransform,
                                    frozen: frozen,
                                    onScaleStart: _onFrozenScaleStart,
                                    onScaleUpdate: _onFrozenScaleUpdate,
                                    onHoldStart: () {
                                      if (_referenceEnabled) {
                                        setState(
                                            () => _holdReferenceHidden = true);
                                      }
                                    },
                                    onHoldEnd: () {
                                      if (_holdReferenceHidden) {
                                        setState(
                                            () => _holdReferenceHidden = false);
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        left: 10,
                        right: 10,
                        top: lensTop,
                        height: lensRackHeight,
                        child: IgnorePointer(
                          ignoring: !_lensRailVisible,
                          child: AnimatedOpacity(
                            opacity: _lensRailVisible ? 1 : 0,
                            duration: const Duration(milliseconds: 140),
                            child: _ViewfinderControls(
                              capability: capability,
                              modules: widget.modules,
                              onSelectModule: widget.onSelectModule,
                              preferencesReady: _preferencesReady,
                              focalLengths: _displayLenses,
                              selectedFocalLength: _preferences.selectedLensMm,
                              onSelectLens: _selectLens,
                              onAddLens: _addCustomLens,
                              onManageLenses: _manageLensRack,
                            ),
                          ),
                        ),
                      ),
                      if (hasReference)
                        Positioned(
                          left: 10,
                          right: 10,
                          top: referenceTop,
                          height: referenceHeight,
                          child: _ReferenceOverlayControls(
                            loading: _referenceLoading,
                            available: _referenceImage != null,
                            opacity: _referenceOpacity,
                            fit: _referenceFit,
                            mode: _referenceMode,
                            flipped: _referenceFlipped,
                            onOpacityChanged: (value) => setState(() {
                              _referenceOpacity = value;
                              _referenceEnabled = value > 0;
                            }),
                            onFitChanged: (value) =>
                                setState(() => _referenceFit = value),
                            onToggleFit: () => setState(
                              () => _referenceFit = _referenceFit < .5 ? 1 : 0,
                            ),
                            onMode: _setReferenceMode,
                            onFlip: () => setState(
                                () => _referenceFlipped = !_referenceFlipped),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Positioned(
              top: safePadding.top,
              left: 0,
              right: 0,
              child: _CameraTopBar(
                focalLabel: '${_formatLens(_preferences.selectedLensMm)}mm',
                lensRailVisible: _lensRailVisible,
                onToggleLensRail: () => setState(
                  () => _lensRailVisible = !_lensRailVisible,
                ),
                formatLabel: _preferences.format == FilmWindowFormat.custom
                    ? _preferences.customWindow?.label ?? 'Custom'
                    : _preferences.format == FilmWindowFormat.format135
                        ? '3:2'
                        : _preferences.format.label,
                onFormat: _openFormatPicker,
                portrait: _portraitGuide,
                canRotate: baseAspectRatio != 1,
                onRotate: _toggleGuideOrientation,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: safePadding.bottom + 8,
              child: Center(
                child: frozen
                    ? _FrozenSaveActions(
                        savingToRefma: _savingToRefma,
                        exportingToPhone: _exportingToPhone,
                        savedToRefma: _savedRefmaPhotoId != null,
                        exportedToPhone: _exportedToPhone,
                        onSaveToRefma: _saveToRefma,
                        onExportToPhone: _exportToPhoneGallery,
                        onContinue: _continueLivePreview,
                      )
                    : Semantics(
                        key: const Key('camera-shutter-button'),
                        button: true,
                        label: 'Freeze preview',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: widget.session is CameraStillCaptureSession &&
                                  !_capturingStill
                              ? _freezePreview
                              : null,
                          child: Container(
                            width: 70,
                            height: 70,
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: Colors.black,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 3),
                            ),
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                color: Color(0xfff4f3ee),
                                shape: BoxShape.circle,
                              ),
                              child: _capturingStill
                                  ? const Padding(
                                      padding: EdgeInsets.all(18),
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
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

class _FrozenSaveActions extends StatelessWidget {
  const _FrozenSaveActions({
    required this.savingToRefma,
    required this.exportingToPhone,
    required this.savedToRefma,
    required this.exportedToPhone,
    required this.onSaveToRefma,
    required this.onExportToPhone,
    required this.onContinue,
  });

  final bool savingToRefma;
  final bool exportingToPhone;
  final bool savedToRefma;
  final bool exportedToPhone;
  final VoidCallback onSaveToRefma;
  final VoidCallback onExportToPhone;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: .68),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const Key('save-to-refma'),
                tooltip: savedToRefma ? 'Saved to Refma' : 'Save to Refma',
                onPressed: savedToRefma || savingToRefma ? null : onSaveToRefma,
                icon: savingToRefma
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(savedToRefma ? Icons.check : Icons.save_alt),
              ),
              IconButton(
                key: const Key('save-to-phone-gallery'),
                tooltip: exportedToPhone
                    ? 'Saved to phone gallery'
                    : 'Save to phone gallery',
                onPressed: exportedToPhone || exportingToPhone
                    ? null
                    : onExportToPhone,
                icon: exportingToPhone
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(exportedToPhone ? Icons.check : Icons.add_to_photos),
              ),
              const Divider(height: 8),
              IconButton(
                key: const Key('continue-live-preview'),
                tooltip: 'Continue',
                onPressed: onContinue,
                icon: const Icon(Icons.play_arrow),
              ),
            ],
          ),
        ),
      );
}

/// The preview stack deliberately has no save action. It paints a live session
/// or one temporary clean still and, in frozen state, applies one shared
/// transform to that still and the reference. The reference keeps its own
/// composition transform underneath, so toggling it off/on never changes the
/// photographer's frozen framing.
class _CameraReferencePreviewSurface extends StatelessWidget {
  const _CameraReferencePreviewSurface({
    required this.livePreview,
    required this.frozenStill,
    required this.referenceImage,
    required this.referenceFrame,
    required this.referenceEnabled,
    required this.referenceTemporarilyHidden,
    required this.referenceOpacity,
    required this.referenceFit,
    required this.referenceFlipped,
    required this.referenceTransform,
    required this.sharedFrozenTransform,
    required this.frozen,
    required this.onScaleStart,
    required this.onScaleUpdate,
    required this.onHoldStart,
    required this.onHoldEnd,
  });

  final Widget livePreview;
  final CameraCapturedStill? frozenStill;
  final CameraReferenceOverlayImage? referenceImage;
  final CameraReferenceFrame? referenceFrame;
  final bool referenceEnabled;
  final bool referenceTemporarilyHidden;
  final double referenceOpacity;
  final double referenceFit;
  final bool referenceFlipped;
  final CameraOverlayTransform referenceTransform;
  final CameraOverlayTransform sharedFrozenTransform;
  final bool frozen;
  final GestureScaleStartCallback onScaleStart;
  final GestureScaleUpdateCallback onScaleUpdate;
  final GestureLongPressCallback onHoldStart;
  final GestureLongPressUpCallback onHoldEnd;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final shared = frozen
              ? _transformedLayer(
                  size: size,
                  transform: sharedFrozenTransform,
                  child: _baseAndReference(),
                )
              : _baseAndReference();
          return Listener(
            // The overlay disappears during the hold. A raw pointer-up listener
            // remains mounted even though the image child was removed, whereas
            // a child-only recognizer can miss the matching long-press end.
            onPointerUp: referenceEnabled ? (_) => onHoldEnd() : null,
            onPointerCancel: referenceEnabled ? (_) => onHoldEnd() : null,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onLongPressStart: referenceEnabled ? (_) => onHoldStart() : null,
              onLongPressEnd: referenceEnabled ? (_) => onHoldEnd() : null,
              onLongPressCancel: referenceEnabled ? onHoldEnd : null,
              onScaleStart: frozen ? onScaleStart : null,
              onScaleUpdate: frozen ? onScaleUpdate : null,
              child: ClipRect(child: SizedBox.expand(child: shared)),
            ),
          );
        },
      );

  Widget _baseAndReference() => Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Colors.black,
            child: frozenStill == null
                ? livePreview
                : Image(
                    image: frozenStill!.previewImage ??
                        FileImage(File(frozenStill!.path)),
                    key: const Key('frozen-clean-still'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const ColoredBox(
                      color: Colors.black,
                      child: Center(
                        child: Text(
                          'Frozen still is unavailable.',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
          ),
          if (referenceEnabled &&
              !referenceTemporarilyHidden &&
              referenceImage != null)
            _ReferenceOverlayImage(
              image: referenceImage!,
              frame: referenceFrame,
              opacity: referenceOpacity,
              fit: referenceFit,
              flipped: referenceFlipped,
              transform: referenceTransform,
            ),
        ],
      );

  Widget _transformedLayer({
    required Size size,
    required CameraOverlayTransform transform,
    required Widget child,
  }) =>
      Transform.translate(
        key: const Key('frozen-shared-transform'),
        offset: Offset(
            transform.offsetX * size.width, transform.offsetY * size.height),
        child: Transform.scale(scale: transform.scale, child: child),
      );
}

class _ReferenceOverlayImage extends StatefulWidget {
  const _ReferenceOverlayImage({
    required this.image,
    required this.frame,
    required this.opacity,
    required this.fit,
    required this.flipped,
    required this.transform,
  });

  final CameraReferenceOverlayImage image;
  final CameraReferenceFrame? frame;
  final double opacity;
  final double fit;
  final bool flipped;
  final CameraOverlayTransform transform;

  @override
  State<_ReferenceOverlayImage> createState() => _ReferenceOverlayImageState();
}

class _ReferenceOverlayImageState extends State<_ReferenceOverlayImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  double? _sourceAspectRatio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant _ReferenceOverlayImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.provider != widget.image.provider) _resolveImage();
  }

  void _resolveImage() {
    final next = widget.image.provider.resolve(
      createLocalImageConfiguration(context),
    );
    if (identical(next, _stream)) return;
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    final listener = ImageStreamListener((info, _) {
      final ratio = info.image.width / info.image.height;
      if (mounted && ratio != _sourceAspectRatio) {
        setState(() => _sourceAspectRatio = ratio);
      }
    });
    _stream = next;
    _listener = listener;
    next.addListener(listener);
  }

  @override
  void dispose() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final frameAspect = constraints.maxWidth / constraints.maxHeight;
            final coverScale = referenceCoverScaleFromContain(
              sourceAspectRatio: _sourceAspectRatio ?? frameAspect,
              frameAspectRatio: frameAspect,
            );
            final fitScale =
                1 + (coverScale - 1) * widget.fit.clamp(0, 1).toDouble();
            return Opacity(
              opacity: widget.opacity.clamp(0, 1).toDouble(),
              child: Transform.translate(
                key: const Key('camera-reference-frame-translation'),
                offset: Offset(
                  widget.transform.offsetX * .25 * constraints.maxWidth,
                  widget.transform.offsetY * .25 * constraints.maxHeight,
                ),
                child: Transform.scale(
                  key: const Key('camera-reference-frame-transform'),
                  scaleX: (widget.flipped ? -1 : 1) *
                      widget.transform.scale *
                      fitScale,
                  scaleY: widget.transform.scale * fitScale,
                  alignment: Alignment.center,
                  child: SizedBox.expand(
                    child: Image(
                      image: widget.image.provider,
                      key: const Key('camera-reference-overlay'),
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Minimum scale needed to move a contained source to an exact cover fit.
/// The scale is relative to [BoxFit.contain], so it is always at least one.
double referenceCoverScaleFromContain({
  required double sourceAspectRatio,
  required double frameAspectRatio,
}) {
  if (sourceAspectRatio <= 0 || frameAspectRatio <= 0) return 1;
  return sourceAspectRatio >= frameAspectRatio
      ? sourceAspectRatio / frameAspectRatio
      : frameAspectRatio / sourceAspectRatio;
}

class _ReferenceOverlayControls extends StatelessWidget {
  const _ReferenceOverlayControls({
    required this.loading,
    required this.available,
    required this.opacity,
    required this.fit,
    required this.mode,
    required this.flipped,
    required this.onOpacityChanged,
    required this.onFitChanged,
    required this.onToggleFit,
    required this.onMode,
    required this.onFlip,
  });

  final bool loading;
  final bool available;
  final double opacity;
  final double fit;
  final CameraReferenceOverlayMode mode;
  final bool flipped;
  final ValueChanged<double> onOpacityChanged;
  final ValueChanged<double> onFitChanged;
  final VoidCallback onToggleFit;
  final ValueChanged<CameraReferenceOverlayMode> onMode;
  final VoidCallback onFlip;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xff191d23).withValues(alpha: .96),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    loading
                        ? 'Loading…'
                        : available
                            ? 'Reference'
                            : 'Reference unavailable',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _CameraThinSlider(
                      semanticLabel: 'Reference visibility',
                      value: opacity,
                      enabled: available && !loading,
                      onChanged: onOpacityChanged,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${(opacity * 100).round()}%',
                    style: const TextStyle(
                      color: Colors.lightBlueAccent,
                      fontSize: 13,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                  _ReferenceFitControl(
                    value: fit,
                    enabled: available && !loading,
                    onChanged: onFitChanged,
                    onToggle: onToggleFit,
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  for (final candidate in CameraReferenceOverlayMode.values)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 5),
                        child: _ReferenceModeButton(
                          label: candidate.label,
                          selected: candidate == mode,
                          onTap: available && !loading
                              ? () => onMode(candidate)
                              : null,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Flip reference horizontally',
                    color: flipped ? Colors.lightBlueAccent : Colors.white,
                    onPressed: available && !loading ? onFlip : null,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.flip),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _ReferenceFitControl extends StatefulWidget {
  const _ReferenceFitControl({
    required this.value,
    required this.enabled,
    required this.onChanged,
    required this.onToggle,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback onToggle;

  @override
  State<_ReferenceFitControl> createState() => _ReferenceFitControlState();
}

class _ReferenceFitControlState extends State<_ReferenceFitControl> {
  static const _travel = 108.0;
  bool _held = false;
  double _startValue = 0;
  double _startY = 0;
  int? _lastEndpoint;

  void _start(LongPressStartDetails details) {
    if (!widget.enabled) return;
    setState(() => _held = true);
    _startValue = widget.value;
    _startY = details.globalPosition.dy;
    _lastEndpoint = null;
  }

  void _move(LongPressMoveUpdateDetails details) {
    if (!_held) return;
    final next = (_startValue + (_startY - details.globalPosition.dy) / _travel)
        .clamp(0.0, 1.0);
    widget.onChanged(next);
    final endpoint = next == 0
        ? 0
        : next == 1
            ? 1
            : null;
    if (endpoint != null && endpoint != _lastEndpoint) {
      unawaited(HapticFeedback.selectionClick());
    }
    _lastEndpoint = endpoint;
  }

  void _end() {
    if (_held) setState(() => _held = false);
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Reference fit',
        value: widget.value == 0
            ? 'Contain'
            : widget.value == 1
                ? 'Cover'
                : '${(widget.value * 100).round()} percent toward cover',
        increasedValue:
            '${((widget.value + .1).clamp(0, 1) * 100).round()} percent toward cover',
        decreasedValue:
            '${((widget.value - .1).clamp(0, 1) * 100).round()} percent toward cover',
        button: true,
        onTap: widget.enabled ? widget.onToggle : null,
        onIncrease: widget.enabled
            ? () => widget.onChanged((widget.value + .1).clamp(0, 1))
            : null,
        onDecrease: widget.enabled
            ? () => widget.onChanged((widget.value - .1).clamp(0, 1))
            : null,
        child: Tooltip(
          message: 'Tap to toggle Contain/Cover · hold and slide to adjust',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.enabled ? widget.onToggle : null,
            onLongPressStart: widget.enabled ? _start : null,
            onLongPressMoveUpdate: widget.enabled ? _move : null,
            onLongPressEnd: widget.enabled ? (_) => _end() : null,
            onLongPressCancel: widget.enabled ? _end : null,
            child: SizedBox.square(
              dimension: 44,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  if (_held)
                    Positioned(
                      bottom: 39,
                      height: 116,
                      left: 14,
                      right: 14,
                      child: IgnorePointer(
                        child: CustomPaint(
                          key: const Key('reference-fit-slider'),
                          painter: _ReferenceFitSliderPainter(widget.value),
                        ),
                      ),
                    ),
                  DecoratedBox(
                    key: const Key('reference-fit-button'),
                    decoration: BoxDecoration(
                      color: const Color(0xff292e36),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _held
                            ? const Color(0xff55baf5)
                            : Colors.white.withValues(alpha: .12),
                      ),
                    ),
                    child: const SizedBox.square(
                      dimension: 34,
                      child:
                          Icon(Icons.fit_screen, size: 20, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _ReferenceFitSliderPainter extends CustomPainter {
  const _ReferenceFitSliderPainter(this.value);

  final double value;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final top = 6.0;
    final bottom = size.height - 6;
    final y = bottom - (bottom - top) * value.clamp(0, 1);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(x - 1, top, x + 1, bottom),
        const Radius.circular(2),
      ),
      Paint()..color = Colors.white.withValues(alpha: .24),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(x - 1.5, y, x + 1.5, bottom),
        const Radius.circular(2),
      ),
      Paint()..color = const Color(0xff55baf5),
    );
    canvas.drawCircle(
      Offset(x, y),
      6,
      Paint()..color = const Color(0xff55baf5),
    );
  }

  @override
  bool shouldRepaint(covariant _ReferenceFitSliderPainter oldDelegate) =>
      oldDelegate.value != value;
}

/// Mirrors Refma's quiet editing sliders: a thin track and a restrained,
/// precise thumb rather than a stock Material control.
class _CameraThinSlider extends StatelessWidget {
  const _CameraThinSlider({
    required this.semanticLabel,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String semanticLabel;
  final double value;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
        label: '$semanticLabel ${(value * 100).round()}%',
        slider: true,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 2,
            activeTrackColor: const Color(0xff55baf5),
            inactiveTrackColor: Colors.white.withValues(alpha: .17),
            thumbColor: const Color(0xff55baf5),
            overlayColor: const Color(0xff55baf5).withValues(alpha: .16),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 13),
          ),
          child: SizedBox(
            height: 30,
            child: Slider(
              value: value.clamp(0, 1).toDouble(),
              onChanged: enabled ? onChanged : null,
            ),
          ),
        ),
      );
}

class _ReferenceModeButton extends StatelessWidget {
  const _ReferenceModeButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? const Color(0xff43596a) : const Color(0xff292e36),
        borderRadius: BorderRadius.circular(11),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Center(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          ),
        ),
      );
}

class _CameraTopBar extends StatelessWidget {
  const _CameraTopBar({
    required this.focalLabel,
    required this.lensRailVisible,
    required this.onToggleLensRail,
    required this.formatLabel,
    required this.onFormat,
    required this.portrait,
    required this.canRotate,
    required this.onRotate,
  });

  final String focalLabel;
  final bool lensRailVisible;
  final VoidCallback onToggleLensRail;
  final String formatLabel;
  final VoidCallback onFormat;
  final bool portrait;
  final bool canRotate;
  final VoidCallback onRotate;

  @override
  Widget build(BuildContext context) => SizedBox(
        key: const Key('camera-top-bar'),
        height: 44,
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close camera',
              onPressed: () => Navigator.of(context).maybePop(),
              color: Colors.white,
              iconSize: 22,
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close),
            ),
            const Spacer(),
            _CameraHeaderChip(
              tooltip:
                  lensRailVisible ? 'Hide focal lengths' : 'Show focal lengths',
              onTap: onToggleLensRail,
              child: SizedBox(
                height: 18,
                child: Center(
                  child: Text(
                    focalLabel,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 5),
            Material(
              key: const Key('camera-format-chip'),
              color: const Color(0xff20252d),
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: onFormat,
                child: SizedBox(
                  height: 34,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(formatLabel,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 13)),
                        const Icon(Icons.keyboard_arrow_down,
                            size: 18, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (canRotate)
              IconButton(
                tooltip:
                    portrait ? 'Use landscape frame' : 'Use portrait frame',
                onPressed: onRotate,
                color: Colors.white,
                iconSize: 21,
                constraints:
                    const BoxConstraints.tightFor(width: 42, height: 44),
                padding: EdgeInsets.zero,
                icon: Icon(portrait
                    ? Icons.screen_rotation_alt
                    : Icons.screen_rotation),
              ),
            const SizedBox(width: 2),
          ],
        ),
      );
}

class _CameraHeaderChip extends StatelessWidget {
  const _CameraHeaderChip({
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          key: const Key('camera-focal-chip'),
          color: const Color(0xff20252d),
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              height: 34,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: child,
              ),
            ),
          ),
        ),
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
  static const double _lensExtent = 56;
  double? _lastCrossedFocal;
  late final ScrollController _scrollController;
  bool _isProgrammaticScroll = false;
  bool _isDragging = false;
  int _wheelDragStartIndex = 0;
  double _wheelDragDistance = 0;

  @override
  void initState() {
    super.initState();
    _lastCrossedFocal = widget.selectedFocalLength;
    _scrollController = ScrollController()..addListener(_selectCenteredLens);
    if (widget.preferencesReady) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _centerSelected());
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_selectCenteredLens)
      ..dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ViewfinderControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!_isDragging &&
            oldWidget.selectedFocalLength != widget.selectedFocalLength) ||
        (!oldWidget.preferencesReady && widget.preferencesReady)) {
      _lastCrossedFocal = widget.selectedFocalLength;
      WidgetsBinding.instance.addPostFrameCallback((_) => _centerSelected());
    }
  }

  void _selectCrossedLens(int index) {
    if (widget.focalLengths.isEmpty) return;
    final focal = widget.focalLengths[index];
    if (focal == _lastCrossedFocal) return;
    _lastCrossedFocal = focal;
    widget.onSelectLens(focal);
  }

  void _selectCenteredLens() {
    // Pointer drag uses the raw, intentionally reversed film-wheel mapping
    // below. Letting the ListView's physical offset select at the same time
    // made both sources fight over the active focal length. The controller is
    // still useful for accessibility, trackpads and post-drag settling.
    if (_isProgrammaticScroll ||
        _isDragging ||
        !_scrollController.hasClients ||
        widget.focalLengths.isEmpty) {
      return;
    }
    final index = (_scrollController.offset / _lensExtent)
        .round()
        .clamp(0, widget.focalLengths.length - 1);
    _selectCrossedLens(index);
  }

  void _beginWheelDrag() {
    _isDragging = true;
    _wheelDragStartIndex =
        widget.focalLengths.indexOf(widget.selectedFocalLength);
    if (_wheelDragStartIndex < 0) _wheelDragStartIndex = 0;
    _wheelDragDistance = 0;
  }

  void _updateWheelDrag(double deltaX) {
    if (widget.focalLengths.isEmpty) return;
    _wheelDragDistance += deltaX;
    final index =
        (_wheelDragStartIndex - _wheelDragDistance / (_lensExtent * .75))
            .round()
            .clamp(0, widget.focalLengths.length - 1);
    _selectCrossedLens(index);
  }

  void _endWheelDrag() {
    if (!_isDragging) return;
    _isDragging = false;
    _snapToSelected();
  }

  void _centerSelected() {
    if (!_scrollController.hasClients || widget.focalLengths.isEmpty) return;
    var index = widget.focalLengths.indexOf(widget.selectedFocalLength);
    if (index < 0) index = 0;
    final target = (index * _lensExtent)
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    if ((_scrollController.offset - target).abs() < 1) return;
    _isProgrammaticScroll = true;
    _scrollController.jumpTo(target);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _isProgrammaticScroll = false;
    });
  }

  void _snapToSelected() {
    if (!_scrollController.hasClients || widget.focalLengths.isEmpty) return;
    var index = widget.focalLengths.indexOf(widget.selectedFocalLength);
    if (index < 0) index = 0;
    final target = (index * _lensExtent)
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    if ((_scrollController.offset - target).abs() < .5) return;
    _isProgrammaticScroll = true;
    _scrollController
        .animateTo(
      target,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOutCubic,
    )
        .whenComplete(() {
      if (mounted) _isProgrammaticScroll = false;
    });
  }

  void _tapLens(double focalLength) {
    widget.onSelectLens(focalLength);
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerSelected());
  }

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: .62),
        borderRadius: BorderRadius.circular(18),
        child: Semantics(
          label: 'Film focal length slider',
          child: LayoutBuilder(
            builder: (context, constraints) => Stack(
              alignment: Alignment.center,
              children: [
                Listener(
                  key: const Key('film-lens-drag-surface'),
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => _beginWheelDrag(),
                  onPointerMove: (details) =>
                      _updateWheelDrag(details.delta.dx),
                  onPointerUp: (_) => _endWheelDrag(),
                  onPointerCancel: (_) => _endWheelDrag(),
                  child: SizedBox(
                    height: 32,
                    child: NotificationListener<ScrollEndNotification>(
                      onNotification: (_) {
                        _snapToSelected();
                        return false;
                      },
                      child: ListView.builder(
                        controller: _scrollController,
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        padding: EdgeInsets.symmetric(
                          horizontal: (constraints.maxWidth - _lensExtent) / 2,
                        ),
                        itemCount: widget.focalLengths.length,
                        itemBuilder: (context, index) {
                          final focal = widget.focalLengths[index];
                          return _LensMark(
                            focalLength: focal,
                            selected: focal == widget.selectedFocalLength,
                            onTap: () => _tapLens(focal),
                          );
                        },
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: Container(
                    width: 1,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: .4),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ],
            ),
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
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: .94)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '${_formatLens(focalLength)}mm',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: TextStyle(
                    fontSize: selected ? 15 : 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected
                        ? Colors.black
                        : Colors.white.withValues(alpha: .58),
                  ),
                ),
              ),
            ),
          ),
        ),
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
