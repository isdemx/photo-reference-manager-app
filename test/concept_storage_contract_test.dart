import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  group('Concept storage contract', () {
    test('reserved type IDs and box names are unique and outside legacy IDs',
        () {
      expect(ConceptHiveTypeIds.all.length, 10);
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
