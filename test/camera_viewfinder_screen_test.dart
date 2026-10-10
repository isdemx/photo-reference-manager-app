import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/screens/camera_viewfinder_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';

void main() {
  final backModule = CameraModuleCapabilities(
    id: 'back-1',
    label: 'Back camera',
    lensDirection: CameraLensDirection.back,
    sensorOrientation: 90,
  );
  final frontModule = CameraModuleCapabilities(
    id: 'front-1',
    label: 'Front camera',
    lensDirection: CameraLensDirection.front,
    sensorOrientation: 90,
  );

  test('unknown FOV is explicit and never invents a focal length', () {
    const calibration = CameraFovCalibration.unavailable();

    expect(calibration.isCalibrated, isFalse);
    expect(calibration.horizontalDegrees, isNull);
    expect(calibration.verticalDegrees, isNull);
    expect(
        calibration.supportedFilmFocalLengths(<double>[24, 35, 50]), isEmpty);
  });

  test(
      'native module calibration exposes only physically reachable film lenses',
      () {
    const calibration = CameraFovCalibration.calibrated(
      horizontalDegrees: 73.74,
      verticalDegrees: 53.13,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 24,
      deviceModel: 'Physical test device',
      source: 'Camera2 test metadata',
    );

    final zoomed = calibration.withZoomRange(minimumZoom: 1, maximumZoom: 3);
    expect(zoomed.supportsFilmFocalLength(18), isFalse);
    expect(zoomed.supportedFilmFocalLengths(<double>[18, 24, 35, 50, 85]),
        <double>[24, 35, 50]);
    expect(zoomed.minimumEquivalentFocalLengthMm, 24);
    expect(zoomed.maximumEquivalentFocalLengthMm, 72);
  });

  testWidgets(
      'native calibration provider maps a record by its exact module ID',
      (tester) async {
    const channel = MethodChannel('refma/camera_capabilities');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getModuleCalibrations');
      return <Object?>[
        <Object?, Object?>{
          'moduleName': 'camera-id-7',
          'deviceModel': 'Pixel test',
          'source': 'Camera2 metadata',
          'horizontalDegrees': 73.74,
          'verticalDegrees': 53.13,
          'minimumEquivalentFocalLengthMm': 24.0,
          'maximumEquivalentFocalLengthMm': 52.0,
        },
        <Object?, Object?>{'moduleName': 'malformed'},
      ];
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    const provider = NativeCameraCalibrationProvider(channel: channel);
    final calibrations = await provider.readCalibrations();

    expect(calibrations.keys, <String>['camera-id-7']);
    expect(calibrations['camera-id-7']!.deviceModel, 'Pixel test');
    expect(calibrations['camera-id-7']!.supportsFilmFocalLength(24), isTrue);
    expect(calibrations['camera-id-7']!.supportsFilmFocalLength(18), isFalse);
  });

  testWidgets('shows no-camera recovery state from actual capability discovery',
      (tester) async {
    final runtime = _FakeRuntime(modules: const <CameraModuleCapabilities>[]);

    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();

    expect(find.text('No camera module is available on this device.'),
        findsOneWidget);
    expect(runtime.startCalls, 0);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('retries a denied permission and starts a real preview session',
      (tester) async {
    final runtime = _FakeRuntime(
      access: <CameraAccessStatus>[
        CameraAccessStatus.denied,
        CameraAccessStatus.granted,
      ],
      modules: <CameraModuleCapabilities>[backModule],
    );

    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();
    expect(find.text('Camera access is needed to open the viewfinder.'),
        findsOneWidget);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
    expect(runtime.startCalls, 1);
    expect(find.text('FOV is not calibrated for this module yet.'),
        findsOneWidget);
  });

  testWidgets('releases and rebuilds the camera after an app interruption',
      (tester) async {
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);

    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();
    final initialSession = runtime.sessions.single;
    expect(initialSession.disposed, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    expect(initialSession.disposed, isTrue);
    expect(runtime.startCalls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(runtime.startCalls, 2);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
  });

  testWidgets('never opens a new session before delayed interruption teardown',
      (tester) async {
    final releaseFirstSession = Completer<void>();
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      disposalGate: releaseFirstSession,
    );

    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();
    final first = runtime.sessions.single;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(first.disposeStarted, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    // Resume has been queued but the native camera remains owned by the first
    // session until its delayed teardown resolves.
    expect(runtime.startCalls, 1);

    releaseFirstSession.complete();
    await tester.pumpAndSettle();
    expect(first.disposed, isTrue);
    expect(runtime.startCalls, 2);
  });

  testWidgets(
      'module switch releases current session and surfaces module error',
      (tester) async {
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule, frontModule],
      startErrors: <String, CameraRuntimeException>{
        frontModule.id: const CameraRuntimeException(
          CameraAccessStatus.error,
          'Front module is unavailable.',
        ),
      },
    );

    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();
    final first = runtime.sessions.single;

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Front camera').last);
    await tester.pumpAndSettle();

    expect(first.disposed, isTrue);
    expect(runtime.startCalls, 2);
    expect(find.text('Front module is unavailable.'), findsOneWidget);
  });

  test('camera entry is allowed only for matching Concept viewer context', () {
    final photo = _photo();

    expect(
      canOpenConceptCamera(
        isMobile: true,
        referenceContext: null,
        photo: photo,
      ),
      isFalse,
    );
    expect(
      canOpenConceptCamera(
        isMobile: true,
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
        ),
        photo: photo,
      ),
      isTrue,
    );
    expect(
      canOpenConceptCamera(
        isMobile: false,
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
        ),
        photo: photo,
      ),
      isFalse,
    );
  });

  testWidgets('does not advertise a camera on an unsupported platform',
      (tester) async {
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);

    await tester.pumpWidget(_host(runtime, mobile: false));
    await tester.pumpAndSettle();

    expect(
        find.text(
            'The Concept camera is available on iPhone and Android only.'),
        findsOneWidget);
    expect(runtime.accessCalls, 0);
  });
}

