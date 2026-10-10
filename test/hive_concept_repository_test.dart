import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:photographers_reference_app/backup.service.dart';
import 'package:photographers_reference_app/src/data/repositories/hive_concept_repository.dart';
import 'package:photographers_reference_app/src/data/repositories/photo_repository_impl.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/services/backup_payload.dart';
import 'package:photographers_reference_app/src/storage/concept_hive_bootstrap.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  group('HiveConceptRepository C03', () {
    late Directory root;
    late Directory documents;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('refma-concept-hive-');
      documents = Directory(p.join(root.path, 'documents'));
      await documents.create(recursive: true);
      Hive.init(documents.path);
      _registerLegacyPhotoAdapter();
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
    });

    tearDown(() async {
      await Hive.close();
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('survives restart with cover-only and memo-only records', () async {
      final repository = _repository(documents);
      final concept = _concept('concept-1');
      await repository.saveConcept(concept);
      final cover = _asset(
        id: 'cover-1',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      final memoAsset = _asset(
        id: 'memo-1',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        extension: 'png',
      );
      await _writeAsset(documents, cover, 'cover');
      await _writeAsset(documents, memoAsset, 'memo');
      await repository.saveManagedMediaAsset(cover);
      await repository.saveManagedMediaAsset(memoAsset);
      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: cover.id,
        ),
      );
      await repository.saveShootMemo(
        ShootMemo(
          blocks: <ShootMemoBlock>[
            ShootMemoBlock.paragraph(id: 'p-1', text: 'Keep it quiet'),
            ShootMemoBlock.image(
              id: 'image-1',
              imageSource: MemoImageSource(
                type: MemoImageSourceType.managedMedia,
                sourceId: memoAsset.id,
              ),
            ),
          ],
        ),
      );
      await _flushConceptBoxes();
      await Hive.close();

      Hive.init(documents.path);
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
      final reopened = _repository(documents);

      final persisted = await reopened.getConcept(concept.id);
      expect(persisted?.cover.sourceId, cover.id);
      expect(
        Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences)
            .get('concept_storage_schema_version'),
        1,
      );
      expect(await reopened.getResolvedCover(concept.id),
          isA<ResolvedConceptCover>());
      expect((await reopened.getShootMemo()).blocks, hasLength(2));
      expect(await reopened.getManagedMediaAssets(), hasLength(2));
      expect(
          await File(p.join(documents.path, cover.relativePath)).readAsString(),
          'cover');
      expect(
        await File(p.join(documents.path, memoAsset.relativePath))
            .readAsString(),
        'memo',
      );
    });

    test('backup and restore recover Hive plus both managed-only asset types',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-restore');
      await repository.saveConcept(concept);
      final cover = _asset(
        id: 'cover-restore',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      final memoAsset = _asset(
        id: 'memo-restore',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        extension: 'jpg',
      );
      await repository.saveManagedMediaAsset(cover);
      await repository.saveManagedMediaAsset(memoAsset);
      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: cover.id,
        ),
      );
      await repository.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'memo-image',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: memoAsset.id,
          ),
        ),
      ]));
      await _writeAsset(documents, cover, 'cover-restored');
      await _writeAsset(documents, memoAsset, 'memo-restored');
      await _flushConceptBoxes();
      await Hive.close();

      final snapshot = Directory(p.join(root.path, 'snapshot'));
      await snapshot.create(recursive: true);
      await BackupPayload.copyRestorePayload(documents, snapshot);
      await _write(
          documents, 'managed_media/v1/shoot_memo/global/new.jpg', 'new');
      final fallback = Directory(p.join(root.path, 'fallback'));
      await fallback.create(recursive: true);
      await BackupPayload.replaceTargetsWithPayload(
        restoreSource: snapshot,
        documentsDirectory: documents,
        fallbackDirectory: fallback,
      );

      Hive.init(documents.path);
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
      final restored = _repository(documents);
      expect((await restored.getConcept(concept.id))?.title, concept.title);
      expect((await restored.getManagedMediaAssets()).map((asset) => asset.id),
          containsAll(<String>[cover.id, memoAsset.id]));
      expect(
          await File(p.join(documents.path, cover.relativePath)).readAsString(),
          'cover-restored');
      expect(
        await File(p.join(documents.path, memoAsset.relativePath))
            .readAsString(),
        'memo-restored',
      );
      expect(
        File(
          p.join(documents.path, 'managed_media/v1/shoot_memo/global/new.jpg'),
        ).existsSync(),
        isFalse,
      );
    });

    test('memo save commits even when obsolete asset cleanup fails', () async {
      final initial = _repository(documents);
      final oldAsset = _asset(
        id: 'memo-old',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        extension: 'jpg',
      );
      final retainedAsset = _asset(
        id: 'memo-retained',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        extension: 'jpg',
      );
      await initial.saveManagedMediaAsset(oldAsset);
      await initial.saveManagedMediaAsset(retainedAsset);
      await _writeAsset(documents, oldAsset, 'old');
      await _writeAsset(documents, retainedAsset, 'retained');
      await initial.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'old-block',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: oldAsset.id,
          ),
        ),
      ]));

      final failing = _repository(
        documents,
        beforeManagedMediaDeletion: (asset) async {
          if (asset.id == oldAsset.id) throw StateError('cleanup failed');
        },
      );
      await failing.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'retained-block',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: retainedAsset.id,
          ),
        ),
      ]));

      final persisted = await failing.getShootMemo();
      expect(persisted.blocks.single.imageSource?.sourceId, retainedAsset.id);
      expect(
        (await failing.getManagedMediaAssets()).map((asset) => asset.id),
        containsAll(<String>[oldAsset.id, retainedAsset.id]),
      );
      final intentKey = 'memo_asset_cleanup_intent:${oldAsset.id}';
      expect(
        Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences)
            .containsKey(intentKey),
        isTrue,
      );

      final recovered = _repository(documents);
      await recovered.reconcilePendingPhotoDeletionIntents(
        photoExists: (_) => false,
      );
      expect(
        (await recovered.getManagedMediaAssets()).map((asset) => asset.id),
        isNot(contains(oldAsset.id)),
      );
      expect(
        (await recovered.getManagedMediaAssets()).map((asset) => asset.id),
        contains(retainedAsset.id),
      );
      expect(
          (await recovered.getShootMemo()).blocks.single.imageSource?.sourceId,
          retainedAsset.id);
      expect(
        Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences)
            .containsKey(intentKey),
        isFalse,
      );
    });

    test('later memo save keeps an asset reused before old cleanup', () async {
      final initial = _repository(documents);
      final asset = _asset(
        id: 'memo-race',
        owner: ManagedMediaOwner.shootMemo,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        extension: 'jpg',
      );
      await initial.saveManagedMediaAsset(asset);
      await _writeAsset(documents, asset, 'must survive');
      await initial.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'initial-block',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: asset.id,
          ),
        ),
      ]));

      final cleanupWaiting = Completer<void>();
      final releaseCleanup = Completer<void>();
      final repository = _repository(
        documents,
        beforeMemoAssetCleanupRecheck: (assetId) async {
          if (assetId != asset.id) return;
          cleanupWaiting.complete();
          await releaseCleanup.future;
        },
      );
      await repository
          .saveShootMemo(ShootMemo(blocks: const <ShootMemoBlock>[]));
      await cleanupWaiting.future;

      await repository.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'reused-block',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: asset.id,
          ),
        ),
      ]));
      releaseCleanup.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(
        (await repository.getShootMemo()).blocks.single.imageSource?.sourceId,
        asset.id,
      );
      expect(
        (await repository.getManagedMediaAssets()).map((item) => item.id),
        contains(asset.id),
      );
      expect(
        await File(p.join(documents.path, asset.relativePath)).readAsString(),
        'must survive',
      );
    });

    test('memo watcher never replays a stale or duplicate concurrent save',
        () async {
      final repository = _repository(documents);
      await repository.saveShootMemo(_memoWithText('before'));
      final received = <String>[];
      final subscription = repository.watchShootMemo().listen(
            (memo) => received.add(_memoText(memo)),
          );
      await repository.saveShootMemo(_memoWithText('after'));
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      await subscription.cancel();

      expect(received, isNotEmpty);
      expect(received.last, 'after');
      expect(received.where((text) => text == 'after'), hasLength(1));
      for (var index = 1; index < received.length; index += 1) {
        expect(received[index], isNot(received[index - 1]));
      }
    });

    test(
        'production backup flush captures immediate Concept and lifecycle writes',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-immediate-backup');
      await repository.saveConcept(concept);
      await repository.preparePhotoDeletion(
        'photo-immediate-backup',
        DateTime.utc(2026, 10, 10),
      );
      // Do not manually flush C03 boxes: this is the same production path the
      // backup flow invokes immediately before it reads Hive files.
      await BackupService.flushOpenBoxesForTesting();
      final snapshot = Directory(p.join(root.path, 'immediate-snapshot'));
      await snapshot.create(recursive: true);
      await BackupPayload.copyRestorePayload(documents, snapshot);
      await Hive.close();

      final restored = Directory(p.join(root.path, 'immediate-restored'));
      await restored.create(recursive: true);
      await BackupPayload.copyRestorePayload(snapshot, restored);
      Hive.init(restored.path);
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
      final reopened = _repository(restored);
      expect((await reopened.getConcept(concept.id))?.title, concept.title);
      expect(
        Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences)
            .containsKey('photo_deletion_intent:photo-immediate-backup'),
        isTrue,
      );
    });

    test('references, tabs, to-dos, frames and canvas round trip together',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-aggregate');
      await repository.saveConcept(concept);
      await repository.saveTab(ConceptTab(
        id: 'tab-pose',
        conceptId: concept.id,
        name: 'Poses',
        order: 0,
      ));
      final reference = ConceptReference(
        id: 'reference-aggregate',
        conceptId: concept.id,
        photoId: 'photo-aggregate',
        tabId: 'tab-pose',
        order: 2,
        frame: NormalizedFrame.validated(
          cropLeft: .1,
          cropTop: .2,
          cropRight: .9,
          cropBottom: .8,
          scale: 1.4,
          offsetX: .25,
          offsetY: -.25,
        ),
        note: 'Keep the horizon quiet',
      );
      await repository.addReference(reference);
      await repository.addTodo(ConceptTodo(
        id: 'todo-aggregate',
        conceptId: concept.id,
        referenceId: reference.id,
        order: 0,
        isDone: true,
        completedAt: DateTime.utc(2026, 10, 11),
      ));
      final canvas = CanvasDocument(
        id: 'canvas-aggregate',
        conceptId: concept.id,
        tabKey: ConceptTabKey.named('tab-pose'),
        strokes: [
          CanvasStroke(
            id: 'stroke-aggregate',
            points: [CanvasPoint(1.5, 2), CanvasPoint(3, 4.5)],
          ),
        ],
      );
      await repository.saveCanvasDocument(canvas);
      await repository.saveCanvasInstance(CanvasInstance(
        id: 'instance-aggregate',
        documentId: canvas.id,
        referenceId: reference.id,
        x: 12,
        y: 24,
        scale: 1.2,
        rotation: .5,
        zIndex: 4,
      ));
      await _flushConceptBoxes();
      await Hive.close();

      Hive.init(documents.path);
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
      final reopened = _repository(documents);
      final savedReference = (await reopened.getReferences(concept.id)).single;
      expect(savedReference.tabId, 'tab-pose');
      expect(savedReference.frame.scale, 1.4);
      expect(savedReference.frame.offsetY, -.25);
      expect((await reopened.getTabs(concept.id)).single.name, 'Poses');
      expect((await reopened.getTodos(concept.id)).single.isDone, isTrue);
      final persistedCanvas = await reopened.getCanvasDocument(
        concept.id,
        ConceptTabKey.named('tab-pose'),
      );
      expect(persistedCanvas?.id, canvas.id);
      expect(persistedCanvas?.strokes.single.points.last.y, 4.5);
      expect((await reopened.getCanvasInstances(canvas.id)).single.zIndex, 4);
    });

    test('concurrent canvas strokes retain all marks in one document',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-canvas-strokes');
      await repository.saveConcept(concept);
      await Future.wait([
        repository.appendCanvasStroke(
          concept.id,
          ConceptTabKey.all,
          CanvasStroke(id: 'first', points: [CanvasPoint(1, 1)]),
          'canvas-first',
        ),
        repository.appendCanvasStroke(
          concept.id,
          ConceptTabKey.all,
          CanvasStroke(id: 'second', points: [CanvasPoint(2, 2)]),
          'canvas-second',
        ),
      ]);
      final document =
          await repository.getCanvasDocument(concept.id, ConceptTabKey.all);
      expect(document?.id, 'canvas-first');
      expect(document?.strokes.map((stroke) => stroke.id), ['first', 'second']);
    });

    test('managed asset ID must match its owned filename and cleanup is scoped',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-managed');
      await repository.saveConcept(concept);
      final asset = _asset(
        id: 'cover-managed',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      await repository.saveManagedMediaAsset(asset);
      await _writeAsset(documents, asset, 'managed');

      expect(
        () => ManagedMediaAsset(
          id: asset.id,
          owner: asset.owner,
          ownerId: asset.ownerId,
          relativePath:
              'managed_media/v1/concept_cover/${concept.id}/other.jpg',
          createdAt: asset.createdAt,
        ),
        throwsArgumentError,
      );

      await repository.deleteManagedMediaAsset(asset.id);
      expect(await repository.getManagedMediaAssets(), isEmpty);
      expect(File(p.join(documents.path, asset.relativePath)).existsSync(),
          isFalse);
    });

    test('switching managed cover to Photo cleans only the old cover asset',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-cover-photo');
      await repository.saveConcept(concept);
      final oldAsset = _asset(
        id: 'cover-old-photo',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      await repository.saveManagedMediaAsset(oldAsset);
      await _writeAsset(documents, oldAsset, 'old');
      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: oldAsset.id,
        ),
      );
      await repository.reportPhotoAvailability('photo-cover', true);

      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.photo,
          sourceId: 'photo-cover',
        ),
      );

      expect(
        (await repository.getConcept(concept.id))?.cover.source,
        ConceptCoverSource.photo,
      );
      expect((await repository.getManagedMediaAssets()), isEmpty);
      expect(File(p.join(documents.path, oldAsset.relativePath)).existsSync(),
          isFalse);
    });

    test(
        'managed cover replacement deletes superseded asset but keeps active one',
        () async {
      final repository = _repository(documents);
      final concept = _concept('concept-cover-managed');
      await repository.saveConcept(concept);
      final oldAsset = _asset(
        id: 'cover-old-managed',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      final activeAsset = _asset(
        id: 'cover-active-managed',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      await repository.saveManagedMediaAsset(oldAsset);
      await repository.saveManagedMediaAsset(activeAsset);
      await _writeAsset(documents, oldAsset, 'old');
      await _writeAsset(documents, activeAsset, 'active');
      final oldCover = ConceptCover.manual(
        source: ConceptCoverSource.managedMedia,
        sourceId: oldAsset.id,
      );
      await repository.setManualCover(concept.id, oldCover);
      // Reapplying an active cover must not treat it as superseded.
      await repository.setManualCover(concept.id, oldCover);
      expect(File(p.join(documents.path, oldAsset.relativePath)).existsSync(),
          isTrue);

      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: activeAsset.id,
        ),
      );

      expect(
        (await repository.getManagedMediaAssets()).map((asset) => asset.id),
        <String>[activeAsset.id],
      );
      expect(File(p.join(documents.path, oldAsset.relativePath)).existsSync(),
          isFalse);
      expect(
        await File(p.join(documents.path, activeAsset.relativePath))
            .readAsString(),
        'active',
      );
    });

    test('deleting a Concept never deletes its shared source Photo', () async {
      final photos = await Hive.openBox<Photo>('photos');
      final shared = Photo(
        id: 'photo-shared',
        path: p.join(documents.path, 'photos', 'shared.jpg'),
        fileName: 'shared.jpg',
        folderIds: const <String>['folder-1'],
        tagIds: const <String>[],
        dateAdded: DateTime.utc(2026, 10, 10),
        sortOrder: 1,
        mediaType: 'image',
      );
      await File(shared.path).create(recursive: true);
      await File(shared.path).writeAsString('source');
      await photos.put(shared.id, shared);

      final repository = _repository(documents);
      final concept = _concept('concept-delete');
      await repository.saveConcept(concept);
      await repository.addReference(ConceptReference(
        id: 'reference-shared',
        conceptId: concept.id,
        photoId: shared.id,
        order: 0,
      ));
      final coverAsset = _asset(
        id: 'cover-delete',
        owner: ManagedMediaOwner.conceptCover,
        ownerId: concept.id,
        extension: 'jpg',
      );
      await repository.saveManagedMediaAsset(coverAsset);
      await _writeAsset(documents, coverAsset, 'concept-owned');
      await repository.deleteConcept(concept.id);

      expect(photos.get(shared.id)?.id, shared.id);
      expect(await File(shared.path).readAsString(), 'source');
      expect(await repository.getReferences(concept.id), isEmpty);
      expect(
        File(p.join(documents.path, coverAsset.relativePath)).existsSync(),
        isFalse,
      );
    });

    test('PhotoRepository deletion marks durable Concept links orphaned',
        () async {
      final photos = await Hive.openBox<Photo>('photos');
      final photo = Photo(
        id: 'photo-orphan',
        path: '/outside/gallery.jpg',
        fileName: 'gallery.jpg',
        folderIds: const <String>[],
        tagIds: const <String>[],
        dateAdded: DateTime.utc(2026, 10, 10),
        sortOrder: 1,
        mediaType: 'image',
      );
      await photos.put(photo.id, photo);
      final concepts = _repository(documents);
      final concept = _concept('concept-orphan');
      await concepts.saveConcept(concept);
      await concepts.addReference(ConceptReference(
        id: 'reference-orphan',
        conceptId: concept.id,
        photoId: photo.id,
        order: 0,
      ));

      await PhotoRepositoryImpl(
        photos,
        photoDeletionObserver: concepts,
      ).deletePhoto(photo.id);

      expect(photos.get(photo.id), isNull);
      final persisted = (await concepts.getReferences(concept.id)).single;
      expect(persisted.isOrphaned, isTrue);
      expect(
        (await concepts.getResolvedCover(concept.id)).usesNeutralPlaceholder,
        isTrue,
      );
    });

    test('manual Photo cover resolves through lookup after restart', () async {
      final photos = await Hive.openBox<Photo>('photos');
      final photo = Photo(
        id: 'photo-manual-cover',
        path: '/outside/manual-cover.jpg',
        fileName: 'manual-cover.jpg',
        folderIds: const <String>[],
        tagIds: const <String>[],
        dateAdded: DateTime.utc(2026, 10, 10),
        sortOrder: 1,
        mediaType: 'image',
      );
      await photos.put(photo.id, photo);
      final repository = _repository(
        documents,
        photoExists: photos.containsKey,
      );
      final concept = _concept('concept-manual-photo-cover');
      await repository.saveConcept(concept);
      await repository.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.photo,
          sourceId: photo.id,
        ),
      );
      await BackupService.flushOpenBoxesForTesting();
      await Hive.close();

      Hive.init(documents.path);
      _registerLegacyPhotoAdapter();
      registerConceptHiveAdapters();
      final reopenedPhotos = await Hive.openBox<Photo>('photos');
      await openConceptHiveBoxes();
      final reopened = _repository(
        documents,
        photoExists: reopenedPhotos.containsKey,
      );

      final cover = await reopened.getResolvedCover(concept.id);
      expect(cover.source, ConceptCoverSource.photo);
      expect(cover.sourceId, photo.id);
    });

    test(
        'pending deletion intent reconciles after observer failure and restart',
        () async {
      final photos = await Hive.openBox<Photo>('photos');
      final photo = Photo(
        id: 'photo-pending',
        path: '/outside/pending.jpg',
        fileName: 'pending.jpg',
        folderIds: const <String>[],
        tagIds: const <String>[],
        dateAdded: DateTime.utc(2026, 10, 10),
        sortOrder: 1,
        mediaType: 'image',
      );
      await photos.put(photo.id, photo);
      final failingConcepts = _repository(
        documents,
        beforePhotoDeletionCompletion: (_) async {
          throw StateError('simulated observer interruption');
        },
      );
      final concept = _concept('concept-pending');
      await failingConcepts.saveConcept(concept);
      await failingConcepts.addReference(ConceptReference(
        id: 'reference-pending',
        conceptId: concept.id,
        photoId: photo.id,
        order: 0,
      ));

      // Existing PhotoRepository semantics report but do not rethrow delete
      // failures. The durable intent is what makes this recoverable.
      await PhotoRepositoryImpl(
        photos,
        photoDeletionObserver: failingConcepts,
      ).deletePhoto(photo.id);
      expect(photos.get(photo.id), isNull);
      expect(
        (await failingConcepts.getReferences(concept.id)).single.isOrphaned,
        isFalse,
      );
      await _flushConceptBoxes();
      await photos.flush();
      await Hive.close();

      Hive.init(documents.path);
      _registerLegacyPhotoAdapter();
      registerConceptHiveAdapters();
      await openConceptHiveBoxes();
      final reopenedPhotos = await Hive.openBox<Photo>('photos');
      final reopenedConcepts = _repository(documents);
      await reopenedConcepts.reconcilePendingPhotoDeletionIntents(
        photoExists: reopenedPhotos.containsKey,
      );

      final reference =
          (await reopenedConcepts.getReferences(concept.id)).single;
      expect(reference.isOrphaned, isTrue);
      expect(
        (await reopenedConcepts.getResolvedCover(concept.id))
            .usesNeutralPlaceholder,
        isTrue,
      );
      expect(
        Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences)
            .containsKey('photo_deletion_intent:${photo.id}'),
        isFalse,
      );
    });
  });
}

