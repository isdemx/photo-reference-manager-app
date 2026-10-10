import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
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
    this.mobilePlatformOverride,
  });

  final CameraReferenceContext? referenceContext;

  /// Injectable so platform error/lifecycle paths are testable without a real
  /// device camera.
  final CameraRuntime? runtime;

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

class _LiveCameraViewfinder extends StatelessWidget {
  const _LiveCameraViewfinder({
    required this.session,
    required this.modules,
    required this.onSelectModule,
    required this.referenceContext,
  });

  final CameraPreviewSession session;
  final List<CameraModuleCapabilities> modules;
  final ValueChanged<CameraModuleCapabilities> onSelectModule;
  final CameraReferenceContext? referenceContext;

  @override
  Widget build(BuildContext context) {
    final capability = session.capabilities;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
                child: ColoredBox(
                    color: Colors.black, child: session.buildPreview())),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _CameraTopBar(
                module: capability,
                hasReference: referenceContext != null,
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 18,
              child: _CapabilityCard(
                capability: capability,
                modules: modules,
                onSelectModule: onSelectModule,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CameraTopBar extends StatelessWidget {
  const _CameraTopBar({required this.module, required this.hasReference});

  final CameraModuleCapabilities module;
  final bool hasReference;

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
          if (hasReference)
            Semantics(
              label: 'Concept reference is attached',
              child: Icon(Icons.image_outlined, color: Colors.white),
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

class _CapabilityCard extends StatelessWidget {
  const _CapabilityCard({
    required this.capability,
    required this.modules,
    required this.onSelectModule,
  });

  final CameraModuleCapabilities capability;
  final List<CameraModuleCapabilities> modules;
  final ValueChanged<CameraModuleCapabilities> onSelectModule;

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
              if (modules.length > 1)
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: capability.id,
                    isExpanded: true,
                    dropdownColor: Colors.grey.shade900,
                    iconEnabledColor: Colors.white,
                    style: const TextStyle(color: Colors.white),
                    items: modules
                        .map((module) => DropdownMenuItem<String>(
                              value: module.id,
                              child: Text(module.label),
                            ))
                        .toList(growable: false),
                    onChanged: (id) {
                      if (id == null || id == capability.id) return;
                      onSelectModule(
                        modules.firstWhere((module) => module.id == id),
                      );
                    },
                  ),
                )
              else
                Text(capability.label,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(
                capability.fovCalibration.isCalibrated
                    ? 'Calibrated field of view'
                    : 'FOV is not calibrated for this module yet.',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              if (capability.minZoom != null && capability.maxZoom != null)
                Text(
                  'Device zoom ${capability.minZoom!.toStringAsFixed(1)}–${capability.maxZoom!.toStringAsFixed(1)}×',
                  style: const TextStyle(color: Colors.white54, fontSize: 11),
                ),
            ],
          ),
        ),
      );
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
