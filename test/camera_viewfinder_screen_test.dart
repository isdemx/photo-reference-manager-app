import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/screens/camera_viewfinder_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/services/camera/camera_reference_overlay.dart';
import 'package:photographers_reference_app/src/services/camera/camera_viewfinder_controls.dart';
import 'package:photographers_reference_app/src/services/camera/camera_capture_persistence.dart';
import 'package:image/image.dart' as image;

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

  test('reference cover scale is the minimum scale above contain', () {
    expect(
      referenceCoverScaleFromContain(
        sourceAspectRatio: 3 / 2,
        frameAspectRatio: 4 / 5,
      ),
      closeTo(1.875, .0001),
    );
    expect(
      referenceCoverScaleFromContain(
        sourceAspectRatio: 4 / 5,
        frameAspectRatio: 3 / 2,
      ),
      closeTo(1.875, .0001),
    );
    expect(
      referenceCoverScaleFromContain(
        sourceAspectRatio: 1,
        frameAspectRatio: 1,
      ),
      1,
    );
  });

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
    // Digital zoom stays a controller capability, not a fabricated optical
    // calibration. A one-module 24 mm camera must not gain 35/50 mm marks.
    expect(zoomed.supportedFilmFocalLengths(<double>[18, 24, 35, 50, 85]),
        <double>[24]);
    expect(zoomed.minimumEquivalentFocalLengthMm, 24);
    expect(zoomed.maximumEquivalentFocalLengthMm, 24);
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

  testWidgets('reapplies selected physical zoom to a replacement session',
      (tester) async {
    const calibration = CameraFovCalibration.calibrated(
      horizontalDegrees: 70,
      verticalDegrees: 50,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 50,
      deviceModel: 'Test phone',
      source: 'Native test data',
    );
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[
        backModule.copyWith(fovCalibration: calibration),
      ],
    );
    final preferences = MemoryCameraViewfinderPreferencesStore(
      const CameraViewfinderPreferences(
        quickLenses: <double>[24, 50],
        selectedLensMm: 50,
      ),
    );

    await tester.pumpWidget(_host(runtime, preferences: preferences));
    await tester.pumpAndSettle();
    expect(runtime.sessions.single.zoomLevels, hasLength(1));
    expect(runtime.sessions.single.zoomLevels.single, closeTo(50 / 24, .001));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(runtime.sessions, hasLength(2));
    expect(runtime.sessions.last.zoomLevels, hasLength(1));
    expect(runtime.sessions.last.zoomLevels.single, closeTo(50 / 24, .001));
  });

  testWidgets('lens strip changes selection while a finger crosses a mark',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const calibration = CameraFovCalibration.calibrated(
      horizontalDegrees: 70,
      verticalDegrees: 50,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 50,
      deviceModel: 'Test phone',
      source: 'Native test data',
    );
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[
        backModule.copyWith(fovCalibration: calibration),
      ],
    );
    final preferences = MemoryCameraViewfinderPreferencesStore(
      const CameraViewfinderPreferences(
        quickLenses: <double>[24, 28, 35, 50],
        selectedLensMm: 24,
      ),
    );

    await tester.pumpWidget(_host(runtime, preferences: preferences));
    await tester.pumpAndSettle();
    final session = runtime.sessions.single;
    expect(session.zoomLevels, <double>[1]);

    final selector = find.byKey(const Key('film-lens-drag-surface'));
    final gesture = await tester.startGesture(tester.getCenter(selector));
    // A small move crosses exactly the first visible mark. The assertion is
    // deliberately made before pointer-up so this cannot be a ScrollEnd snap.
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 50));

    // This assertion happens before gesture-up/ScrollEnd: C13 selects as the
    // finger crosses a mark instead of deferring every state change to snap.
    expect(session.zoomLevels.length, greaterThan(1));
    expect(session.zoomLevels.last, closeTo(28 / 24, .001));
    await gesture.up();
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

  testWidgets('shows only calibrated film lenses and a real film window',
      (tester) async {
    const calibrated = CameraFovCalibration.calibrated(
      horizontalDegrees: 70,
      verticalDegrees: 50,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 85,
      deviceModel: 'Test phone',
      source: 'Native test data',
    );
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[
        backModule.copyWith(fovCalibration: calibrated),
      ],
    );

    await tester.pumpWidget(_host(
      runtime,
      preferences: MemoryCameraViewfinderPreferencesStore(
        const CameraViewfinderPreferences(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('24 mm'), findsOneWidget);
    expect(find.text('35 mm'), findsOneWidget);
    expect(find.text('50 mm'), findsOneWidget);
    expect(find.text('85 mm'), findsNothing);
    expect(find.text('16 mm'), findsNothing);
    expect(find.bySemanticsLabel('Film framing guide'), findsOneWidget);
  });

  testWidgets('Concept handoff exposes an unavailable reference safely',
      (tester) async {
    const calibrated = CameraFovCalibration.calibrated(
      horizontalDegrees: 70,
      verticalDegrees: 50,
      minimumEquivalentFocalLengthMm: 24,
      maximumEquivalentFocalLengthMm: 85,
      deviceModel: 'Test phone',
      source: 'Native test data',
    );
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[
        backModule.copyWith(fovCalibration: calibrated),
      ],
    );

    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Concept reference is unavailable'),
        findsOneWidget);
    expect(find.text('Show reference'), findsNothing);
    expect(find.text('Reference unavailable'), findsOneWidget);
  });

  testWidgets('compact camera dock does not overflow on an iPhone-sized view',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);

    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
          sourcePath: '/test/reference.png',
        ),
        referenceOverlayLoader: (_, __) async =>
            CameraReferenceOverlayImage(MemoryImage(_pngBytes())),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Show focal lengths'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.bySemanticsLabel('Film focal length slider'), findsOneWidget);
  });

  testWidgets('camera controls stay inside iPhone safe areas', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);

    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          padding: const EdgeInsets.only(top: 47, bottom: 34),
        ),
        child: child!,
      ),
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.byKey(const Key('camera-top-bar'))).dy, 47);
    expect(
      tester.getBottomRight(find.byKey(const Key('camera-shutter-button'))).dy,
      lessThanOrEqualTo(844 - 34),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('selected focal chip matches the format chip styling',
      (tester) async {
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);
    await tester.pumpWidget(_host(runtime));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Show focal lengths'));
    await tester.pump();

    final focal = find.byKey(const Key('camera-focal-chip'));
    final format = find.byKey(const Key('camera-format-chip'));
    final focalMaterial = tester.widget<Material>(focal);
    final formatMaterial = tester.widget<Material>(format);
    expect(focalMaterial.color, formatMaterial.color);
    expect(focalMaterial.borderRadius, formatMaterial.borderRadius);
    expect(tester.getSize(focal).height, tester.getSize(format).height);
  });

  testWidgets('single tap toggles reference fit between contain and cover',
      (tester) async {
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
          sourcePath: '/test/reference.png',
        ),
        referenceOverlayLoader: (_, __) async =>
            CameraReferenceOverlayImage(MemoryImage(_pngBytes())),
      ),
    ));
    await tester.pumpAndSettle();

    final fitControl = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics && widget.properties.label == 'Reference fit',
    );
    expect(tester.widget<Semantics>(fitControl).properties.value, 'Contain');

    final hold = await tester.startGesture(tester.getCenter(fitControl));
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      tester.getRect(find.byKey(const Key('reference-fit-slider'))).bottom,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const Key('reference-fit-button'))).top,
      ),
    );
    await hold.up();
    await tester.pump();

    await tester.tap(fitControl);
    await tester.pump();
    expect(tester.widget<Semantics>(fitControl).properties.value, 'Cover');

    await tester.tap(fitControl);
    await tester.pump();
    expect(tester.widget<Semantics>(fitControl).properties.value, 'Contain');
  });

  testWidgets('renders a reference overlay, transforms modes and flips it',
      (tester) async {
    final runtime =
        _FakeRuntime(modules: <CameraModuleCapabilities>[backModule]);
    final modes = <CameraReferenceOverlayMode>[];
    final provider = MemoryImage(_pngBytes());

    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
          sourcePath: '/test/reference.png',
          initialFrame: CameraReferenceFrame(
            cropLeft: .1,
            cropTop: .2,
            cropRight: .7,
            cropBottom: .6,
            scale: 1.5,
            offsetX: .2,
            offsetY: -.1,
          ),
        ),
        referenceOverlayLoader: (_, mode) async {
          modes.add(mode);
          return CameraReferenceOverlayImage(provider);
        },
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Show reference'), findsOneWidget);
    await tester.tap(find.byTooltip('Show reference'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('camera-reference-overlay')), findsOneWidget);
    expect(find.text('Reference visibility 10%'), findsOneWidget);
    final initialScale = tester.widget<Transform>(
      find.byKey(const Key('camera-reference-frame-transform')),
    );
    expect(initialScale.transform.storage[0], closeTo(3.75, .0001));
    final initialTranslation = tester.widget<Transform>(
      find.byKey(const Key('camera-reference-frame-translation')),
    );
    final baselineX = initialTranslation.transform.storage[12];
    await tester.tap(find.byTooltip('Move reference right'));
    await tester.pump();
    expect(
      tester
          .widget<Transform>(
            find.byKey(const Key('camera-reference-frame-translation')),
          )
          .transform
          .storage[12],
      isNot(closeTo(baselineX, .0001)),
    );
    await tester.tap(find.byTooltip('Reset reference alignment'));
    await tester.pump();
    expect(
      tester
          .widget<Transform>(
            find.byKey(const Key('camera-reference-frame-translation')),
          )
          .transform
          .storage[12],
      closeTo(baselineX, .0001),
    );

    final visibility = find.byType(Slider);
    final visibilityRect = tester.getRect(visibility);
    await tester
        .tapAt(Offset(visibilityRect.left + 1, visibilityRect.center.dy));
    await tester.pump();
    expect(find.text('Reference visibility 0%'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide reference'));
    await tester.pump();
    await tester.tap(find.byTooltip('Show reference'));
    await tester.pump();
    // Ten percent is only the first-enable default: an intentional 0% level
    // survives a hide/show toggle.
    expect(find.text('Reference visibility 0%'), findsOneWidget);

    await tester.tap(find.text('B&W'));
    await tester.pumpAndSettle();
    expect(modes, contains(CameraReferenceOverlayMode.blackAndWhite));
    await tester.tap(find.byTooltip('Flip reference horizontally'));
    await tester.pump();
    expect(find.byTooltip('Flip reference horizontally'), findsOneWidget);

    final preview = find.byKey(const Key('fake-camera-preview'));
    final hold = await tester.startGesture(
      tester.getTopLeft(preview) + const Offset(24, 150),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('camera-reference-overlay')), findsNothing);
    await hold.up();
    await tester.pump();
    expect(find.byKey(const Key('camera-reference-overlay')), findsOneWidget);
  });

  testWidgets(
      'freezes exactly one clean still, shares transforms, and continues',
      (tester) async {
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      stillImage: MemoryImage(_pngBytes()),
    );
    final provider = MemoryImage(_pngBytes());
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
          sourcePath: '/test/reference.png',
        ),
        referenceOverlayLoader: (_, __) async =>
            CameraReferenceOverlayImage(provider),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show reference'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Freeze preview'));
    // FileImage can schedule a decode frame after the capture state has
    // committed; a bounded pair of frames verifies the state machine without
    // coupling the test to the host codec's settle behaviour.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(runtime.sessions.single.captureCalls, 1);
    expect(find.byKey(const Key('frozen-clean-still')), findsOneWidget);
    expect(find.byKey(const Key('camera-reference-overlay')), findsOneWidget);
    expect(find.byKey(const Key('frozen-shared-transform')), findsOneWidget);

    final frozen = find.byKey(const Key('frozen-clean-still'));
    // Start in an unobstructed upper-left portion of the preview rather than
    // in the reference-controls sheet layered over the lower centre.
    final gesture = await tester.startGesture(
      tester.getTopLeft(frozen) + const Offset(24, 150),
    );
    await gesture.moveBy(const Offset(24, 12));
    await gesture.moveBy(const Offset(24, 12));
    await tester.pump();
    await gesture.up();
    final sharedTransform = tester.widget<Transform>(
      find.byKey(const Key('frozen-shared-transform')),
    );
    expect(sharedTransform.transform.storage[12], isNot(0));
    expect(find.byKey(const Key('camera-reference-overlay')), findsOneWidget);

    await tester.tap(find.byTooltip('Continue'));
    await tester.pump();
    expect(find.byKey(const Key('frozen-clean-still')), findsNothing);
    expect(find.byKey(const Key('fake-camera-preview')), findsOneWidget);
    // Continue does not reset the reference visibility/state.
    expect(find.byKey(const Key('camera-reference-overlay')), findsOneWidget);
  });

  testWidgets(
      'frozen clean still has independent explicit Refma and phone save paths',
      (tester) async {
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      stillImage: MemoryImage(_pngBytes()),
    );
    final persistence = _RecordingPersistence();
    final exporter = _RecordingExporter();
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        capturePersistence: persistence,
        phoneGalleryExporter: exporter,
        referenceOverlayLoader: (_, __) async =>
            CameraReferenceOverlayImage(MemoryImage(_pngBytes())),
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
          sourcePath: '/test/reference.png',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Freeze preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    await tester.tap(find.byKey(const Key('save-to-refma')));
    await tester.pump();
    expect(persistence.requests, hasLength(1));
    expect(persistence.requests.single.still.path,
        '/not-persisted-in-widget-test.png');
    expect(persistence.requests.single.metadata['captureSource'],
        'conceptViewfinder');
    expect(persistence.requests.single.metadata['sourceReferenceId'],
        'reference-1');
    expect(persistence.requests.single.metadata['filmFormat'], '135 · 3:2');

    await tester.tap(find.byKey(const Key('save-to-phone-gallery')));
    await tester.pump();
    expect(exporter.paths, <String>['/not-persisted-in-widget-test.png']);
    // A successful explicit action cannot duplicate its destination on a
    // second tap while the single frozen still remains on screen.
    await tester.tap(find.byKey(const Key('save-to-refma')));
    await tester.tap(find.byKey(const Key('save-to-phone-gallery')));
    await tester.pump();
    expect(persistence.requests, hasLength(1));
    expect(exporter.paths, hasLength(1));
  });

  testWidgets('failed gallery export remains retryable and reports its error',
      (tester) async {
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      stillImage: MemoryImage(_pngBytes()),
    );
    final exporter = _RecordingExporter(failFirst: true);
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        phoneGalleryExporter: exporter,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Freeze preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(find.byKey(const Key('save-to-phone-gallery')));
    await tester.pump();
    expect(find.text('Allow gallery access.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-to-phone-gallery')));
    await tester.pump();
    expect(exporter.paths, hasLength(2));
  });

  testWidgets('Continue waits for pending saves and retains a managed still',
      (tester) async {
    final file = await tester.runAsync(() async {
      return File('${Directory.systemTemp.path}/refma-managed-retained.jpg')
        ..writeAsBytesSync(_pngBytes());
    });
    addTearDown(() async {
      if (await file!.exists()) await file.delete();
    });
    final refmaSave = _PendingPersistence();
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      stillPath: file!.path,
    );
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        capturePersistence: refmaSave,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Freeze preview'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-to-refma')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('continue-live-preview')));
    await tester.pump();

    // The temporary source remains available while persistence is pending.
    expect(await tester.runAsync(() => file.exists()), isTrue);
    refmaSave.complete(Photo(
      id: 'managed',
      path: file.path,
      fileName: 'managed.jpg',
      folderIds: <String>[],
      tagIds: <String>[],
      dateAdded: DateTime(2026),
      sortOrder: 0,
      mediaType: 'image',
    ));
    await tester.pump();
    await tester.pump();
    // A repository that uses the managed source path must never have it
    // cleaned by Continue after its durable save resolves.
    expect(await tester.runAsync(() => file.exists()), isTrue);
  });

  testWidgets('Continue waits for a pending phone export before cleanup',
      (tester) async {
    final file = await tester.runAsync(() async {
      return File('${Directory.systemTemp.path}/refma-pending-export.jpg')
        ..writeAsBytesSync(_pngBytes());
    });
    addTearDown(() async {
      if (await file!.exists()) await file.delete();
    });
    final export = _PendingExporter();
    final runtime = _FakeRuntime(
      modules: <CameraModuleCapabilities>[backModule],
      stillPath: file!.path,
    );
    await tester.pumpWidget(MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: true,
        preferencesStore: MemoryCameraViewfinderPreferencesStore(),
        phoneGalleryExporter: export,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Freeze preview'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('save-to-phone-gallery')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('continue-live-preview')));
    await tester.pump();
    expect(await tester.runAsync(() => file.exists()), isTrue);
    export.complete();
    await tester.pump();
  });
}