HiveConceptRepository _repository(
  Directory documents, {
  Future<void> Function(String photoId)? beforePhotoDeletionCompletion,
  Future<void> Function(ManagedMediaAsset asset)? beforeManagedMediaDeletion,
  Future<void> Function(String assetId)? beforeMemoAssetCleanupRecheck,
  bool Function(String photoId)? photoExists,
}) =>
    HiveConceptRepository(
      concepts: Hive.box<Concept>(ConceptHiveBoxes.concepts),
      references:
          Hive.box<ConceptReference>(ConceptHiveBoxes.conceptReferences),
      tabs: Hive.box<ConceptTab>(ConceptHiveBoxes.conceptTabs),
      todos: Hive.box<ConceptTodo>(ConceptHiveBoxes.conceptTodos),
      documents: Hive.box<CanvasDocument>(ConceptHiveBoxes.canvasDocuments),
      instances: Hive.box<CanvasInstance>(ConceptHiveBoxes.canvasInstances),
      memo: Hive.box<ShootMemo>(ConceptHiveBoxes.shootMemo),
      assets: Hive.box<ManagedMediaAsset>(ConceptHiveBoxes.managedMediaAssets),
      lifecycle: Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences),
      documentsDirectory: documents,
      beforePhotoDeletionCompletion: beforePhotoDeletionCompletion,
      beforeManagedMediaDeletion: beforeManagedMediaDeletion,
      beforeMemoAssetCleanupRecheck: beforeMemoAssetCleanupRecheck,
      photoExists: photoExists,
    );

