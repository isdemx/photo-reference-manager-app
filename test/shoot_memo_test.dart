import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  group('Shoot memo C05', () {
    testWidgets('two open Concept readers refresh from one shared editor',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(_memoApp(
        child: Row(
          children: [
            Expanded(child: ShootMemoReaderCard(repository: repository)),
            Expanded(child: ShootMemoReaderCard(repository: repository)),
          ],
        ),
      ));

      await repository.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.paragraph(id: 'seed', text: 'Shared direction'),
      ]));
      await tester.pump();
      expect(find.text('Shared direction'), findsNWidgets(2));

      await tester.tap(find.byKey(const Key('toggle-shoot-memo')).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-shoot-memo')));
      await tester.pumpAndSettle();
      expect(find.text('Shoot memo'), findsOneWidget);

      await tester.tap(find.byKey(const Key('memo-add-paragraph')));
      await tester.pump();
      await tester.enterText(
          find.byType(TextField).at(1), 'Keep the pace quiet');
      await tester.tap(find.byKey(const Key('memo-add-list')));
      await tester.pump();
      await tester.enterText(find.byType(TextField).at(2), 'Check the hands');
      await tester.tap(find.byKey(const Key('save-shoot-memo')));
      await tester.pumpAndSettle();

      final memo = await repository.getShootMemo();
      expect(
        memo.blocks.map((block) => block.type),
        containsAllInOrder(<ShootMemoBlockType>[
          ShootMemoBlockType.paragraph,
          ShootMemoBlockType.list,
        ]),
      );
    });

    testWidgets('Settings entry opens the same memo editor', (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(_memoApp(
        child: ShootMemoSettingsEntry(repository: repository),
      ));

      await tester.tap(find.byKey(const Key('settings-shoot-memo')));
      await tester.pumpAndSettle();
      expect(find.text('Shoot memo'), findsOneWidget);
      expect(find.byKey(const Key('memo-add-paragraph')), findsOneWidget);
    });

    test('memo-only assets are removed when no saved block owns them',
        () async {
      final repository = InMemoryConceptRepository();
      final asset = _memoAsset('memo-image');
      await repository.saveManagedMediaAsset(asset);
      await repository.saveShootMemo(ShootMemo(blocks: <ShootMemoBlock>[
        ShootMemoBlock.image(
          id: 'image-block',
          imageSource: MemoImageSource(
            type: MemoImageSourceType.managedMedia,
            sourceId: asset.id,
          ),
        ),
      ]));
      await repository
          .saveShootMemo(ShootMemo(blocks: const <ShootMemoBlock>[]));

      expect(await repository.getManagedMediaAssets(), isEmpty);
    });

    testWidgets('failed phone import leaves the global memo unchanged',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(_memoApp(
        child: ShootMemoEditorScreen(
          repository: repository,
          pickMemoFile: () async => '/missing/image.jpg',
          importMemoFile: ({
            required sourcePath,
            required repository,
          }) async =>
              throw StateError('import failed'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('memo-import-phone-image')));
      await tester.pumpAndSettle();

      expect(find.text('Could not import this image.'), findsOneWidget);
      expect((await repository.getShootMemo()).blocks, isEmpty);
      expect(await repository.getManagedMediaAssets(), isEmpty);
    });

    testWidgets('cancelling an editor removes an unsaved memo-only import',
        (tester) async {
      final repository = InMemoryConceptRepository();
      final asset = _memoAsset('pending-image');
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                key: const Key('open-memo-editor'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => ShootMemoEditorScreen(
                      repository: repository,
                      pickMemoFile: () async => '/picked/image.jpg',
                      importMemoFile: ({
                        required sourcePath,
                        required repository,
                      }) async {
                        await repository.saveManagedMediaAsset(asset);
                        return asset;
                      },
                    ),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('open-memo-editor')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('memo-import-phone-image')));
      await tester.pumpAndSettle();
      expect(await repository.getManagedMediaAssets(), hasLength(1));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await repository.getManagedMediaAssets(), isEmpty);
      expect((await repository.getShootMemo()).blocks, isEmpty);
    });

    testWidgets('removing a pending imported block before save leaves no asset',
        (tester) async {
      final repository = InMemoryConceptRepository();
      final asset = _memoAsset('removed-before-save');
      await tester.pumpWidget(_memoApp(
        child: ShootMemoEditorScreen(
          repository: repository,
          pickMemoFile: () async => '/picked/image.jpg',
          importMemoFile: ({
            required sourcePath,
            required repository,
          }) async {
            await repository.saveManagedMediaAsset(asset);
            return asset;
          },
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('memo-import-phone-image')));
      await tester.pumpAndSettle();
      expect(await repository.getManagedMediaAssets(), hasLength(1));

      await tester.tap(find.byTooltip('Remove block'));
      await tester.pumpAndSettle();
      expect(await repository.getManagedMediaAssets(), isEmpty);
      await tester.tap(find.byKey(const Key('save-shoot-memo')));
      await tester.pumpAndSettle();
      expect((await repository.getShootMemo()).blocks, isEmpty);
    });

    test('copy failure removes a partial memo-only file and record', () async {
      final root = await Directory.systemTemp.createTemp('refma-memo-import-');
      addTearDown(() => root.delete(recursive: true));
      final source = File('${root.path}/source.jpg');
      await source.writeAsBytes(<int>[1, 2, 3]);
      final repository = InMemoryConceptRepository();

      await expectLater(
        ShootMemoMediaImporter.importFile(
          sourcePath: source.path,
          repository: repository,
          documentsDirectory: root,
          copyFile: (source, target) async {
            await target.writeAsBytes(<int>[9]);
            throw FileSystemException('simulated copy failure', target.path);
          },
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await repository.getManagedMediaAssets(), isEmpty);
      final managed = Directory('${root.path}/managed_media');
      expect(
        (await managed.list(recursive: true).toList()).whereType<File>(),
        isEmpty,
      );
    });

    test('partial-target cleanup failure preserves the original copy error',
        () async {
      final root = await Directory.systemTemp.createTemp('refma-memo-import-');
      addTearDown(() => root.delete(recursive: true));
      final source = File('${root.path}/source.jpg');
      await source.writeAsBytes(<int>[1, 2, 3]);

      await expectLater(
        ShootMemoMediaImporter.importFile(
          sourcePath: source.path,
          repository: InMemoryConceptRepository(),
          documentsDirectory: root,
          copyFile: (source, target) async {
            await target.writeAsBytes(<int>[9]);
            throw FileSystemException('original copy failure', target.path);
          },
          deleteTarget: (_) async => throw StateError('cleanup failure'),
        ),
        throwsA(
          isA<FileSystemException>().having(
            (error) => error.message,
            'message',
            'original copy failure',
          ),
        ),
      );
    });
  });
}

Widget _memoApp({required Widget child}) => MaterialApp(
      home: Scaffold(body: child),
    );

ManagedMediaAsset _memoAsset(String id) => ManagedMediaAsset(
      id: id,
      owner: ManagedMediaOwner.shootMemo,
      ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
      relativePath: ManagedMediaLayout.relativePath(
        ownerType: ManagedMediaLayout.shootMemoOwner,
        ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
        assetId: id,
        extension: 'jpg',
      ),
      createdAt: DateTime(2026, 10, 10),
    );