Widget _host(_FakeRuntime runtime, {bool mobile = true}) => MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: mobile,
      ),
    );

Photo _photo() => Photo(
      id: 'photo-1',
      path: '/missing/photo.jpg',
      fileName: 'photo.jpg',
      folderIds: <String>[],
      tagIds: <String>[],
      dateAdded: DateTime(2026),
      sortOrder: 0,
      mediaType: 'image',
    );

class _FakeRuntime implements CameraRuntime {
  _FakeRuntime({
    List<CameraAccessStatus>? access,
    required this.modules,
    this.disposalGate,
    this.startErrors = const <String, CameraRuntimeException>{},
  }) : _access = access ?? <CameraAccessStatus>[CameraAccessStatus.granted];

  final List<CameraAccessStatus> _access;
  final List<CameraModuleCapabilities> modules;
  final Completer<void>? disposalGate;
  final Map<String, CameraRuntimeException> startErrors;
  final List<_FakeSession> sessions = <_FakeSession>[];
  int accessCalls = 0;
  int startCalls = 0;

  @override
  Future<CameraAccessStatus> requestAccess() async {
    final index = accessCalls++;
    return _access[index < _access.length ? index : _access.length - 1];
  }

  @override
  Future<List<CameraModuleCapabilities>> discoverModules() async => modules;

  @override
  Future<CameraPreviewSession> start(CameraModuleCapabilities module) async {
    startCalls += 1;
    final error = startErrors[module.id];
    if (error != null) throw error;
    final session = _FakeSession(
      module.copyWith(minZoom: 1, maxZoom: 3),
      disposalGate: disposalGate,
    );
    sessions.add(session);
    return session;
  }
}

class _FakeSession implements CameraPreviewSession {
  _FakeSession(this.capabilities, {this.disposalGate});

  @override
  final CameraModuleCapabilities capabilities;
  final Completer<void>? disposalGate;
  bool disposed = false;
  bool disposeStarted = false;

  @override
  Widget buildPreview() => const SizedBox(key: Key('fake-camera-preview'));

  @override
  Future<void> dispose() async {
    disposeStarted = true;
    if (disposalGate != null) await disposalGate!.future;
    disposed = true;
  }
}