Uint8List _pngBytes() {
  final rendered = image.Image(width: 3, height: 3);
  for (final pixel in rendered) {
    pixel
      ..r = 80
      ..g = 100
      ..b = 120;
  }
  return Uint8List.fromList(image.encodePng(rendered));
}

Widget _host(
  _FakeRuntime runtime, {
  bool mobile = true,
  CameraViewfinderPreferencesStore? preferences,
}) =>
    MaterialApp(
      home: CameraViewfinderScreen(
        runtime: runtime,
        mobilePlatformOverride: mobile,
        preferencesStore: preferences,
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
    this.stillImage,
    this.stillPath = '/not-persisted-in-widget-test.png',
    this.startErrors = const <String, CameraRuntimeException>{},
  }) : _access = access ?? <CameraAccessStatus>[CameraAccessStatus.granted];

  final List<CameraAccessStatus> _access;
  final List<CameraModuleCapabilities> modules;
  final Completer<void>? disposalGate;
  final ImageProvider? stillImage;
  final String stillPath;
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
      stillImage: stillImage,
      stillPath: stillPath,
    );
    sessions.add(session);
    return session;
  }
}

class _FakeSession
    implements CameraZoomPreviewSession, CameraStillCaptureSession {
  _FakeSession(this.capabilities,
      {this.disposalGate, this.stillImage, required this.stillPath});

  @override
  final CameraModuleCapabilities capabilities;
  final Completer<void>? disposalGate;
  final ImageProvider? stillImage;
  final String stillPath;
  bool disposed = false;
  bool disposeStarted = false;
  final List<double> zoomLevels = <double>[];
  int captureCalls = 0;

  @override
  Widget buildPreview() => const SizedBox(key: Key('fake-camera-preview'));

  @override
  Future<void> setZoomLevel(double zoomLevel) async {
    zoomLevels.add(zoomLevel);
  }

  @override
  Future<CameraCapturedStill> captureCleanStill() async {
    captureCalls += 1;
    return CameraCapturedStill(
      path: stillPath,
      previewImage: stillImage,
    );
  }

  @override
  Future<void> dispose() async {
    disposeStarted = true;
    if (disposalGate != null) await disposalGate!.future;
    disposed = true;
  }
}

