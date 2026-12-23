import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  Concept concept(String id) => Concept(
        id: id,
        title: 'Quiet motion',
        createdAt: DateTime(2026, 10, 10),
        updatedAt: DateTime(2026, 10, 10),
      );

  ConceptReference reference({
    String id = 'ref-1',
    String conceptId = 'concept-1',
    String photoId = 'photo-1',
    String? tabId,
  }) =>
      ConceptReference(
        id: id,
        conceptId: conceptId,
        photoId: photoId,
        tabId: tabId,
        order: 0,
      );

  group('Concept domain', () {
    test('keeps independent atomic orders for All, named tab and Shot list',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveTab(ConceptTab(
        id: 'poses',
        conceptId: 'concept-1',
        name: 'Poses',
        order: 0,
      ));
      for (var index = 0; index < 3; index++) {
        await repository.addReference(ConceptReference(
          id: 'ref-$index',
          conceptId: 'concept-1',
          photoId: 'photo-$index',
          tabId: index < 2 ? 'poses' : null,
          order: index,
        ));
      }
      await repository.addTodo(ConceptTodo(
        id: 'todo-0',
        conceptId: 'concept-1',
        referenceId: 'ref-0',
        order: 0,
      ));
      await repository.addTodo(ConceptTodo(
        id: 'todo-2',
        conceptId: 'concept-1',
        referenceId: 'ref-2',
        order: 1,
      ));

      await repository.reorderReferences(
        'concept-1',
        ConceptTabKey.all,
        <String>['ref-2', 'ref-0', 'ref-1'],
      );
      await repository.reorderReferences(
        'concept-1',
        ConceptTabKey.named('poses'),
        <String>['ref-1', 'ref-0'],
      );
      await repository.reorderReferences(
        'concept-1',
        ConceptTabKey.todo,
        <String>['ref-2', 'ref-0'],
      );

      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.all,
        ))
            .map((value) => value.id),
        <String>['ref-2', 'ref-0', 'ref-1'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('poses'),
        ))
            .map((value) => value.id),
        <String>['ref-1', 'ref-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.todo,
        ))
            .map((value) => value.id),
        <String>['ref-2', 'ref-0'],
      );

      await expectLater(
        repository.reorderReferences(
          'concept-1',
          ConceptTabKey.all,
          <String>['ref-0', 'ref-0', 'ref-1'],
        ),
        throwsArgumentError,
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.all,
        ))
            .map((value) => value.id),
        <String>['ref-2', 'ref-0', 'ref-1'],
      );

      await repository.assignReferenceToTab('ref-1', null);
      await repository.assignReferenceToTab('ref-2', 'poses');
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('poses'),
        ))
            .map((value) => value.id),
        <String>['ref-0', 'ref-2'],
      );
      await repository.removeReference('ref-0');
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.all,
        ))
            .map((value) => value.id),
        <String>['ref-2', 'ref-1'],
      );
    });

    test('batch transfer prevalidates then appends the ordered block',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveConcept(concept('concept-2'));
      for (final tab in <ConceptTab>[
        ConceptTab(
          id: 'source',
          conceptId: 'concept-1',
          name: 'Source',
          order: 0,
        ),
        ConceptTab(
          id: 'target',
          conceptId: 'concept-1',
          name: 'Target',
          order: 1,
        ),
      ]) {
        await repository.saveTab(tab);
      }
      for (var index = 0; index < 4; index++) {
        await repository.addReference(ConceptReference(
          id: 'transfer-$index',
          conceptId: 'concept-1',
          photoId: 'transfer-photo-$index',
          tabId: index < 3 ? 'source' : 'target',
          order: index,
        ));
      }
      await repository.addReference(ConceptReference(
        id: 'other-concept',
        conceptId: 'concept-2',
        photoId: 'other-photo',
        order: 0,
      ));

      await expectLater(
        repository.transferReferencesToTab(
          'concept-1',
          ConceptTabKey.named('target'),
          <String>['transfer-1', 'other-concept'],
        ),
        throwsArgumentError,
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('source'),
        ))
            .map((value) => value.id),
        <String>['transfer-0', 'transfer-1', 'transfer-2'],
      );

      await repository.transferReferencesToTab(
        'concept-1',
        ConceptTabKey.named('target'),
        <String>['transfer-2', 'transfer-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('target'),
        ))
            .map((value) => value.id),
        <String>['transfer-3', 'transfer-2', 'transfer-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('source'),
        ))
            .map((value) => value.id),
        <String>['transfer-1'],
      );

      await repository.transferReferencesToTab(
        'concept-1',
        ConceptTabKey.all,
        <String>['transfer-2', 'transfer-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('target'),
        ))
            .map((value) => value.id),
        <String>['transfer-3'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.all,
        ))
            .map((value) => value.id),
        <String>['transfer-0', 'transfer-1', 'transfer-2', 'transfer-3'],
      );

      await repository.transferReferencesToTab(
        'concept-1',
        ConceptTabKey.todo,
        <String>['transfer-2', 'transfer-0'],
      );
      await repository.transferReferencesToTab(
        'concept-1',
        ConceptTabKey.todo,
        <String>['transfer-1', 'transfer-2'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.todo,
        ))
            .map((value) => value.id),
        <String>['transfer-0', 'transfer-1', 'transfer-2'],
      );
    });

    test('context Add is additive and Move removes only the visible scope',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      for (final tab in <ConceptTab>[
        ConceptTab(
          id: 'source',
          conceptId: 'concept-1',
          name: 'Source',
          order: 0,
        ),
        ConceptTab(
          id: 'target',
          conceptId: 'concept-1',
          name: 'Target',
          order: 1,
        ),
        ConceptTab(
          id: 'third',
          conceptId: 'concept-1',
          name: 'Third',
          order: 2,
        ),
      ]) {
        await repository.saveTab(tab);
      }
      for (var index = 0; index < 2; index++) {
        await repository.addReference(ConceptReference(
          id: 'context-$index',
          conceptId: 'concept-1',
          photoId: 'context-photo-$index',
          tabId: 'source',
          order: index,
        ));
      }

      await repository.addReferencesToTab(
        'concept-1',
        ConceptTabKey.named('target'),
        <String>['context-1', 'context-0'],
      );
      await repository.addReferencesToTab(
        'concept-1',
        ConceptTabKey.named('target'),
        <String>['context-1', 'context-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('source'),
        ))
            .map((value) => value.id),
        <String>['context-0', 'context-1'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('target'),
        ))
            .map((value) => value.id),
        <String>['context-1', 'context-0'],
      );

      await repository.addReferencesToTab(
        'concept-1',
        ConceptTabKey.named('third'),
        <String>['context-0'],
      );
      await repository.moveReferencesBetweenTabs(
        'concept-1',
        ConceptTabKey.named('source'),
        ConceptTabKey.named('target'),
        <String>['context-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('source'),
        ))
            .map((value) => value.id),
        <String>['context-1'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.named('third'),
        ))
            .map((value) => value.id),
        <String>['context-0'],
      );
      expect(
        (await repository.getReferencesForTab(
          'concept-1',
          ConceptTabKey.all,
        ))
            .map((value) => value.id),
        <String>['context-0', 'context-1'],
      );
    });

    test('embedded Canvas keeps full state and follows Gallery deletion',
        () async {
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      final embedded = Collage(
        id: 'concept-collage:concept-1:all',
        title: 'Quiet motion · All',
        backgroundColorValue: 0xFF222222,
        backgroundTextureId: 'sandpaper',
        backgroundTextureOpacity: .28,
        items: <CollageItem>[
          CollageItem(
            fileName: 'first.jpg',
            photoId: 'photo-1',
            offsetX: 12,
            offsetY: 24,
            scale: 1.5,
            rotation: .2,
            baseWidth: 300,
            baseHeight: 200,
            internalOffsetX: 4,
            internalOffsetY: 8,
            brightness: .1,
            saturation: .2,
            temp: .3,
            hue: .4,
            contrast: .5,
            opacity: .9,
            cropRectLeft: .1,
            cropRectTop: .1,
            cropRectRight: .9,
            cropRectBottom: .9,
            zIndex: 2,
          ),
          CollageItem(
            fileName: 'second.jpg',
            photoId: 'photo-2',
            offsetX: 40,
            offsetY: 50,
            scale: 1,
            rotation: 0,
            baseWidth: 200,
            baseHeight: 200,
            internalOffsetX: 0,
            internalOffsetY: 0,
            brightness: 0,
            saturation: 0,
            temp: 0,
            hue: 0,
            contrast: 0,
            opacity: 1,
            cropRectLeft: 0,
            cropRectTop: 0,
            cropRectRight: 1,
            cropRectBottom: 1,
            zIndex: 1,
          ),
        ],
        dateCreated: now,
        dateUpdated: now,
        canvasOffsetX: 100,
        canvasOffsetY: 200,
        canvasScale: 2,
        viewZones: <CollageViewZoneEntry>[
          CollageViewZoneEntry(
            index: 0,
            translationX: 10,
            translationY: 20,
            scale: 3,
          ),
        ],
        drawingStrokes: <CollageDrawingStroke>[
          CollageDrawingStroke(
            id: 'stroke',
            pointValues: <double>[0, 0, 10, 10],
            colorValue: 0xFFFFFFFF,
            width: 3,
            opacity: 1,
            isEraser: false,
            zIndex: 3,
          ),
        ],
        textItems: <CollageTextItem>[
          CollageTextItem(
            id: 'text',
            text: 'Pose',
            offsetX: 10,
            offsetY: 20,
            width: 200,
            fontSize: 32,
            colorValue: 0xFFFFFFFF,
            opacity: 1,
            fontFamily: 'Arial',
            bold: true,
            italic: false,
            textAlign: CollageTextItem.alignCenter,
            zIndex: 4,
          ),
        ],
      );
      await repository.saveConcept(Concept(
        id: 'concept-1',
        title: 'Quiet motion',
        createdAt: now,
        updatedAt: now,
        canvasCollages: <String, Collage>{ConceptTabKey.all: embedded},
      ));
      await repository.addReference(reference());
      await repository.addReference(reference(
        id: 'ref-2',
        photoId: 'photo-2',
      ));

      await repository.removeReference('ref-1');

      final saved = (await repository.getConcept('concept-1'))!
          .canvasCollages[ConceptTabKey.all]!;
      expect(saved.items.map((item) => item.photoId), <String?>['photo-2']);
      expect(saved.backgroundColorValue, 0xFF222222);
      expect(saved.backgroundTextureId, 'sandpaper');
      expect(saved.backgroundTextureOpacity, .28);
      expect(saved.canvasOffsetX, 100);
      expect(saved.canvasOffsetY, 200);
      expect(saved.canvasScale, 2);
      expect(saved.viewZones, hasLength(1));
      expect(saved.drawingStrokes?.single.id, 'stroke');
      expect(saved.textItems?.single.text, 'Pose');
    });

    test(
        'memo templates materialize with fresh IDs and checklist copies are local',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveConcept(concept('concept-2'));
      final now = DateTime.utc(2026, 10, 10);
      await repository.saveMemoTemplate(MemoTemplate(
        id: 'template-1',
        title: '  Home  ',
        body: ShootMemo(blocks: <ShootMemoBlock>[
          ShootMemoBlock.paragraph(id: 'template-block', text: 'Plan'),
          ShootMemoBlock.list(id: 'template-list', text: 'Reference clothes'),
        ]),
        createdAt: now,
        updatedAt: now,
      ));
      await repository.insertMemoTemplates('concept-1', <String>['template-1']);
      final inserted = await repository.getConceptMemo('concept-1');
      expect(inserted.blocks.map((block) => block.text),
          <String>['Home', 'Plan', 'Reference clothes']);
      expect(inserted.blocks.first.bold, isTrue);
      expect(inserted.blocks.map((block) => block.id).toSet(), hasLength(3));
      expect((await repository.getConceptMemo('concept-2')).blocks, isEmpty);

      await repository.saveChecklistTemplate(ChecklistTemplate(
        id: 'check-1',
        text: 'Confirm clothes',
        createdAt: now,
        updatedAt: now,
      ));
      await repository.insertChecklistTemplates(
          'concept-1', <String>['check-1', 'check-1']);
      final items = await repository.getConceptChecklist('concept-1');
      expect(items, hasLength(1));
      expect(items.single.isDone, isFalse);
      expect(items.single.order, 0);
      await repository.saveConceptChecklistItem(ConceptChecklistItem(
        id: items.single.id,
        conceptId: 'concept-1',
        text: items.single.text,
        order: 0,
        isDone: true,
        completedAt: now,
      ));
      expect((await repository.getConceptChecklist('concept-1')).single.isDone,
          isTrue);
      expect(await repository.getConceptChecklist('concept-2'), isEmpty);
    });

    test('named tabs own a reference, while All remains virtual', () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveTab(
        ConceptTab(
            id: 'tab-light',
            conceptId: 'concept-1',
            name: 'Lighting',
            order: 0),
      );
      final added =
          await repository.addReference(reference(tabId: 'tab-light'));

      expect(added.tabId, 'tab-light');
      expect(ConceptTabKey.isSystem(ConceptTabKey.all), isTrue);
      expect((await repository.getTabs('concept-1')).single.name, 'Lighting');
      await expectLater(
        repository.assignReferenceToTab(added.id, 'all'),
        throwsArgumentError,
      );
    });

    test('adding a photo and a To-do association is idempotent', () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      final first = await repository.addReference(reference());
      final second = await repository.addReference(reference(id: 'ref-retry'));
      final todo = ConceptTodo(
          id: 'todo-1',
          conceptId: 'concept-1',
          referenceId: first.id,
          order: 0);
      final duplicate = ConceptTodo(
          id: 'todo-retry',
          conceptId: 'concept-1',
          referenceId: first.id,
          order: 1);

      expect(second.id, first.id);
      expect((await repository.addTodo(todo)).id, 'todo-1');
      expect((await repository.addTodo(duplicate)).id, 'todo-1');
      expect((await repository.getTodos('concept-1')), hasLength(1));
    });

    test('deleting a tab unassigns references and removes only tab canvas',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveTab(
        ConceptTab(
            id: 'tab-poses', conceptId: 'concept-1', name: 'Poses', order: 0),
      );
      await repository.saveConcept(
        (await repository.getConcept('concept-1'))!.copyWith(
          lastActiveTabKey: ConceptTabKey.named('tab-poses'),
        ),
      );
      await repository.addReference(reference(tabId: 'tab-poses'));
      await repository.saveCanvasDocument(
        CanvasDocument(
            id: 'canvas-1',
            conceptId: 'concept-1',
            tabKey: ConceptTabKey.named('tab-poses')),
      );
      await repository.saveCanvasInstance(
        CanvasInstance(
          id: 'instance-1',
          documentId: 'canvas-1',
          referenceId: 'ref-1',
          x: 0,
          y: 0,
          scale: 1,
          rotation: 0,
          zIndex: 0,
        ),
      );

      await repository.deleteTab('tab-poses');

      expect(
          (await repository.getReferences('concept-1')).single.tabId, isNull);
      expect(
          await repository.getCanvasDocument(
              'concept-1', ConceptTabKey.named('tab-poses')),
          isNull);
      expect(await repository.getCanvasInstances('canvas-1'), isEmpty);
      expect((await repository.getReferences('concept-1')).single.photoId,
          'photo-1');
      expect(
        (await repository.getConcept('concept-1'))!.lastActiveTabKey,
        ConceptTabKey.all,
      );
    });

    test('deleting a Concept cascades links but never has a Photo delete path',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.addReference(reference());
      await repository.addTodo(ConceptTodo(
          id: 'todo-1',
          conceptId: 'concept-1',
          referenceId: 'ref-1',
          order: 0));
      await repository.saveCanvasDocument(CanvasDocument(
          id: 'canvas-1', conceptId: 'concept-1', tabKey: ConceptTabKey.all));
      await repository.saveCanvasInstance(CanvasInstance(
          id: 'instance-1',
          documentId: 'canvas-1',
          referenceId: 'ref-1',
          x: 1,
          y: 2,
          scale: 1,
          rotation: 0,
          zIndex: 0));

      await repository.deleteConcept('concept-1');

      expect(await repository.getConcept('concept-1'), isNull);
      expect(await repository.getReferences('concept-1'), isEmpty);
      expect(await repository.getTodos('concept-1'), isEmpty);
      expect(await repository.getCanvasInstances('canvas-1'), isEmpty);
    });

    test('orphan references stay in place and may be replaced deliberately',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.addReference(reference());

      await repository.markPhotoOrphaned('photo-1', DateTime(2026, 10, 11));
      expect((await repository.getReferences('concept-1')).single.isOrphaned,
          isTrue);
      await repository.replaceOrphanReferencePhoto('ref-1', 'replacement');
      final replaced = (await repository.getReferences('concept-1')).single;
      expect(replaced.photoId, 'replacement');
      expect(replaced.isOrphaned, isFalse);
    });

    test('reframe data is normalized and rejects invalid geometry', () {
      final frame = NormalizedFrame.validated(
        cropLeft: .1,
        cropTop: .2,
        cropRight: .9,
        cropBottom: .8,
        scale: 1.4,
        offsetX: -.3,
        offsetY: .25,
      );
      expect(frame.cropRight, .9);
      expect(
        () => NormalizedFrame.validated(
          cropLeft: .8,
          cropTop: 0,
          cropRight: .2,
          cropBottom: 1,
          scale: 1,
          offsetX: 0,
          offsetY: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => NormalizedFrame(
          cropLeft: 0,
          cropTop: 0,
          cropRight: 1,
          cropBottom: 1,
          scale: .9,
          offsetX: 0,
          offsetY: 0,
        ),
        throwsArgumentError,
      );
      expect(
        () => NormalizedFrame.validated(
          cropLeft: 0,
          cropTop: 0,
          cropRight: 1,
          cropBottom: 1,
          scale: 0,
          offsetX: 0,
          offsetY: 0,
        ),
        throwsArgumentError,
      );
    });

    test('canvas instances are independent copies of one reference', () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.addReference(reference());
      await repository.saveCanvasDocument(CanvasDocument(
          id: 'canvas-1', conceptId: 'concept-1', tabKey: ConceptTabKey.all));
      for (final instance in <CanvasInstance>[
        CanvasInstance(
            id: 'a',
            documentId: 'canvas-1',
            referenceId: 'ref-1',
            x: 0,
            y: 0,
            scale: 1,
            rotation: 0,
            zIndex: 0),
        CanvasInstance(
            id: 'b',
            documentId: 'canvas-1',
            referenceId: 'ref-1',
            x: 30,
            y: 20,
            scale: 2,
            rotation: .5,
            zIndex: 1),
      ]) {
        await repository.saveCanvasInstance(instance);
      }
      await repository.removeCanvasInstance('a');
      final remaining = await repository.getCanvasInstances('canvas-1');
      expect(remaining.single.id, 'b');
      expect((await repository.getReferences('concept-1')).single.id, 'ref-1');
    });

    test('canvas drawing is durable tab-owned state, not source state',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.addReference(reference());
      final document = CanvasDocument(
        id: 'canvas-1',
        conceptId: 'concept-1',
        tabKey: ConceptTabKey.all,
      );
      await repository.saveCanvasDocument(document);
      await repository.saveCanvasDocument(document.copyWith(strokes: [
        CanvasStroke(
          id: 'stroke-1',
          points: [CanvasPoint(10, 12), CanvasPoint(30, 48)],
        ),
      ]));

      final stored = await repository.getCanvasDocument(
        'concept-1',
        ConceptTabKey.all,
      );
      expect(stored!.strokes.single.points.last.x, 30);
      expect(
          (await repository.getReferences('concept-1')).single.frame.scale, 1);
    });

    test('rapid strokes atomically create one document and retain every mark',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await Future.wait([
        repository.appendCanvasStroke(
          'concept-1',
          ConceptTabKey.all,
          CanvasStroke(id: 'one', points: [CanvasPoint(1, 1)]),
          'first-document-id',
        ),
        repository.appendCanvasStroke(
          'concept-1',
          ConceptTabKey.all,
          CanvasStroke(id: 'two', points: [CanvasPoint(2, 2)]),
          'second-document-id',
        ),
      ]);
      final document =
          await repository.getCanvasDocument('concept-1', ConceptTabKey.all);
      expect(document?.strokes.map((stroke) => stroke.id), ['one', 'two']);
      expect(document?.id, 'first-document-id');
    });

    test('All, named and To-do canvases remain independent', () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveTab(ConceptTab(
          id: 'poses', conceptId: 'concept-1', name: 'Poses', order: 0));
      await repository.addReference(reference(id: 'all-ref'));
      await repository.addReference(
          reference(id: 'poses-ref', photoId: 'poses-photo', tabId: 'poses'));
      await repository.addTodo(ConceptTodo(
          id: 'todo',
          conceptId: 'concept-1',
          referenceId: 'all-ref',
          order: 0));
      final all = await repository.getOrCreateCanvasDocument(
          'concept-1', ConceptTabKey.all, 'all');
      final named = await repository.getOrCreateCanvasDocument(
          'concept-1', ConceptTabKey.named('poses'), 'named');
      final todo = await repository.getOrCreateCanvasDocument(
          'concept-1', ConceptTabKey.todo, 'todo');
      await repository.saveCanvasInstance(CanvasInstance(
          id: 'all-i',
          documentId: all.id,
          referenceId: 'all-ref',
          x: 1,
          y: 1,
          scale: 1,
          rotation: 0,
          zIndex: 0));
      await repository.saveCanvasInstance(CanvasInstance(
          id: 'named-i',
          documentId: named.id,
          referenceId: 'poses-ref',
          x: 1,
          y: 1,
          scale: 1,
          rotation: 0,
          zIndex: 0));
      await repository.saveCanvasInstance(CanvasInstance(
          id: 'todo-i',
          documentId: todo.id,
          referenceId: 'all-ref',
          x: 1,
          y: 1,
          scale: 1,
          rotation: 0,
          zIndex: 0));
      await repository.removeCanvasInstance('all-i');
      expect(await repository.getCanvasInstances(all.id), isEmpty);
      expect(
          (await repository.getCanvasInstances(named.id)).single.id, 'named-i');
      expect(
          (await repository.getCanvasInstances(todo.id)).single.id, 'todo-i');
      expect((await repository.getReferences('concept-1')).length, 2);
    });

    test('canvas source matrix enforces All, named tab, and To-do membership',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.saveConcept(concept('concept-2'));
      await repository.saveTab(
        ConceptTab(
          id: 'tab-light',
          conceptId: 'concept-1',
          name: 'Lighting',
          order: 0,
        ),
      );
      await repository.addReference(reference(id: 'all-ref'));
      await repository.addReference(reference(
        id: 'tab-ref',
        photoId: 'photo-2',
        tabId: 'tab-light',
      ));
      await repository.addReference(reference(
        id: 'other-ref',
        conceptId: 'concept-2',
        photoId: 'photo-3',
      ));
      await repository.saveCanvasDocument(CanvasDocument(
        id: 'all-canvas',
        conceptId: 'concept-1',
        tabKey: ConceptTabKey.all,
      ));
      await repository.saveCanvasDocument(CanvasDocument(
        id: 'tab-canvas',
        conceptId: 'concept-1',
        tabKey: ConceptTabKey.named('tab-light'),
      ));
      await repository.saveCanvasDocument(CanvasDocument(
        id: 'todo-canvas',
        conceptId: 'concept-1',
        tabKey: ConceptTabKey.todo,
      ));

      await repository.saveCanvasInstance(CanvasInstance(
        id: 'all-instance',
        documentId: 'all-canvas',
        referenceId: 'all-ref',
        x: 0,
        y: 0,
        scale: 1,
        rotation: 0,
        zIndex: 0,
      ));
      await repository.saveCanvasInstance(CanvasInstance(
        id: 'tab-instance',
        documentId: 'tab-canvas',
        referenceId: 'tab-ref',
        x: 0,
        y: 0,
        scale: 1,
        rotation: 0,
        zIndex: 0,
      ));
      await expectLater(
        repository.saveCanvasInstance(CanvasInstance(
          id: 'wrong-tab',
          documentId: 'tab-canvas',
          referenceId: 'all-ref',
          x: 0,
          y: 0,
          scale: 1,
          rotation: 0,
          zIndex: 0,
        )),
        throwsArgumentError,
      );
      await expectLater(
        repository.saveCanvasInstance(CanvasInstance(
          id: 'wrong-concept',
          documentId: 'all-canvas',
          referenceId: 'other-ref',
          x: 0,
          y: 0,
          scale: 1,
          rotation: 0,
          zIndex: 0,
        )),
        throwsArgumentError,
      );
      await expectLater(
        repository.saveCanvasInstance(CanvasInstance(
          id: 'missing-todo',
          documentId: 'todo-canvas',
          referenceId: 'all-ref',
          x: 0,
          y: 0,
          scale: 1,
          rotation: 0,
          zIndex: 0,
        )),
        throwsArgumentError,
      );
      await repository.addTodo(ConceptTodo(
        id: 'todo-1',
        conceptId: 'concept-1',
        referenceId: 'all-ref',
        order: 0,
      ));
      await repository.saveCanvasInstance(CanvasInstance(
        id: 'todo-instance',
        documentId: 'todo-canvas',
        referenceId: 'all-ref',
        x: 0,
        y: 0,
        scale: 1,
        rotation: 0,
        zIndex: 0,
      ));
    });

    test('manual covers validate sources and fall back without deleting Photos',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      await repository.addReference(reference());
      await repository.setManualCover(
        'concept-1',
        ConceptCover.manual(
          source: ConceptCoverSource.conceptReference,
          sourceId: 'ref-1',
        ),
      );
      expect(
        (await repository.getResolvedCover('concept-1')).sourceId,
        'ref-1',
      );

      await repository.markPhotoOrphaned('photo-1', DateTime(2026, 10, 11));
      expect(
        (await repository.getResolvedCover('concept-1')).usesNeutralPlaceholder,
        isTrue,
      );
      await expectLater(
        repository.setManualCover(
          'concept-1',
          ConceptCover.manual(
            source: ConceptCoverSource.conceptReference,
            sourceId: 'missing-ref',
          ),
        ),
        throwsArgumentError,
      );
      await expectLater(
        repository.setManualCover(
          'concept-1',
          ConceptCover.manual(
            source: ConceptCoverSource.photo,
            sourceId: 'unknown-gallery-photo',
          ),
        ),
        throwsArgumentError,
      );
      await repository.reportPhotoAvailability('gallery-photo', true);
      await repository.setManualCover(
        'concept-1',
        ConceptCover.manual(
          source: ConceptCoverSource.photo,
          sourceId: 'gallery-photo',
        ),
      );
      expect(
        (await repository.getResolvedCover('concept-1')).sourceId,
        'gallery-photo',
      );
    });

    test('managed cover and memo assets have controlled ownership and cleanup',
        () async {
      final repository = InMemoryConceptRepository();
      await repository.saveConcept(concept('concept-1'));
      final coverAsset = ManagedMediaAsset(
        id: 'cover-1',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: 'concept-1',
        relativePath: ManagedMediaLayout.relativePath(
          ownerType: ManagedMediaLayout.conceptCoverOwner,
          ownerId: 'concept-1',
          assetId: 'cover-1',
          extension: 'jpg',
        ),
        createdAt: DateTime(2026, 10, 10),
      );
      await repository.saveManagedMediaAsset(coverAsset);
      await repository.setManualCover(
        'concept-1',
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: 'cover-1',
        ),
      );
      await repository.deleteManagedMediaAsset('cover-1');
      expect((await repository.getConcept('concept-1'))!.cover.mode,
          ConceptCoverMode.auto);

      final memoAsset = ManagedMediaAsset(
        id: 'memo-1',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        relativePath: ManagedMediaLayout.relativePath(
          ownerType: ManagedMediaLayout.shootMemoOwner,
          ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
          assetId: 'memo-1',
          extension: 'jpg',
        ),
        createdAt: DateTime(2026, 10, 10),
      );
      await repository.saveManagedMediaAsset(memoAsset);
      await repository.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'memo-block-1',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: 'memo-1',
          ),
        ),
      ]));
      await repository.deleteConcept('concept-1');
      expect(
        (await repository.getManagedMediaAssets()).map((asset) => asset.id),
        contains('memo-1'),
      );
      await repository.deleteManagedMediaAsset('memo-1');
      expect((await repository.getShootMemo()).blocks, isEmpty);
      await expectLater(
        repository.saveManagedMediaAsset(ManagedMediaAsset(
          id: 'bad-owner',
          owner: ManagedMediaOwner.shootMemo,
          ownerId: 'not-global',
          relativePath: ManagedMediaLayout.relativePath(
            ownerType: ManagedMediaLayout.shootMemoOwner,
            ownerId: 'not-global',
            assetId: 'bad-owner',
            extension: 'jpg',
          ),
          createdAt: DateTime(2026, 10, 10),
        )),
        throwsArgumentError,
      );
    });
  });
}
