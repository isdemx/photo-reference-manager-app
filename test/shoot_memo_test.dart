import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

void main() {
  group('Concept memo templates UI', () {
    testWidgets('desktop template workspace keeps actions compact and neutral',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(
        _memoApp(child: MemoTemplatesScreen(repository: repository)),
      );
      await tester.pumpAndSettle();

      final addContent = find.byKey(const Key('add-content-template'));
      final addChecklist = find.byKey(const Key('add-checklist-template'));
      expect(tester.getSize(addContent).height, lessThanOrEqualTo(32));
      expect(tester.getSize(addChecklist).height, lessThanOrEqualTo(32));
      expect(find.text('No content templates'), findsOneWidget);
      expect(find.text('No checklist templates'), findsOneWidget);

      final addButton = tester.widget<TextButton>(addContent);
      expect(
        addButton.style?.foregroundColor?.resolve(<WidgetState>{}),
        AppThemes.darkColors.text,
      );

      await tester.tap(addContent);
      await tester.pumpAndSettle();
      expect(
          find.byKey(const Key('memo-template-editor-card')), findsOneWidget);
      final galleryAction =
          find.widgetWithText(OutlinedButton, 'Add photo from Gallery');
      expect(tester.getSize(galleryAction).height, lessThanOrEqualTo(32));
      expect(
        tester
            .widget<OutlinedButton>(galleryAction)
            .style
            ?.foregroundColor
            ?.resolve(<WidgetState>{}),
        AppThemes.darkColors.text,
      );
    });

    testWidgets(
        'content template editor is compact and exposes only two media actions',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(
        _memoApp(child: MemoTemplatesScreen(repository: repository)),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('memo-templates-compact-content')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('add-content-template')));
      await tester.pumpAndSettle();

      expect(find.text('Template name'), findsNothing);
      expect(find.byKey(const Key('memo-add-paragraph')), findsNothing);
      expect(find.byKey(const Key('memo-add-list')), findsNothing);
      expect(find.text('Add photo from Gallery'), findsOneWidget);
      expect(find.text('Import image'), findsOneWidget);

      final editor = find.descendant(
        of: find.byKey(const Key('memo-document-editor')),
        matching: find.byType(TextField),
      );
      await tester.enterText(
        editor,
        'Portrait poses\nKeep the chin slightly forward.',
      );
      await tester.pump();
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const Key('save-memo-template')),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('save-memo-template')));
      await tester.pumpAndSettle();

      final saved = (await repository.getMemoTemplates()).single;
      expect(saved.title, 'Portrait poses');
      expect(saved.body.blocks.single.text, 'Keep the chin slightly forward.');
    });

    testWidgets('checklist template CRUD refreshes the settings list in place',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(
        _memoApp(child: MemoTemplatesScreen(repository: repository)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('add-checklist-template')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.byType(TextField)),
          'Confirm wardrobe');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm wardrobe'), findsOneWidget);

      await tester.tap(find.text('Confirm wardrobe'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.byType(TextField)),
          'Confirm final wardrobe');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm wardrobe'), findsNothing);
      expect(find.text('Confirm final wardrobe'), findsOneWidget);

      final tile = find.byKey(Key(
          'checklist-template-${(await repository.getChecklistTemplates()).single.id}'));
      await tester.tap(find.descendant(
        of: tile,
        matching: find.byType(PopupMenuButton<String>),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm final wardrobe'), findsNothing);
      expect(await repository.getChecklistTemplates(), isEmpty);
    });

    testWidgets('Settings entry opens the two template libraries',
        (tester) async {
      final repository = InMemoryConceptRepository();
      await tester.pumpWidget(_memoApp(
        child: ShootMemoSettingsEntry(repository: repository),
      ));

      await tester.tap(find.byKey(const Key('settings-memo-templates')));
      await tester.pumpAndSettle();
      expect(find.text('Content templates'), findsOneWidget);
      expect(find.text('Checklist item templates'), findsOneWidget);
    });

    testWidgets(
        'template picker previews and inserts body at cursor without title',
        (tester) async {
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveMemoTemplate(MemoTemplate(
        id: 'portrait-template',
        title: 'Portrait direction',
        body: ShootMemo(blocks: [
          ShootMemoBlock.paragraph(
              id: 'source-block', text: 'Soft window light')
        ]),
        createdAt: now,
        updatedAt: now,
      ));
      await tester.pumpWidget(_memoApp(
          child: ConceptMemoEditorScreen(
              conceptId: 'concept-a', repository: repository)));
      await tester.pumpAndSettle();
      final editor = find.byKey(const Key('memo-document-editor'));
      expect(editor, findsOneWidget);
      expect(find.descendant(of: editor, matching: find.byType(TextField)),
          findsOneWidget);
      final memoField =
          find.descendant(of: editor, matching: find.byType(TextField));
      await tester.enterText(memoField, 'BeforeAfter');
      final controller = tester.widget<TextField>(memoField).controller!;
      controller.selection = const TextSelection.collapsed(offset: 6);
      await tester.tap(find.byKey(const Key('add-memo-templates')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Portrait direction'));
      await tester.pumpAndSettle();
      expect(find.text('Soft window light'), findsOneWidget);
      await tester
          .tap(find.byKey(const Key('template-select-portrait-template')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('template-picker-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-concept-memo')));
      await tester.pumpAndSettle();

      final memo = await repository.getConceptMemo('concept-a');
      expect(memo.blocks.map((block) => block.text),
          ['Before\n\nSoft window light\n\nAfter']);
      expect(memo.blocks.single.text, isNot(contains('Portrait direction')));
      expect(memo.blocks.first.id, isNot('source-block'));
    });

    testWidgets('repeated template insertion creates fresh body block IDs',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveMemoTemplate(MemoTemplate(
        id: 'image-template',
        title: 'Moodboard',
        body: ShootMemo(blocks: <ShootMemoBlock>[
          ShootMemoBlock.paragraph(id: 'paragraph-source', text: 'Warm light'),
          ShootMemoBlock.image(
              id: 'image-source',
              imageSource: MemoImageSource(
                  type: MemoImageSourceType.photo, sourceId: 'photo-a')),
        ]),
        createdAt: now,
        updatedAt: now,
      ));
      await tester.pumpWidget(_memoApp(
          child: ConceptMemoEditorScreen(
              conceptId: 'concept-a', repository: repository)));
      await tester.pumpAndSettle();

      for (var insertion = 0; insertion < 2; insertion++) {
        final addTemplates = find.byKey(const Key('add-memo-templates'));
        await tester.tap(addTemplates);
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const Key('template-select-image-template')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('template-picker-add')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('save-concept-memo')));
      await tester.pumpAndSettle();

      final blocks = (await repository.getConceptMemo('concept-a')).blocks;
      expect(blocks.map((block) => block.text).where((text) => text.isNotEmpty),
          ['Warm light', 'Warm light']);
      expect(blocks.where((block) => block.type == ShootMemoBlockType.image),
          hasLength(2));
      expect(blocks.map((block) => block.id).toSet(), hasLength(blocks.length));
      expect(blocks.map((block) => block.id),
          isNot(contains(anyOf('paragraph-source', 'image-source'))));
    });

    testWidgets('canceling an existing Concept memo draft writes nothing',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveConceptMemo(
          'concept-a',
          ShootMemo(blocks: <ShootMemoBlock>[
            ShootMemoBlock.paragraph(id: 'saved-block', text: 'Saved note'),
          ]));
      await repository.saveConceptChecklistItem(ConceptChecklistItem(
          id: 'saved-item',
          conceptId: 'concept-a',
          text: 'Existing item',
          order: 0));
      await repository.saveMemoTemplate(MemoTemplate(
          id: 'new-memo-template',
          title: 'New memo',
          body: ShootMemo(blocks: <ShootMemoBlock>[
            ShootMemoBlock.paragraph(
                id: 'new-template-block', text: 'New note'),
          ]),
          createdAt: now,
          updatedAt: now));
      await repository.saveChecklistTemplate(ChecklistTemplate(
          id: 'new-checklist-template',
          text: 'New checklist item',
          createdAt: now,
          updatedAt: now));
      final memoDraft = await repository.getConceptMemo('concept-a');
      final checklistDraft = await repository.getConceptChecklist('concept-a');

      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => ConceptMemoEditorScreen(
                  conceptId: 'concept-a',
                  repository: repository,
                  isDraft: true,
                  draftMemo: memoDraft,
                  draftChecklist: checklistDraft,
                ),
              )),
              child: const Text('Open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-memo-templates')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const Key('template-select-new-memo-template')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('template-picker-add')));
      await tester.pumpAndSettle();
      final addChecklistTemplates =
          find.byKey(const Key('add-checklist-templates'));
      await tester.scrollUntilVisible(addChecklistTemplates, 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(addChecklistTemplates);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('New checklist item')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('template-picker-add')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('new-checklist-item')));
      await tester.enterText(
          find.byKey(const Key('new-checklist-item')), 'Another item');
      await tester.tap(find.byKey(const Key('create-checklist-item')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(
          (await repository.getConceptMemo('concept-a'))
              .blocks
              .map((block) => block.text),
          ['Saved note']);
      expect(
          (await repository.getConceptChecklist('concept-a'))
              .map((item) => item.text),
          ['Existing item']);
    });

    testWidgets('reader shows local checklist progress', (tester) async {
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveConceptChecklistItem(ConceptChecklistItem(
          id: 'check-a',
          conceptId: 'concept-a',
          text: 'Confirm wardrobe',
          order: 0));
      await tester.pumpWidget(_memoApp(
          child: ShootMemoReaderCard(
              conceptId: 'concept-a', repository: repository)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('toggle-shoot-memo')));
      await tester.pumpAndSettle();
      expect(find.text('0 of 1 ready'), findsOneWidget);
      expect(find.text('Confirm wardrobe'), findsOneWidget);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect((await repository.getConceptChecklist('concept-a')).single.isDone,
          isTrue);
    });

    testWidgets('desktop reader edits and saves memo inline without a route',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveConceptMemo(
          'concept-a',
          ShootMemo(blocks: <ShootMemoBlock>[
            ShootMemoBlock.paragraph(id: 'saved', text: 'Original memo'),
          ]));
      await tester.pumpWidget(_memoApp(
        child: ShootMemoReaderCard(
          conceptId: 'concept-a',
          repository: repository,
          inlineEditing: true,
        ),
      ));
      await tester.pumpAndSettle();

      if (isMacOSDesktopPlatform) {
        expect(find.text('Original memo'), findsNWidgets(2),
            reason: 'the macOS Info memo stays open without interaction');
        expect(find.byIcon(Icons.expand_more), findsNothing);
        expect(find.byIcon(Icons.expand_less), findsNothing);
      }
      await tester.tap(find.byKey(const Key('toggle-shoot-memo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-concept-memo')));
      await tester.pumpAndSettle();

      expect(
          find.byKey(const Key('inline-concept-memo-editor')), findsOneWidget);
      expect(find.text('Shoot memo'), findsOneWidget,
          reason: 'the surrounding page remains mounted');
      final memoField = find.descendant(
        of: find.byKey(const Key('memo-document-editor')),
        matching: find.byType(TextField),
      );
      await tester.enterText(memoField, 'Updated inline');
      await tester.tap(find.byKey(const Key('save-concept-memo')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('inline-concept-memo-editor')), findsNothing);
      expect((await repository.getConceptMemo('concept-a')).blocks.single.text,
          'Updated inline');
    });

    testWidgets('canceling inline memo editor leaves saved content unchanged',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(480, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await repository.saveConceptMemo(
          'concept-a',
          ShootMemo(blocks: <ShootMemoBlock>[
            ShootMemoBlock.paragraph(id: 'saved', text: 'Keep me'),
          ]));
      await tester.pumpWidget(_memoApp(
        child: ShootMemoReaderCard(
          conceptId: 'concept-a',
          repository: repository,
          inlineEditing: true,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('toggle-shoot-memo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-concept-memo')));
      await tester.pumpAndSettle();
      final memoField = find.descendant(
        of: find.byKey(const Key('memo-document-editor')),
        matching: find.byType(TextField),
      );
      await tester.enterText(memoField, 'Discard me');
      await tester.tap(find.byKey(const Key('cancel-concept-memo')));
      await tester.pumpAndSettle();

      expect((await repository.getConceptMemo('concept-a')).blocks.single.text,
          'Keep me');
    });

    testWidgets('default reader keeps the full-screen editor route',
        (tester) async {
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await tester.pumpWidget(_memoApp(
        child: ShootMemoReaderCard(
          conceptId: 'concept-a',
          repository: repository,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('toggle-shoot-memo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit-concept-memo')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('inline-concept-memo-editor')), findsNothing);
      expect(find.byType(ConceptMemoEditorScreen), findsOneWidget);
      expect(find.byKey(const Key('save-concept-memo')), findsOneWidget);
    });

    testWidgets('new Concept checklist item can be saved to shared templates',
        (tester) async {
      final repository = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await repository.saveConcept(
          Concept(id: 'concept-a', title: 'A', createdAt: now, updatedAt: now));
      await tester.pumpWidget(_memoApp(
          child: ConceptMemoEditorScreen(
              conceptId: 'concept-a', repository: repository)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('new-checklist-item')));
      await tester.enterText(
          find.byKey(const Key('new-checklist-item')), 'Pack reflector');
      await tester.tap(find.byKey(const Key('create-checklist-item')));
      await tester.pumpAndSettle();
      final saveToTemplates =
          find.widgetWithText(CheckboxListTile, 'Save to templates');
      await tester.ensureVisible(saveToTemplates);
      await tester.tap(saveToTemplates);
      await tester.pump();
      await tester.tap(find.byKey(const Key('save-concept-memo')));
      await tester.pumpAndSettle();

      expect((await repository.getConceptChecklist('concept-a')).single.text,
          'Pack reflector');
      expect((await repository.getChecklistTemplates()).single.text,
          'Pack reflector');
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