class _RecordingPersistence implements CameraCapturePersistence {
  final List<CameraCaptureSaveRequest> requests = <CameraCaptureSaveRequest>[];

  @override
  Future<Photo> saveToRefma(CameraCaptureSaveRequest request) async {
    requests.add(request);
    return Photo(
      id: 'saved-${requests.length}',
      path: request.still.path,
      fileName: 'saved.jpg',
      folderIds: <String>[],
      tagIds: <String>[],
      dateAdded: DateTime(2026),
      sortOrder: 0,
      mediaType: 'image',
      captureMetadata: request.metadata,
    );
  }
}

class _RecordingExporter implements PhoneGalleryExporter {
  _RecordingExporter({this.failFirst = false});

  final bool failFirst;
  final List<String> paths = <String>[];

  @override
  Future<void> exportCleanStill(String sourcePath) async {
    paths.add(sourcePath);
    if (failFirst && paths.length == 1) {
      throw const PhoneGalleryExportException(
        PhoneGalleryExportFailure.permissionDenied,
        'Allow gallery access.',
      );
    }
  }
}

class _PendingPersistence implements CameraCapturePersistence {
  final Completer<Photo> _result = Completer<Photo>();

  @override
  Future<Photo> saveToRefma(CameraCaptureSaveRequest request) => _result.future;

  void complete(Photo photo) => _result.complete(photo);
}

class _PendingExporter implements PhoneGalleryExporter {
  final Completer<void> _result = Completer<void>();

  @override
  Future<void> exportCleanStill(String sourcePath) => _result.future;

  void complete() => _result.complete();
}
