import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_canvas_screen.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

void main() {
  testWidgets(
    'macOS Studio exposes Concept/tab navigation, properties, Fit and Space pan',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final concepts = InMemoryConceptRepository();
      final concept = _concept('concept-1', 'Quiet Motion');
      final other = _concept('concept-2', 'Night Portraits');
      final photo = _photo('photo-1');
      final distantPhoto = _photo('photo-2');
      await concepts.saveConcept(concept);
      await concepts.saveConcept(other);
      await concepts.saveTab(ConceptTab(
        id: 'lighting',
        conceptId: concept.id,
        name: 'Lighting',
        order: 0,
      ));
      await concepts.addReference(ConceptReference(
        id: 'reference-1',
        conceptId: concept.id,
        photoId: photo.id,
        order: 0,
      ));
      await concepts.addReference(ConceptReference(
        id: 'reference-2',
        conceptId: concept.id,
        photoId: distantPhoto.id,
        order: 1,
      ));
      final document = await concepts.getOrCreateCanvasDocument(
        concept.id,
        ConceptTabKey.all,
        'canvas-all',
      );
      await concepts.saveCanvasInstance(CanvasInstance(
        id: 'instance-1',
        documentId: document.id,
        referenceId: 'reference-1',
        x: 120,
        y: 120,
        scale: 1,
        rotation: 0,
        zIndex: 0,
      ));
      await concepts.saveCanvasInstance(CanvasInstance(
        id: 'instance-2',
        documentId: document.id,
        referenceId: 'reference-2',
        x: 1080,
        y: 820,
        scale: 1.25,
        rotation: .2,
        zIndex: 1,
      ));

      await tester.pumpWidget(_app(concepts, [photo, distantPhoto], concept));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('concept-studio')), findsOneWidget);
      expect(
          find.byKey(const Key('concept-studio-properties')), findsOneWidget);
      expect(find.byKey(const Key('concept-studio-concept-concept-1')),
          findsOneWidget);
      expect(find.byKey(const Key('concept-studio-concept-concept-2')),
          findsOneWidget);
      expect(
          find.byKey(const Key('concept-studio-tab-Lighting')), findsOneWidget);

      // A regular card drag commits a Studio draft before its repository write
      // completes. Properties must use that latest x/y, not the initial
      // FutureBuilder value, when it subsequently changes scale/rotation.
      final normalMoveHandle = find.byKey(const Key('canvas-move-instance-1'));
      final normalDrag =
          await tester.startGesture(tester.getCenter(normalMoveHandle));
      await normalDrag.moveBy(const Offset(32, 0));
      await normalDrag.up();
      await tester.pumpAndSettle();
      final movedBeforeProperties =
          (await concepts.getCanvasInstances(document.id))
              .firstWhere((item) => item.id == 'instance-1');
      expect(movedBeforeProperties.x, greaterThan(120));

      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(viewer.panEnabled, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .panEnabled,
        isTrue,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        tester
            .widget<InteractiveViewer>(find.byType(InteractiveViewer))
            .panEnabled,
        isFalse,
      );

      viewer.transformationController!.value = Matrix4.diagonal3Values(2, 2, 1);
      await tester.tap(find.byKey(const Key('concept-studio-fit')));
      await tester.pump();
      final fitted = viewer.transformationController!.value;
      // This board is deliberately spread far from the origin. Fit must use
      // durable card bounds, rather than merely resetting to identity.
      expect(fitted.storage[0], lessThan(1));
      expect(
          fitted.storage[12].abs() + fitted.storage[13].abs(), greaterThan(1));
      final persistedBeforePan = await concepts.getCanvasInstances(document.id);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.pump();
      final handle = find.byKey(const Key('canvas-move-instance-1'));
      final drag = await tester.startGesture(tester.getCenter(handle));
      await drag.moveBy(const Offset(64, 32));
      await drag.up();
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      await tester.pump();
      final afterPan = viewer.transformationController!.value;
      expect(afterPan.storage[12], isNot(equals(fitted.storage[12])));
      final persistedAfterPan = await concepts.getCanvasInstances(document.id);
      expect(
        persistedAfterPan.map((item) => '${item.id}:${item.x}:${item.y}'),
        equals(
          persistedBeforePan.map((item) => '${item.id}:${item.x}:${item.y}'),
        ),
      );

      await tester.tap(find.byKey(const Key('canvas-select-instance-1')));
      await tester.pump();
      expect(find.text('Reference'), findsOneWidget);
      await tester.tap(find.byTooltip('Scale up'));
      await tester.pumpAndSettle();
      final visibleScale = tester.widget<Transform>(
        find.byKey(const Key('canvas-instance-scale-instance-1')),
      );
      expect(visibleScale.transform.storage[0], closeTo(1.1, .0001));
      expect(
        (await concepts.getCanvasInstances(document.id))
            .firstWhere((item) => item.id == 'instance-1')
            .scale,
        closeTo(1.1, .0001),
      );
      expect(
        (await concepts.getCanvasInstances(document.id))
            .firstWhere((item) => item.id == 'instance-1')
            .x,
        movedBeforeProperties.x,
      );
      await tester.tap(find.descendant(
        of: find.byKey(const Key('concept-studio-properties')),
        matching: find.byTooltip('Rotate'),
      ));
      await tester.pumpAndSettle();
      final visibleRotation = tester.widget<Transform>(
        find.byKey(const Key('canvas-instance-rotation-instance-1')),
      );
      expect(visibleRotation.transform.storage[0], lessThan(1));
      expect(
        (await concepts.getCanvasInstances(document.id))
            .firstWhere((item) => item.id == 'instance-1')
            .rotation,
        greaterThan(0),
      );
      expect(
        (await concepts.getCanvasInstances(document.id))
            .firstWhere((item) => item.id == 'instance-1')
            .x,
        movedBeforeProperties.x,
      );
    },
    skip: !isMacOSDesktopPlatform,
  );

  testWidgets(
    'Studio navigates durable Concept and tab canvases without recreating them',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = InMemoryConceptRepository();
      final first = _concept('first', 'First');
      final second = _concept('second', 'Second');
      await repository.saveConcept(first);
      await repository.saveConcept(second);
      await repository.saveTab(ConceptTab(
        id: 'first-tab',
        conceptId: first.id,
        name: 'Lighting',
        order: 0,
      ));
      await repository.saveTab(ConceptTab(
        id: 'second-tab',
        conceptId: second.id,
        name: 'Wardrobe',
        order: 0,
      ));
      final firstNamed = await repository.getOrCreateCanvasDocument(
        first.id,
        ConceptTabKey.named('first-tab'),
        'first-lighting',
      );
      final secondAll = await repository.getOrCreateCanvasDocument(
        second.id,
        ConceptTabKey.all,
        'second-all',
      );

      await tester.pumpWidget(_app(repository, const [], first));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('concept-studio-tab-Lighting')));
      await tester.pumpAndSettle();
      expect(
        (await repository.getCanvasDocument(
          first.id,
          ConceptTabKey.named('first-tab'),
        ))
            ?.id,
        firstNamed.id,
      );

      await tester.tap(find.byKey(const Key('concept-studio-concept-second')));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const Key('concept-studio-tab-Wardrobe')), findsOneWidget);
      expect(
        (await repository.getCanvasDocument(second.id, ConceptTabKey.all))?.id,
        secondAll.id,
      );
    },
    skip: !isMacOSDesktopPlatform,
  );
}