ShootMemo _memoWithText(String text) => ShootMemo(
      blocks: <ShootMemoBlock>[
        ShootMemoBlock.paragraph(id: 'memo-$text', text: text),
      ],
    );

String _memoText(ShootMemo memo) => memo.blocks.single.text;

Concept _concept(String id) => Concept(
      id: id,
      title: 'Concept $id',
      createdAt: DateTime.utc(2026, 10, 10),
      updatedAt: DateTime.utc(2026, 10, 10),
    );

ManagedMediaAsset _asset({
  required String id,
  required ManagedMediaOwner owner,
  required String ownerId,
  required String extension,
}) {
  final ownerType = owner == ManagedMediaOwner.conceptCover
      ? ManagedMediaLayout.conceptCoverOwner
      : ManagedMediaLayout.shootMemoOwner;
  return ManagedMediaAsset(
    id: id,
    owner: owner,
    ownerId: ownerId,
    relativePath: ManagedMediaLayout.relativePath(
      ownerType: ownerType,
      ownerId: ownerId,
      assetId: id,
      extension: extension,
    ),
    createdAt: DateTime.utc(2026, 10, 10),
  );
}

Future<void> _writeAsset(
  Directory documents,
  ManagedMediaAsset asset,
  String contents,
) =>
    _write(documents, asset.relativePath, contents);

Future<void> _write(
    Directory root, String relativePath, String contents) async {
  final file = File(p.join(root.path, relativePath));
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
}

Future<void> _flushConceptBoxes() => Future.wait(<Future<void>>[
      Hive.box<Concept>(ConceptHiveBoxes.concepts).flush(),
      Hive.box<ConceptReference>(ConceptHiveBoxes.conceptReferences).flush(),
      Hive.box<ConceptTab>(ConceptHiveBoxes.conceptTabs).flush(),
      Hive.box<ConceptTodo>(ConceptHiveBoxes.conceptTodos).flush(),
      Hive.box<CanvasDocument>(ConceptHiveBoxes.canvasDocuments).flush(),
      Hive.box<CanvasInstance>(ConceptHiveBoxes.canvasInstances).flush(),
      Hive.box<ShootMemo>(ConceptHiveBoxes.shootMemo).flush(),
      Hive.box<ManagedMediaAsset>(ConceptHiveBoxes.managedMediaAssets).flush(),
      Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences).flush(),
    ]);

void _registerLegacyPhotoAdapter() {
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(PhotoAdapter());
}
