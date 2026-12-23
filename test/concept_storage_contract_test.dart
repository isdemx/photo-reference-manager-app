import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/data/adapters/concept_hive_adapters.dart';
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  group('Concept storage contract', () {
    test('reserved type IDs and box names are unique and outside legacy IDs',
        () {
      expect(ConceptHiveTypeIds.all.length, 13);
      expect(
        ConceptHiveTypeIds.all.intersection(LegacyHiveTypeIds.all),
        isEmpty,
      );
      expect(
        ConceptHiveTypeIds.all.every((typeId) => typeId >= 0 && typeId < 224),
        isTrue,
      );
      expect(
        ConceptHiveBoxes.bootstrapOrder.toSet().length,
        ConceptHiveBoxes.bootstrapOrder.length,
      );
    });

    test('managed media paths are owner-scoped and reject traversal', () {
      final coverPath = ManagedMediaLayout.relativePath(
        ownerType: ManagedMediaLayout.conceptCoverOwner,
        ownerId: 'concept-1',
        assetId: 'asset-1',
        extension: '.JPG',
      );

      expect(
        coverPath,
        'managed_media/v1/concept_cover/concept-1/asset-1.jpg',
      );
      expect(ManagedMediaLayout.isOwnedRelativePath(coverPath), isTrue);
      expect(
        ManagedMediaLayout.isOwnedRelativePath('../photos/unowned.jpg'),
        isFalse,
      );
      expect(
        () => ManagedMediaLayout.relativePath(
          ownerType: ManagedMediaLayout.conceptCoverOwner,
          ownerId: '../escape',
          assetId: 'asset-1',
          extension: 'jpg',
        ),
        throwsArgumentError,
      );
    });

    test('Concept stores its complete embedded Canvas snapshot', () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'refma-concept-canvas-storage-test-',
      );
      addTearDown(() async {
        await Hive.close();
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      });
      Hive.init(tempDirectory.path);
      _registerLegacyAdapters();
      if (!Hive.isAdapterRegistered(ConceptHiveTypeIds.concept)) {
        Hive.registerAdapter(ConceptAdapter());
      }
      final concepts = await Hive.openBox<Concept>('embedded-concepts');
      final now = DateTime.utc(2026, 10, 10);
      await concepts.put(
        'concept-1',
        Concept(
          id: 'concept-1',
          title: 'Studio',
          createdAt: now,
          updatedAt: now,
          canvasCollages: <String, Collage>{
            ConceptTabKey.all: Collage(
              id: 'concept-collage:concept-1:all',
              title: 'Studio · All',
              backgroundColorValue: 0xFF121212,
              backgroundTextureId: 'film_grain',
              backgroundTextureOpacity: .31,
              items: <CollageItem>[
                CollageItem(
                  fileName: 'pose.jpg',
                  photoId: 'photo-1',
                  offsetX: 10,
                  offsetY: 20,
                  scale: 1.4,
                  rotation: .1,
                  baseWidth: 300,
                  baseHeight: 400,
                  internalOffsetX: 2,
                  internalOffsetY: 3,
                  brightness: .1,
                  saturation: .2,
                  temp: .3,
                  hue: .4,
                  contrast: .5,
                  opacity: .8,
                  cropRectLeft: 0,
                  cropRectTop: .1,
                  cropRectRight: 1,
                  cropRectBottom: .9,
                  zIndex: 1,
                ),
              ],
              dateCreated: now,
              dateUpdated: now,
              canvasOffsetX: 40,
              canvasOffsetY: 50,
              canvasScale: 2,
            ),
          },
        ),
      );
      await concepts.flush();
      await Hive.close();

      Hive.init(tempDirectory.path);
      final reopened = await Hive.openBox<Concept>('embedded-concepts');
      final canvas = reopened.get('concept-1')!.canvasCollages['all']!;
      expect(canvas.canvasScale, 2);
      expect(canvas.backgroundTextureId, 'film_grain');
      expect(canvas.backgroundTextureOpacity, .31);
      expect(canvas.items.single.photoId, 'photo-1');
      expect(canvas.items.single.cropRectTop, .1);
    });

    test('legacy Photo, Folder, and Collage values reopen unchanged', () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'refma-concept-storage-test-',
      );
      addTearDown(() async {
        await Hive.close();
        if (await tempDirectory.exists()) {
          await tempDirectory.delete(recursive: true);
        }
      });

      Hive.init(tempDirectory.path);
      _registerLegacyAdapters();

      final photoBox = await Hive.openBox<Photo>('photos');
      final folderBox = await Hive.openBox<Folder>('folders');
      final collageBox = await Hive.openBox<Collage>('collages');
      final createdAt = DateTime.utc(2026, 10, 10);

      await photoBox.put(
        'photo-1',
        Photo(
          id: 'photo-1',
          path: '/legacy/photo.jpg',
          fileName: 'photo.jpg',
          folderIds: const <String>['folder-1'],
          tagIds: const <String>[],
          dateAdded: createdAt,
          sortOrder: 7,
          mediaType: 'image',
        ),
      );
      await folderBox.put(
        'folder-1',
        Folder(
          id: 'folder-1',
          name: 'Legacy folder',
          categoryId: 'category-1',
          photoIds: const <String>['photo-1'],
          dateCreated: createdAt,
          sortOrder: 3,
        ),
      );
      await collageBox.put(
        'collage-1',
        Collage(
          id: 'collage-1',
          title: 'Legacy collage',
          backgroundColorValue: 0xFF000000,
          items: <CollageItem>[],
          dateCreated: createdAt,
          dateUpdated: createdAt,
        ),
      );
      await Future.wait(<Future<void>>[
        photoBox.flush(),
        folderBox.flush(),
        collageBox.flush(),
      ]);
      await Hive.close();

      // C01 reserves names and IDs only. It must not migrate legacy values.
      Hive.init(tempDirectory.path);
      final reopenedPhotos = await Hive.openBox<Photo>('photos');
      final reopenedFolders = await Hive.openBox<Folder>('folders');
      final reopenedCollages = await Hive.openBox<Collage>('collages');

      expect(reopenedPhotos.get('photo-1')?.folderIds, <String>['folder-1']);
      expect(reopenedFolders.get('folder-1')?.photoIds, <String>['photo-1']);
      expect(reopenedCollages.get('collage-1')?.title, 'Legacy collage');
      expect(Hive.isBoxOpen(ConceptHiveBoxes.concepts), isFalse);
    });
  });
}

void _registerLegacyAdapters() {
  if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(FolderAdapter());
  if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(PhotoAdapter());
  if (!Hive.isAdapterRegistered(100)) Hive.registerAdapter(CollageAdapter());
  if (!Hive.isAdapterRegistered(101)) {
    Hive.registerAdapter(CollageItemAdapter());
  }
  if (!Hive.isAdapterRegistered(102)) {
    Hive.registerAdapter(CollageViewZoneEntryAdapter());
  }
  if (!Hive.isAdapterRegistered(103)) {
    Hive.registerAdapter(CollageDrawingStrokeAdapter());
  }
  if (!Hive.isAdapterRegistered(104)) {
    Hive.registerAdapter(CollageTextItemAdapter());
  }
}