Widget _app(
  ConceptRepository concepts,
  List<Photo> photos,
  Concept concept,
) =>
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ConceptRepository>.value(value: concepts),
        RepositoryProvider<PhotoRepository>.value(value: _PhotoStore(photos)),
      ],
      child: BlocProvider(
        create: (context) =>
            PhotoBloc(photoRepository: context.read<PhotoRepository>())
              ..add(LoadPhotos()),
        child: MaterialApp(
          home:
              ConceptCanvasScreen(concept: concept, tabKey: ConceptTabKey.all),
        ),
      ),
    );

Concept _concept(String id, String title) => Concept(
      id: id,
      title: title,
      createdAt: DateTime(2026, 10, 1),
      updatedAt: DateTime(2026, 10, 1),
    );

Photo _photo(String id) => Photo(
      id: id,
      path: '/dev/null',
      fileName: '$id.jpg',
      folderIds: const [],
      tagIds: const [],
      dateAdded: DateTime(2026, 10, 1),
      sortOrder: 0,
      mediaType: 'image',
    );

class _PhotoStore implements PhotoRepository {
  _PhotoStore(Iterable<Photo> photos) : _photos = List.of(photos);
  final List<Photo> _photos;

  @override
  Future<void> addPhoto(Photo photo) async => _photos.add(photo);

  @override
  Future<void> clearTemporaryFiles() async {}

  @override
  Future<void> deletePhoto(String id) async =>
      _photos.removeWhere((photo) => photo.id == id);

  @override
  Future<List<Photo>> getPhotos() async => List.of(_photos);

  @override
  Future<void> updatePhoto(Photo photo) async {
    final index = _photos.indexWhere((item) => item.id == photo.id);
    if (index >= 0) _photos[index] = photo;
  }

  @override
  Future<void> updatePhotosAtomically(List<Photo> photos) async {
    for (final photo in photos) {
      await updatePhoto(photo);
    }
  }
}
