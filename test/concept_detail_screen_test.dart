import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kLongPressTimeout, kSecondaryMouseButton;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/tag_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/tag_bloc.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_drag_payload.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_detail_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:photographers_reference_app/src/domain/entities/tag.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';

void main() {
  testWidgets('desktop Concept Detail never shows global navigation sidebar',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const <Photo>[],
      concept,
    ));
    await tester.pumpAndSettle();

    expect(find.byType(MacosSidebar), findsNothing);
    await tester.tap(find.byKey(const Key('macos-toggle-sidebar')));
    await tester.pumpAndSettle();
    expect(find.byType(MacosSidebar), findsNothing);
  });

  testWidgets(
      'desktop references drag directly and show a monochrome reorder divider',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final first = _photo('direct-drag-first', path: '/dev/null');
    final second = _photo('direct-drag-second', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'direct-drag-first-reference',
      conceptId: concept.id,
      photoId: first.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'direct-drag-second-reference',
      conceptId: concept.id,
      photoId: second.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(
      repository,
      [first, second],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -650),
    );
    await tester.pumpAndSettle();

    final firstCard = find.byKey(
      const Key('open-concept-reference-direct-drag-first-reference'),
    );
    final secondCard = find.byKey(
      const Key('open-concept-reference-direct-drag-second-reference'),
    );
    expect(
      find.ancestor(
        of: firstCard,
        matching: find.byType(Draggable<ConceptReferenceDragPayload>),
      ),
      findsOneWidget,
    );

    final gesture = await tester.startGesture(tester.getCenter(firstCard));
    await gesture.moveBy(const Offset(10, 0));
    await tester.pump();
    final secondRect = tester.getRect(secondCard);
    await gesture.moveTo(Offset(secondRect.center.dx, secondRect.top + 4));
    await tester.pump();

    expect(
      find.byKey(const Key(
          'concept-reorder-divider-direct-drag-second-reference-before')),
      findsOneWidget,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      (await repository.getReferencesForTab(concept.id, ConceptTabKey.all))
          .map((item) => item.id),
      <String>[
        'direct-drag-first-reference',
        'direct-drag-second-reference',
      ],
      reason: 'dropping first before second is an intentional no-op',
    );
  });

  testWidgets('Gallery owns the Concept photo-add action', (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);

    await tester.pumpWidget(_app(repository, const <Photo>[], concept));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('concept-add-photos')), findsOneWidget);
  });

  testWidgets(
      'desktop Canvas selector stays available after switching between populated and empty Canvases',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = Concept(
      id: 'canvas-switching-concept',
      title: 'Canvas switching',
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
      canvasCollages: <String, Collage>{
        ConceptTabKey.all: Collage(
          id: 'all-canvas',
          title: 'All',
          backgroundColorValue: Colors.black.toARGB32(),
          items: <CollageItem>[
            CollageItem(
              fileName: 'reference.jpg',
              photoId: 'canvas-reference',
              offsetX: 10,
              offsetY: 10,
              scale: 1,
              rotation: 0,
              baseWidth: 100,
              baseHeight: 100,
              internalOffsetX: 0,
              internalOffsetY: 0,
              brightness: 1,
              saturation: 1,
              temp: 0,
              hue: 0,
              cropRectLeft: 0,
              cropRectTop: 0,
              cropRectRight: 1,
              cropRectBottom: 1,
              zIndex: 0,
            ),
          ],
          dateCreated: DateTime(2026, 10, 1),
          dateUpdated: DateTime(2026, 10, 1),
        ),
        ConceptTabKey.named('empty'): Collage(
          id: 'empty-canvas',
          title: 'Empty',
          backgroundColorValue: Colors.black.toARGB32(),
          items: const <CollageItem>[],
          dateCreated: DateTime(2026, 10, 1),
          dateUpdated: DateTime(2026, 10, 1),
        ),
      },
    );
    final reference = _photo('canvas-reference', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'empty',
      conceptId: concept.id,
      name: 'Empty',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'canvas-reference-link',
      conceptId: concept.id,
      photoId: reference.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [reference],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Canvas · All'), findsOneWidget);
    expect(find.byKey(const Key('concept-canvas-selector')), findsOneWidget);

    await tester.tap(find.byKey(const Key('concept-canvas-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate(
      (widget) =>
          widget is CheckedPopupMenuItem<String> &&
          widget.value == ConceptTabKey.named('empty'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Canvas · Empty'), findsOneWidget);
    expect(find.byKey(const Key('concept-canvas-pane-header')), findsOneWidget);
    expect(find.byKey(const Key('concept-canvas-selector')), findsOneWidget);

    await tester.tap(find.byKey(const Key('concept-canvas-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate(
      (widget) =>
          widget is CheckedPopupMenuItem<String> &&
          widget.value == ConceptTabKey.all,
    ));
    await tester.pumpAndSettle();

    expect(find.text('Canvas · All'), findsOneWidget);
    expect(find.byKey(const Key('concept-canvas-pane-header')), findsOneWidget);
    expect(find.byKey(const Key('concept-canvas-selector')), findsOneWidget);
  });

  testWidgets(
      'opening a Concept reference hands its exact camera context to the viewer',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('camera-context-photo', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'camera-context-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    CameraReferenceContext? captured;

    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      cameraViewerBuilder: (_, __, context) {
        captured = context;
        return const SizedBox(key: Key('camera-context-viewer'));
      },
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(
      const Key('open-concept-reference-camera-context-reference'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('camera-context-viewer')), findsOneWidget);
    expect(captured, isNotNull);
    expect(captured!.conceptId, concept.id);
    expect(captured!.referenceId, 'camera-context-reference');
    expect(captured!.photoId, photo.id);
    expect(captured!.sourcePath, '/dev/null');
    expect(captured!.initialFrame, isNotNull);
    expect(captured!.initialFrame!.scale, 1);
  });

  test(
      'deleting a named tab only unassigns its references and retains Shot list links',
      () async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'lighting',
      conceptId: concept.id,
      name: 'Lighting',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'source-reference',
      conceptId: concept.id,
      photoId: 'original-photo',
      tabId: 'lighting',
      order: 0,
    ));
    await repository.addTodo(ConceptTodo(
      id: 'todo',
      conceptId: concept.id,
      referenceId: 'source-reference',
      order: 0,
    ));

    await repository.deleteTab('lighting');

    final reference = (await repository.getReferences(concept.id)).single;
    expect(reference.photoId, 'original-photo');
    expect(reference.tabId, isNull);
    expect((await repository.getTodos(concept.id)).single.referenceId,
        reference.id);
  });

  testWidgets('keeps tabs below intro and pins them while references scroll',
      (tester) async {
    final semantics = tester.ensureSemantics();
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    final photos = <Photo>[];
    for (var index = 0; index < 8; index++) {
      final photo = _photo('photo-$index');
      photos.add(photo);
      await repository.addReference(ConceptReference(
        id: 'reference-$index',
        conceptId: concept.id,
        photoId: photo.id,
        order: index,
      ));
    }
    await repository.saveTab(ConceptTab(
      id: 'poses',
      conceptId: concept.id,
      name: 'Poses',
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      photos,
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();

    // The tabs are below the intro (cover, metadata, brief and memo) in the
    // sliver sequence before any scrolling. They are lazily built only once
    // they enter the viewport, which is native CustomScrollView behaviour.
    final scrollView = tester.widget<CustomScrollView>(
      find.byKey(const Key('concept-detail-scroll')),
    );
    final introIndex = scrollView.slivers.indexWhere(
      (sliver) => sliver is SliverPadding,
    );
    final tabsIndex = scrollView.slivers.indexWhere(
      (sliver) => sliver is SliverPersistentHeader,
    );
    expect(tabsIndex, greaterThan(introIndex));

    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Shot list'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Shot list tab')), findsOneWidget);
    expect(find.text('Poses'), findsOneWidget);
    final tabTopAfter =
        tester.getTopLeft(find.byKey(const Key('concept-sticky-tabs'))).dy;
    final header = tester.renderObject<RenderSliver>(
      find.byKey(const Key('concept-compact-header')),
    );
    final headerBottom = MatrixUtils.transformPoint(
      header.getTransformTo(null),
      Offset(0, header.geometry!.paintExtent),
    ).dy;
    // Once pinned, the row shares the compact header's bottom edge instead
    // of floating over photo content.
    expect(tabTopAfter, greaterThanOrEqualTo(headerBottom));
    // The remaining 17px in the test viewport is the browser's top inset;
    // this keeps the row immediately below the header across platforms.
    expect(tabTopAfter - headerBottom, lessThanOrEqualTo(24));
    semantics.dispose();
  });

  testWidgets('uses exactly two masonry columns', (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('one');
    final secondPhoto = _photo('two');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'reference-one',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'reference-two',
      conceptId: concept.id,
      photoId: secondPhoto.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(repository, [photo, secondPhoto], concept));
    await tester.pumpAndSettle();

    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -500));
    await tester.pumpAndSettle();

    final first = find.byKey(const Key('open-concept-reference-reference-one'));
    final second =
        find.byKey(const Key('open-concept-reference-reference-two'));
    expect(first, findsOneWidget);
    expect(second, findsOneWidget);
    final firstTopLeft = tester.getTopLeft(first);
    final secondTopLeft = tester.getTopLeft(second);
    expect(secondTopLeft.dx, greaterThan(firstTopLeft.dx));
    expect((secondTopLeft.dy - firstTopLeft.dy).abs(), lessThan(1));
  });

  testWidgets('desktop masonry uses source ratios and contains identity frames',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final directory = Directory.systemTemp.createTempSync('concept-ratio-');
    addTearDown(() => directory.delete(recursive: true));
    final landscapeFile = File('${directory.path}/landscape.png');
    final portraitFile = File('${directory.path}/portrait.png');
    landscapeFile.writeAsBytesSync(
      image.encodePng(image.Image(width: 400, height: 200)),
    );
    portraitFile.writeAsBytesSync(
      image.encodePng(image.Image(width: 100, height: 200)),
    );
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final landscape = _photo('natural-landscape', path: landscapeFile.path);
    final portrait = _photo('natural-portrait', path: portraitFile.path);
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'natural-landscape-reference',
      conceptId: concept.id,
      photoId: landscape.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'natural-portrait-reference',
      conceptId: concept.id,
      photoId: portrait.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(
      repository,
      [landscape, portrait],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final landscapeRatio = tester.widget<AspectRatio>(find.byKey(
      const ValueKey<String>(
        'concept-natural-aspect-ratio-natural-landscape',
      ),
    ));
    final portraitRatio = tester.widget<AspectRatio>(find.byKey(
      const ValueKey<String>(
        'concept-natural-aspect-ratio-natural-portrait',
      ),
    ));
    expect(landscapeRatio.aspectRatio, closeTo(2, .001));
    expect(portraitRatio.aspectRatio, closeTo(.5, .001));

    final images = tester.widgetList<Image>(find.descendant(
      of: find.byKey(const Key(
        'concept-reference-frame-natural-landscape-reference',
      )),
      matching: find.byType(Image),
    ));
    expect(images.single.fit, BoxFit.contain);
  });

  testWidgets('video references render their generated preview and play icon',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final directory = Directory.systemTemp.createTempSync('concept-video-');
    addTearDown(() {
      PhotoPathHelper().setPhotosDirectoryForTesting(null);
      directory.deleteSync(recursive: true);
    });
    PhotoPathHelper().setPhotosDirectoryForTesting(directory);
    final preview = File('${directory.path}/preview.png')
      ..writeAsBytesSync(
        image.encodePng(image.Image(width: 320, height: 180)),
      );
    final source = File('${directory.path}/source.mp4')..writeAsBytesSync([0]);
    final video = Photo(
      id: 'video-reference-photo',
      path: source.path,
      fileName: 'source.mp4',
      folderIds: const [],
      tagIds: const [],
      dateAdded: DateTime(2026, 10, 1),
      sortOrder: 0,
      mediaType: 'video',
      videoPreview: preview.uri.pathSegments.last,
      videoWidth: 320,
      videoHeight: 180,
    );
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'video-reference',
      conceptId: concept.id,
      photoId: video.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [video],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();

    final previewImage = tester.widget<Image>(
      find.byKey(const Key('concept-video-preview-video-reference-photo')),
    );
    final resizedPreview = previewImage.image as ResizeImage;
    expect(
      (resizedPreview.imageProvider as FileImage).file.path,
      preview.path,
    );
    expect(
      find.byKey(const Key('concept-video-preview-indicator')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('concept-video-preview-placeholder')),
      findsNothing,
    );
  });

  testWidgets('imported photo appears in an open desktop Concept immediately',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const <Photo>[],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    final imported = _photo('live-import', path: '/dev/null');
    final canvas = tester.widget<PhotoCollageWidget>(
      find.byType(PhotoCollageWidget),
    );

    await canvas.onImportedPhotos!(<Photo>[imported]);
    await tester.pumpAndSettle();

    expect(
      (await repository.getReferences(concept.id)).single.photoId,
      imported.id,
    );
    final bloc = BlocProvider.of<PhotoBloc>(
      tester.element(find.byType(ConceptDetailScreen)),
    );
    expect(
      (bloc.state as PhotoLoaded).photos.map((photo) => photo.id),
      contains(imported.id),
    );
    final importedTile = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>)
              .value
              .startsWith('concept-natural-aspect-') &&
          !(widget.key! as ValueKey<String>)
              .value
              .startsWith('concept-natural-aspect-ratio-'),
    );
    for (var attempt = 0;
        attempt < 8 && importedTile.evaluate().isEmpty;
        attempt++) {
      await tester.drag(
        find.byKey(const Key('concept-detail-scroll')),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
    }
    expect(
      importedTile,
      findsOneWidget,
    );
  });

  testWidgets('embedded Canvas reopens with its latest saved viewport',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const <Photo>[],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    // The embedded editor enables autosave only after its async viewport
    // hydration completes; exercise the user gesture after that boundary.
    await tester.pump(const Duration(milliseconds: 100));

    final canvasRegion =
        find.byKey(const Key('concept-desktop-canvas-drop-region'));
    final center = tester.getCenter(canvasRegion);
    final trackpad = TestPointer(91, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(trackpad.panZoomStart(center));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(
        center,
        pan: const Offset(73, -41),
        scale: 1.08,
      ),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final persisted = (await repository.getConcept(concept.id))!
        .canvasCollages[ConceptTabKey.all]!;
    expect(persisted.canvasOffsetX, isNotNull);
    expect(persisted.canvasOffsetY, isNotNull);
    expect(persisted.canvasScale, isNotNull);

    await tester.tap(
      find.byKey(const Key('concept-workspace-toggle-canvas')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PhotoCollageWidget), findsNothing);
    await tester.tap(
      find.byKey(const Key('concept-workspace-toggle-canvas')),
    );
    await tester.pumpAndSettle();

    final reopened = tester.widget<PhotoCollageWidget>(
      find.byType(PhotoCollageWidget),
    );
    expect(
      reopened.initialCollage!.canvasOffsetX,
      closeTo(persisted.canvasOffsetX!, .001),
    );
    expect(
      reopened.initialCollage!.canvasOffsetY,
      closeTo(persisted.canvasOffsetY!, .001),
    );
    expect(
      reopened.initialCollage!.canvasScale,
      closeTo(persisted.canvasScale!, .001),
    );
  });

  testWidgets('desktop Concept switch reloads the durable Canvas viewport',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final first = _conceptWith(id: 'viewport-first', title: 'Viewport First');
    final second =
        _conceptWith(id: 'viewport-second', title: 'Viewport Second');
    await repository.saveConcept(first);
    await repository.saveConcept(second);
    await tester.pumpWidget(_app(
      repository,
      const <Photo>[],
      first,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 100));

    final canvasRegion =
        find.byKey(const Key('concept-desktop-canvas-drop-region'));
    final center = tester.getCenter(canvasRegion);
    final trackpad = TestPointer(92, PointerDeviceKind.trackpad);
    await tester.sendEventToBinding(trackpad.panZoomStart(center));
    await tester.sendEventToBinding(
      trackpad.panZoomUpdate(
        center,
        pan: const Offset(-84, 57),
        scale: 1.12,
      ),
    );
    await tester.sendEventToBinding(trackpad.panZoomEnd());
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();

    final persisted = (await repository.getConcept(first.id))!
        .canvasCollages[ConceptTabKey.all]!;

    await tester.tap(
      find.byKey(const Key('concept-quick-open-viewport-second')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('concept-quick-open-viewport-first')),
    );
    await tester.pumpAndSettle();

    final reopened = tester.widget<PhotoCollageWidget>(
      find.byType(PhotoCollageWidget),
    );
    expect(
      reopened.initialCollage!.canvasOffsetX,
      closeTo(persisted.canvasOffsetX!, .001),
    );
    expect(
      reopened.initialCollage!.canvasOffsetY,
      closeTo(persisted.canvasOffsetY!, .001),
    );
    expect(
      reopened.initialCollage!.canvasScale,
      closeTo(persisted.canvasScale!, .001),
    );
  });

  testWidgets('adding an existing reference from a named tab assigns that tab',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('existing-tab-photo', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'portraits',
      conceptId: concept.id,
      name: 'Portraits',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'existing-tab-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Portraits'));
    await tester.pumpAndSettle();
    final canvas = tester.widget<PhotoCollageWidget>(
      find.byType(PhotoCollageWidget),
    );

    await canvas.onImportedPhotos!(<Photo>[photo]);
    await tester.pumpAndSettle();

    final reference = (await repository.getReferences(concept.id)).single;
    expect(reference.id, 'existing-tab-reference');
    expect(reference.tabId, 'portraits');
    expect(
      find.byKey(const Key('concept-reference-existing-tab-reference')),
      findsOneWidget,
    );
  });

  testWidgets('desktop reorder relayouts immediately without another scroll',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photos = <Photo>[
      _photo('reorder-a', path: '/dev/null'),
      _photo('reorder-b', path: '/dev/null'),
      _photo('reorder-c', path: '/dev/null'),
    ];
    await repository.saveConcept(concept);
    for (var index = 0; index < photos.length; index++) {
      await repository.addReference(ConceptReference(
        id: 'reorder-${index + 1}-reference',
        conceptId: concept.id,
        photoId: photos[index].id,
        order: index,
      ));
    }
    await tester.pumpWidget(_app(
      repository,
      photos,
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    final first = find.byKey(
      const Key('open-concept-reference-reorder-1-reference'),
    );
    final second = find.byKey(
      const Key('open-concept-reference-reorder-2-reference'),
    );
    expect(tester.getTopLeft(first).dx, lessThan(tester.getTopLeft(second).dx));

    final secondRect = tester.getRect(second);
    final target = tester.widget<DragTarget<ConceptReferenceDragPayload>>(
      find.ancestor(
        of: second,
        matching: find.byType(DragTarget<ConceptReferenceDragPayload>),
      ),
    );
    final details = DragTargetDetails<ConceptReferenceDragPayload>(
      data: ConceptReferenceDragPayload(
        <ConceptReference>[(await repository.getReferences(concept.id)).first],
      ),
      offset: Offset(secondRect.center.dx, secondRect.bottom - 2),
    );
    target.onMove?.call(details);
    await tester.pump();
    target.onAcceptWithDetails!.call(details);
    await tester.pumpAndSettle();

    expect(
      (await repository.getReferencesForTab(concept.id, ConceptTabKey.all))
          .map((reference) => reference.id),
      <String>[
        'reorder-2-reference',
        'reorder-1-reference',
        'reorder-3-reference',
      ],
    );
    expect(
      tester.getTopLeft(second).dx,
      lessThan(tester.getTopLeft(first).dx),
    );
    expect(
      (tester.getTopLeft(second).dy - tester.getTopLeft(first).dy).abs(),
      lessThan(1),
    );
  });

  testWidgets('shows an empty reference state', (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const [],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-empty-references')), findsOneWidget);
  });

  testWidgets('reloads the durable Concept after returning from its editor',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const [],
      concept,
      editorBuilder: (current) => _EditorReturnStub(
        onSave: () => repository.saveConcept(
          current.copyWith(title: 'Changed after edit'),
        ),
      ),
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-concept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editor-return-save')));
    await tester.pumpAndSettle();
    expect(
        (await repository.getConcept(concept.id))?.title, 'Changed after edit');
  });

  testWidgets('offers Replace and Remove for an unavailable reference',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final replacement = _photo('replacement', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'orphan',
      conceptId: concept.id,
      photoId: 'deleted-source',
      order: 0,
      orphanedAt: DateTime(2026, 10, 10),
    ));
    await tester.pumpWidget(_app(repository, [replacement], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('replace-unavailable-reference')), findsOneWidget);
    expect(
        find.byKey(const Key('remove-unavailable-reference')), findsOneWidget);
    await tester.tap(find.byKey(const Key('replace-unavailable-reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(replacement.fileName));
    await tester.pumpAndSettle();
    expect((await repository.getReferences(concept.id)).single.photoId,
        replacement.id);
  });

  testWidgets('offers recovery for a reference whose local file is missing',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final missingPhoto = _photo('missing-file');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'missing-file-reference',
      conceptId: concept.id,
      photoId: missingPhoto.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(repository, [missingPhoto], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('replace-unavailable-reference')), findsOneWidget);
    expect(
        find.byKey(const Key('remove-unavailable-reference')), findsOneWidget);

    await tester.tap(find.byKey(const Key('remove-unavailable-reference')));
    await tester.pumpAndSettle();
    expect(await repository.getReferences(concept.id), isEmpty);
  });

  testWidgets(
      'replacing one missing-file reference leaves another shared link live',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final secondConcept = _conceptWith(id: 'concept-two', title: 'Second');
    final sharedMissingFile = _photo('shared-missing');
    final replacement = _photo('replacement', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveConcept(secondConcept);
    await repository.addReference(ConceptReference(
      id: 'replace-only-this-reference',
      conceptId: concept.id,
      photoId: sharedMissingFile.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'leave-this-reference-live',
      conceptId: secondConcept.id,
      photoId: sharedMissingFile.id,
      order: 0,
    ));

    await tester.pumpWidget(
      _app(repository, [sharedMissingFile, replacement], concept),
    );
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('replace-unavailable-reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(replacement.fileName));
    await tester.pumpAndSettle();

    final untouched = (await repository.getReferences(secondConcept.id)).single;
    expect(untouched.photoId, sharedMissingFile.id);
    expect(untouched.isOrphaned, isFalse);
  });

  testWidgets('decode errors retain unavailable reference recovery actions',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final undecodable = _photo('undecodable', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'decode-error-reference',
      conceptId: concept.id,
      photoId: undecodable.id,
      order: 0,
    ));
    await tester.pumpWidget(
      _app(
        repository,
        [undecodable],
        concept,
        // Simulates the widget supplied by Image.file's errorBuilder after a
        // platform decoder reports a load failure.
        referenceImageBuilder: (_, unavailable) => unavailable,
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('replace-unavailable-reference')), findsOneWidget);
    expect(
        find.byKey(const Key('remove-unavailable-reference')), findsOneWidget);
  });

  testWidgets('tap preserves the ordered accessible viewer context',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final first = _photo('first', path: '/dev/null');
    final missing = _photo('missing');
    final selected = _photo('selected', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'first-reference',
      conceptId: concept.id,
      photoId: first.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'missing-reference',
      conceptId: concept.id,
      photoId: missing.id,
      order: 1,
    ));
    await repository.addReference(ConceptReference(
      id: 'selected-reference',
      conceptId: concept.id,
      photoId: selected.id,
      order: 2,
    ));
    List<Photo>? viewerPhotos;
    int? viewerIndex;
    await tester.pumpWidget(
      _app(
        repository,
        [first, missing, selected],
        concept,
        viewerBuilder: (photos, initialIndex) {
          viewerPhotos = photos;
          viewerIndex = initialIndex;
          return const SizedBox();
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(
        find.byKey(const Key('open-concept-reference-selected-reference')));
    await tester.pump();
    expect(viewerPhotos?.map((photo) => photo.id), ['first', 'selected']);
    expect(viewerIndex, 1);
  });

  testWidgets('filters All and named tabs and persists the active view',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final allPhoto = _photo('all', path: '/dev/null');
    final portraitPhoto = _photo('portrait', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'portraits',
      conceptId: concept.id,
      name: 'Portraits',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'all-reference',
      conceptId: concept.id,
      photoId: allPhoto.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'portrait-reference',
      conceptId: concept.id,
      photoId: portraitPhoto.id,
      tabId: 'portraits',
      order: 1,
    ));

    await tester
        .pumpWidget(_app(repository, [allPhoto, portraitPhoto], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-reference-all-reference')),
        findsOneWidget);
    expect(find.byKey(const Key('concept-reference-portrait-reference')),
        findsOneWidget);

    await tester.tap(find.text('Portraits'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('concept-reference-all-reference')), findsNothing);
    expect(find.byKey(const Key('concept-reference-portrait-reference')),
        findsOneWidget);
    expect((await repository.getConcept(concept.id))?.lastActiveTabKey,
        ConceptTabKey.named('portraits'));
  });

  testWidgets('Shot list hides completed entries then can show and reopen them',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final unfinished = _photo('unfinished', path: '/dev/null');
    final completed = _photo('completed', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'unfinished-reference',
      conceptId: concept.id,
      photoId: unfinished.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'completed-reference',
      conceptId: concept.id,
      photoId: completed.id,
      order: 1,
    ));
    await repository.addTodo(ConceptTodo(
      id: 'unfinished-todo',
      conceptId: concept.id,
      referenceId: 'unfinished-reference',
      order: 0,
    ));
    await repository.addTodo(ConceptTodo(
      id: 'completed-todo',
      conceptId: concept.id,
      referenceId: 'completed-reference',
      order: 1,
      isDone: true,
      completedAt: DateTime(2026, 10, 10),
    ));

    await tester.pumpWidget(_app(repository, [unfinished, completed], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shot list'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('concept-reference-unfinished-reference')),
        findsOneWidget);
    expect(find.byKey(const Key('concept-reference-completed-reference')),
        findsNothing);
    expect(find.text('Show completed (1)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('concept-toggle-completed-todos')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-reference-completed-reference')),
        findsOneWidget);

    await tester.tap(find.byKey(const Key('concept-todo-done-completed-todo')));
    await tester.pumpAndSettle();
    expect(
        (await repository.getTodos(concept.id))
            .singleWhere((todo) => todo.id == 'completed-todo')
            .isDone,
        isFalse);
  });

  testWidgets('reference cards do not show a redundant actions menu',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('action-photo', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'action-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(repository, [photo], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('concept-reference-actions-action-reference')),
      findsNothing,
    );
  });

  testWidgets('Move and Reframe modes are mutually exclusive and toggle off',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(
      repository,
      const [],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();

    final move = find.byKey(const Key('concept-move-mode'));
    final reframe = find.byKey(const Key('concept-reframe-mode'));
    await tester.tap(move);
    await tester.pump();
    expect(tester.widget<IconButton>(move).isSelected, isTrue);
    expect(tester.widget<IconButton>(reframe).isSelected, isFalse);

    await tester.tap(reframe);
    await tester.pump();
    expect(tester.widget<IconButton>(move).isSelected, isFalse);
    expect(tester.widget<IconButton>(reframe).isSelected, isTrue);

    await tester.tap(reframe);
    await tester.pump();
    expect(tester.widget<IconButton>(reframe).isSelected, isFalse);
  });

  testWidgets(
      'desktop Gallery omits mobile intro and remains desktop when narrow',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);

    await tester.pumpWidget(_app(
      repository,
      const [],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();

    final gallery = find.byKey(const Key('concept-workspace-gallery-pane'));
    expect(gallery, findsOneWidget);
    expect(find.byKey(const Key('concept-intro')), findsNothing);
    expect(find.byKey(const Key('concept-open-canvas')), findsNothing);
    expect(find.byKey(const Key('concept-info-title')), findsOneWidget);
    expect(find.text('Gallery · 0'), findsOneWidget);
    expect(find.byKey(const Key('concept-move-mode')), findsNothing);

    await tester.binding.setSurfaceSize(const Size(500, 900));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-workspace-toolbar')), findsOneWidget);
    expect(find.byKey(const Key('concept-surface-pager')), findsNothing);
    expect(tester.getSize(gallery).width, 500);
  });

  testWidgets('desktop Concepts column switches the active Concept',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final first = _conceptWith(id: 'first-concept', title: 'First Concept');
    final second = _conceptWith(id: 'second-concept', title: 'Second Concept');
    await repository.saveConcept(first);
    await repository.saveConcept(second);

    await tester.pumpWidget(_app(
      repository,
      const [],
      first,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('concept-quick-list')), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('concept-quick-open-second-concept')),
    );
    await tester.pumpAndSettle();

    final title = tester.widget<Text>(
      find.byKey(const Key('concept-info-title')),
    );
    expect(title.data, 'Second Concept');
  });

  testWidgets('Canvas opens the shared Collage editor as the adjacent page',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('canvas-photo', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'canvas-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();

    final pagerFinder = find.byKey(const Key('concept-surface-pager'));
    final pager = tester.widget<PageView>(pagerFinder);
    await tester.fling(pagerFinder, const Offset(-1000, 0), 1400);
    await tester.pumpAndSettle();
    expect(pager.controller!.page, closeTo(1, .01));

    // Canvas owns ordinary horizontal gestures so photos can be moved without
    // accidentally navigating away.
    await tester.dragFrom(const Offset(600, 450), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(pager.controller!.page, closeTo(1, .01));

    // Navigation back is limited to an explicit edge gesture (the header's
    // back button uses the same callback).
    await tester.drag(
      find.byKey(const Key('concept-canvas-edge-back-gesture')),
      const Offset(120, 0),
    );
    await tester.pumpAndSettle();
    expect(pager.controller!.page, closeTo(0, .01));

    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('concept-open-canvas')));
    await tester.pumpAndSettle();
    expect(pager.controller!.page, closeTo(1, .01));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith('concept-collage-concept-'),
      ),
      findsOneWidget,
    );
    // The retired custom Canvas model is no longer created.
    expect(await repository.getCanvasDocument(concept.id, ConceptTabKey.all),
        isNull);
    expect(
      (await repository.getReferences(concept.id)).map((item) => item.photoId),
      contains(photo.id),
    );
  });

  testWidgets('Move mode keeps reference cards free of transfer shortcuts',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('move', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'target',
      conceptId: concept.id,
      name: 'Target',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'move-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-move-mode')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('move-reference-move-reference')),
      findsNothing,
    );
  });

  testWidgets('Move drag auto-scrolls the sticky tab strip at its edge',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('edge-drag', path: '/dev/null');
    await repository.saveConcept(concept);
    for (var index = 0; index < 12; index++) {
      await repository.saveTab(ConceptTab(
        id: 'long-tab-$index',
        conceptId: concept.id,
        name: 'Long tab $index',
        order: index,
      ));
    }
    await repository.addReference(ConceptReference(
      id: 'edge-drag-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-move-mode')));
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();

    final source =
        find.byKey(const Key('open-concept-reference-edge-drag-reference'));
    final gesture = await tester.startGesture(tester.getCenter(source));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    final strip = find.byKey(const Key('concept-sticky-tabs'));
    final stripBox = tester.getRect(strip);
    await gesture.moveTo(Offset(stripBox.right - 3, stripBox.center.dy));
    await tester.pump();
    await gesture.moveTo(Offset(stripBox.right - 3, stripBox.center.dy));
    await tester.pump();
    final tabList = find.descendant(
      of: strip,
      matching: find.byType(ListView),
    );
    final position = Scrollable.of(tester.element(tabList)).position;
    expect(position.pixels, greaterThan(0));
    await gesture.up();
  });

  testWidgets('Move mode does not introduce an extra tab-search popover',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('search-move', path: '/dev/null');
    await repository.saveConcept(concept);
    for (var index = 0; index < 15; index++) {
      await repository.saveTab(ConceptTab(
        id: 'search-tab-$index',
        conceptId: concept.id,
        name: index == 14 ? 'Wardrobe details' : 'Reference tab $index',
        order: index,
      ));
    }
    await repository.addReference(ConceptReference(
      id: 'search-move-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-move-mode')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('move-to-tab-search')), findsNothing);
  });

  testWidgets('Reframe activates inline without changing the source',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('reframe', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'reframe-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-reframe-mode')));
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.longPress(
      find.byKey(const Key('open-concept-reference-reframe-reference')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-reframe-viewport')), findsNothing);
    expect(
      find.byKey(const Key('concept-reference-frame-reframe-reference')),
      findsOneWidget,
    );
    // A normal tap ends the inline edit and persists the card frame.
    await tester.tap(
      find.byKey(const Key('open-concept-reference-reframe-reference')),
    );
    await tester.pumpAndSettle();

    final reference = (await repository.getReferences(concept.id)).single;
    expect(reference.frame.scale, 1);
    expect(reference.photoId, photo.id);
  });

  testWidgets('neutral long press selects instead of opening the viewer',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('select', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'select-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    var viewerOpened = false;
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      viewerBuilder: (_, __) {
        viewerOpened = true;
        return const SizedBox();
      },
    ));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    final card =
        find.byKey(const Key('open-concept-reference-select-reference'));
    await tester.longPress(card);
    await tester.pump();
    await tester.tap(card);
    await tester.pump();
    expect(viewerOpened, isFalse);
  });

  testWidgets('Concept selection exposes only Concept-safe actions',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('safe-actions', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'safe-actions-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(
      const Key('open-concept-reference-safe-actions-reference'),
    ));
    await tester.pump();

    expect(find.byTooltip('View selected photos'), findsOneWidget);
    expect(find.byTooltip('Add / remove tags'), findsOneWidget);
    expect(find.byTooltip('Add to folder'), findsOneWidget);
    expect(find.byTooltip('Add selected to Shot list'), findsOneWidget);
    expect(find.byTooltip('Share selected photos'), findsOneWidget);
    expect(find.byTooltip('Remove selected from Concept'), findsOneWidget);
    expect(find.byTooltip('Create video slideshow'), findsNothing);
    expect(find.byTooltip('Create free collage'), findsNothing);
    expect(find.byTooltip('Delete chosen media'), findsNothing);
  });

  testWidgets('Remove from Concept keeps the source Photo', (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('remove-reference-only', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'remove-reference-only-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await repository.addTodo(ConceptTodo(
      id: 'remove-reference-only-todo',
      conceptId: concept.id,
      referenceId: 'remove-reference-only-reference',
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(
      const Key('open-concept-reference-remove-reference-only-reference'),
    ));
    await tester.pump();
    await tester.tap(find.byTooltip('Remove selected from Concept'));
    await tester.pumpAndSettle();

    expect(find.text('Remove from Concept?'), findsOneWidget);
    expect(
      find.textContaining('original remains in All Photos'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, 'Remove from Concept'));
    await tester.pumpAndSettle();

    expect(await repository.getReferences(concept.id), isEmpty);
    expect(await repository.getTodos(concept.id), isEmpty);
    final bloc = BlocProvider.of<PhotoBloc>(
      tester.element(find.byType(ConceptDetailScreen)),
    );
    expect((bloc.state as PhotoLoaded).photos.single.id, photo.id);
  });

  testWidgets('Shot list selection removes only the Shot list membership',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept().copyWith(lastActiveTabKey: ConceptTabKey.todo);
    final photo = _photo('remove-from-shot-list', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'remove-from-shot-list-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await repository.addTodo(ConceptTodo(
      id: 'remove-from-shot-list-todo',
      conceptId: concept.id,
      referenceId: 'remove-from-shot-list-reference',
      order: 0,
    ));

    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(
      const Key('open-concept-reference-remove-from-shot-list-reference'),
    ));
    await tester.pump();

    final removeFromShotList = find.byTooltip('Remove selected from Shot list');
    expect(removeFromShotList, findsOneWidget);
    await tester.tap(removeFromShotList);
    await tester.pumpAndSettle();

    expect(await repository.getTodos(concept.id), isEmpty);
    expect(
      (await repository.getReferences(concept.id)).single.photoId,
      photo.id,
    );
  });

  testWidgets('desktop context menu mirrors safe actions and uses selection',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final first = _photo('context-first', path: '/dev/null');
    final second = _photo('context-second', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'context-first-reference',
      conceptId: concept.id,
      photoId: first.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'context-second-reference',
      conceptId: concept.id,
      photoId: second.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(
      repository,
      [first, second],
      concept,
      desktopWorkspaceOverride: true,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    final firstCard = find.byKey(
      const Key('open-concept-reference-context-first-reference'),
    );
    final secondCard = find.byKey(
      const Key('open-concept-reference-context-second-reference'),
    );
    await tester.longPress(firstCard);
    await tester.pump();
    await tester.tap(secondCard);
    await tester.pump();
    await tester.tap(firstCard, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(find.text('View fullscreen'), findsOneWidget);
    expect(find.text('Add / remove tags'), findsOneWidget);
    expect(find.text('Add to folder'), findsOneWidget);
    expect(find.text('Add to tab'), findsOneWidget);
    expect(find.text('Move to tab'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Remove from Concept'), findsOneWidget);
    expect(find.text('Create video slideshow'), findsNothing);
    expect(find.text('Create free collage'), findsNothing);
    expect(find.text('Delete'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
      location: tester.getCenter(find.text('Add to tab')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Add to tab'), findsOneWidget,
        reason: 'the parent menu stays open beside its submenu');
    expect(find.byKey(const Key('desktop-context-submenu')), findsOneWidget);
    expect(find.text('All'), findsWidgets);
    expect(find.text('Shot list'), findsWidgets);
    await tester.tap(find.text('Shot list').last);
    await tester.pumpAndSettle();
    expect((await repository.getTodos(concept.id)).length, 2);
    await mouse.removePointer();
  });

  testWidgets('desktop gallery whitespace menu only opens Add photos',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    var addPhotosCalls = 0;
    await repository.saveConcept(concept);

    await tester.pumpWidget(_app(
      repository,
      const <Photo>[],
      concept,
      desktopWorkspaceOverride: true,
      addPhotosLauncher: () => addPhotosCalls++,
    ));
    await tester.pumpAndSettle();
    final empty = find.byKey(const Key('concept-empty-references'));
    expect(empty, findsOneWidget);
    await tester.tap(empty, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(find.text('Add photos'), findsOneWidget);
    expect(find.text('Add to tab'), findsNothing);
    expect(find.text('Move to tab'), findsNothing);
    expect(find.text('View fullscreen'), findsNothing);

    await tester.tap(find.text('Add photos'));
    await tester.pumpAndSettle();
    expect(addPhotosCalls, 1);
  });

  testWidgets('active multiselect long press drags the selected set to a tab',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final first = _photo('batch-first', path: '/dev/null');
    final second = _photo('batch-second', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'batch-target',
      conceptId: concept.id,
      name: 'Batch target',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'batch-first-reference',
      conceptId: concept.id,
      photoId: first.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'batch-second-reference',
      conceptId: concept.id,
      photoId: second.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(
      repository,
      [first, second],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();

    final firstCard = find.byKey(
      const Key('open-concept-reference-batch-first-reference'),
    );
    final secondCard = find.byKey(
      const Key('open-concept-reference-batch-second-reference'),
    );
    await tester.longPress(firstCard);
    await tester.pump();
    await tester.tap(secondCard);
    await tester.pump();

    final drag = await tester.startGesture(tester.getCenter(firstCard));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await drag.moveTo(tester.getCenter(find.text('Batch target')));
    await tester.pump();
    final dropHighlight = tester.widget<AnimatedContainer>(
      find.byKey(const Key('concept-tab-drop-highlight-batch-target')),
    );
    final dropDecoration = dropHighlight.decoration! as BoxDecoration;
    final dropForeground = dropHighlight.foregroundDecoration! as BoxDecoration;
    expect(dropDecoration.boxShadow, isNotEmpty);
    expect((dropForeground.border! as Border).top.width, 2);
    await drag.up();
    await tester.pumpAndSettle();

    final references = await repository.getReferences(concept.id);
    expect(references.map((reference) => reference.tabId).toSet(), {
      'batch-target',
    });
    expect(find.text('2 references moved to tab'), findsOneWidget);
  });

  testWidgets(
      'dragging selected references to the right edge continues onto Canvas',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final first = _photo('canvas-drag-first', path: '/dev/null');
    final second = _photo('canvas-drag-second', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'canvas-drag-first-reference',
      conceptId: concept.id,
      photoId: first.id,
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'canvas-drag-second-reference',
      conceptId: concept.id,
      photoId: second.id,
      order: 1,
    ));

    await tester.pumpWidget(_app(
      repository,
      [first, second],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('concept-detail-scroll')),
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();

    final firstCard = find.byKey(
      const Key('open-concept-reference-canvas-drag-first-reference'),
    );
    final secondCard = find.byKey(
      const Key('open-concept-reference-canvas-drag-second-reference'),
    );
    await tester.longPress(firstCard);
    await tester.pump();
    await tester.tap(secondCard);
    await tester.pump();

    final drag = await tester.startGesture(tester.getCenter(firstCard));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    final viewSize = tester.view.physicalSize / tester.view.devicePixelRatio;
    await drag.moveTo(Offset(viewSize.width - 3, viewSize.height / 2));
    await tester.pump();
    await drag.moveTo(Offset(viewSize.width - 4, viewSize.height / 2 + 1));
    await tester.pump();
    expect(
        find.byKey(const Key('concept-canvas-edge-handoff')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final surfacePager = tester.widget<PageView>(
      find.byKey(const Key('concept-surface-pager')),
    );
    expect(surfacePager.controller!.page, closeTo(1, .01));
    final canvasPage = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>)
              .value
              .startsWith('concept-collage-page-concept-'),
      skipOffstage: false,
    );
    expect(canvasPage, findsOneWidget);

    final canvasTarget = tester.getRect(canvasPage);
    await drag.moveTo(canvasTarget.center);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>)
                .value
                .startsWith('collage-photo-canvas-drag-'),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('renders a saved frame again after reopening Concept detail',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('framed', path: '/dev/null');
    final frame = NormalizedFrame.validated(
      cropLeft: .1,
      cropTop: .1,
      cropRight: .9,
      cropBottom: .9,
      scale: 1.7,
      offsetX: .2,
      offsetY: -.1,
    );
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'framed-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
      frame: frame,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    final firstTransform = tester.widget<Transform>(find.descendant(
      of: find.byKey(const Key('concept-reference-frame-framed-reference')),
      matching: find.byKey(const Key('concept-reference-frame-transform')),
    ));
    expect(firstTransform.transform.storage[0], greaterThan(1.7));

    // A fresh screen must render the durable reference frame, not a transient
    // visual state from the previous screen.
    await tester.pumpWidget(_app(repository, [photo], concept));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    final reopenedTransform = tester.widget<Transform>(find.descendant(
      of: find.byKey(const Key('concept-reference-frame-framed-reference')),
      matching: find.byKey(const Key('concept-reference-frame-transform')),
    ));
    expect(reopenedTransform.transform.storage[0],
        firstTransform.transform.storage[0]);
  });

  testWidgets(
      'Reframe keeps its opening frame until an inline gesture changes it',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('reset', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'reset-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
      frame: NormalizedFrame.validated(
        cropLeft: .1,
        cropTop: .1,
        cropRight: .9,
        cropBottom: .9,
        scale: 2,
        offsetX: .3,
        offsetY: -.3,
      ),
    ));
    await tester.pumpWidget(_app(repository, [photo], concept));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-reframe-mode')));
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.longPress(
      find.byKey(const Key('open-concept-reference-reset-reference')),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(
      const Key('open-concept-reference-reset-reference'),
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    final saved = (await repository.getReferences(concept.id)).single.frame;
    expect(saved.scale, 2);
    expect(saved.offsetX, .3);
    expect(saved.offsetY, -.3);
  });

  testWidgets('Shot list has no per-card transfer shortcut in move mode',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('todo-move', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'poses',
      conceptId: concept.id,
      name: 'Poses',
      order: 0,
    ));
    await repository.addReference(ConceptReference(
      id: 'todo-move-reference',
      conceptId: concept.id,
      photoId: photo.id,
      tabId: 'poses',
      order: 0,
    ));
    await tester.pumpWidget(_app(
      repository,
      [photo],
      concept,
      desktopWorkspaceOverride: false,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-move-mode')));
    await tester.pumpAndSettle();
    final reference = (await repository.getReferences(concept.id)).single;
    expect(reference.tabId, 'poses');
    expect(await repository.getTodos(concept.id), isEmpty);
    expect(
      find.byKey(const Key('move-reference-todo-move-reference')),
      findsNothing,
    );
  });

  testWidgets('Reframe has no modal keyboard editor', (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('keyboard-reframe', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.addReference(ConceptReference(
      id: 'keyboard-reference',
      conceptId: concept.id,
      photoId: photo.id,
      order: 0,
    ));
    await tester.pumpWidget(_app(repository, [photo], concept));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concept-reframe-mode')));
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.longPress(
      find.byKey(const Key('open-concept-reference-keyboard-reference')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-reframe-viewport')), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });
}

Widget _app(
  ConceptRepository concepts,
  List<Photo> photos,
  Concept concept, {
  Widget Function(Concept concept)? editorBuilder,
  Widget Function(List<Photo> photos, int initialIndex)? viewerBuilder,
  Widget Function(
    List<Photo> photos,
    int initialIndex,
    CameraReferenceContext context,
  )? cameraViewerBuilder,
  Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder,
  bool? desktopWorkspaceOverride,
  VoidCallback? addPhotosLauncher,
  List<NavigatorObserver> navigatorObservers = const [],
}) =>
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ConceptRepository>.value(value: concepts),
        RepositoryProvider<PhotoRepository>.value(value: _PhotoStore(photos)),
      ],
      child: MultiBlocProvider(
        providers: [
          BlocProvider(
            create: (context) =>
                PhotoBloc(photoRepository: context.read<PhotoRepository>())
                  ..add(LoadPhotos()),
          ),
          BlocProvider(
            create: (_) => TagBloc(tagRepository: _TagStore())..add(LoadTags()),
          ),
        ],
        child: MaterialApp(
          navigatorObservers: navigatorObservers,
          home: ConceptDetailScreen(
            concept: concept,
            editorBuilder: editorBuilder,
            viewerBuilder: viewerBuilder,
            cameraViewerBuilder: cameraViewerBuilder,
            referenceImageBuilder: referenceImageBuilder,
            desktopWorkspaceOverride: desktopWorkspaceOverride,
            addPhotosLauncher: addPhotosLauncher,
          ),
        ),
      ),
    );

Concept _concept() => Concept(
      id: 'concept',
      title: 'Quiet Motion',
      shortBrief: 'A study in stillness',
      shootNotes: 'Leave room for silence.',
      location: 'Old Harbour Studio',
      shootDate: DateTime(2026, 10, 10),
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
    );

Concept _conceptWith({required String id, required String title}) => Concept(
      id: id,
      title: title,
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
    );

Photo _photo(String id, {String? path}) => Photo(
      id: id,
      path: path ?? '/does/not/exist/$id.jpg',
      fileName: '$id.jpg',
      folderIds: const [],
      tagIds: const [],
      dateAdded: DateTime(2026, 10, 1),
      sortOrder: 0,
      mediaType: 'image',
    );

class _PhotoStore implements PhotoRepository {
  _PhotoStore(Iterable<Photo> values) : _values = List.of(values);

  final List<Photo> _values;

  @override
  Future<void> addPhoto(Photo photo) async => _values.add(photo);

  @override
  Future<void> clearTemporaryFiles() async {}

  @override
  Future<void> deletePhoto(String id) async =>
      _values.removeWhere((photo) => photo.id == id);

  @override
  Future<List<Photo>> getPhotos() async => List.of(_values);

  @override
  Future<void> updatePhoto(Photo photo) async {
    final index = _values.indexWhere((value) => value.id == photo.id);
    if (index >= 0) _values[index] = photo;
  }

  @override
  Future<void> updatePhotosAtomically(List<Photo> photos) async {
    final replacements = {for (final photo in photos) photo.id: photo};
    for (var index = 0; index < _values.length; index++) {
      _values[index] = replacements[_values[index].id] ?? _values[index];
    }
  }
}

class _TagStore implements TagRepository {
  @override
  Future<void> addTag(Tag tag) async {}
  @override
  Future<void> deleteTag(String id) async {}
  @override
  Future<List<Tag>> getTags() async => const [];
  @override
  Future<void> updateTag(Tag tag) async {}
}

class _EditorReturnStub extends StatelessWidget {
  const _EditorReturnStub({required this.onSave});
  final Future<void> Function() onSave;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: TextButton(
          key: const Key('editor-return-save'),
          onPressed: () async {
            await onSave();
            if (context.mounted) Navigator.of(context).pop();
          },
          child: const Text('Save'),
        ),
      );
}
