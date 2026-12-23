import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/category.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/category_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/folder_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/category_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/folder_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_to_destination_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Concept target uses the explicit tab, never last active tab', () async {
    final concepts = InMemoryConceptRepository();
    final concept = _concept(lastActiveTabKey: ConceptTabKey.named('active'));
    await concepts.saveConcept(concept);
    await concepts.saveTab(ConceptTab(
      id: 'active',
      conceptId: concept.id,
      name: 'Active view',
      order: 0,
    ));
    await concepts.saveTab(ConceptTab(
      id: 'lighting',
      conceptId: concept.id,
      name: 'Lighting',
      order: 1,
    ));
    final committer = AddToDestinationCommitter(
      photoRepository: _PhotoRepository(),
      conceptRepository: concepts,
      idFactory: _ids(),
    );

    await committer.addToConcept(
      photos: [_photo('one')],
      conceptId: concept.id,
      tabId: 'lighting',
    );

    expect((await concepts.getReferences(concept.id)).single.tabId, 'lighting');
  });

  test('Concept add is idempotent for a batch and preserves existing tab',
      () async {
    final concepts = InMemoryConceptRepository();
    final concept = _concept();
    await concepts.saveConcept(concept);
    await concepts.saveTab(ConceptTab(
      id: 'existing-tab',
      conceptId: concept.id,
      name: 'Existing',
      order: 0,
    ));
    await concepts.addReference(ConceptReference(
      id: 'already-there',
      conceptId: concept.id,
      photoId: 'one',
      tabId: 'existing-tab',
      order: 0,
    ));
    final committer = AddToDestinationCommitter(
      photoRepository: _PhotoRepository(),
      conceptRepository: concepts,
      idFactory: _ids(),
    );

    final result = await committer.addToConcept(
      photos: [_photo('one'), _photo('two'), _photo('three')],
      conceptId: concept.id,
      tabId: null,
    );

    final references = await concepts.getReferences(concept.id);
    expect(result.addedReferences, 2);
    expect(result.duplicateReferences, 1);
    expect(references, hasLength(3));
    expect(
        references.singleWhere((reference) => reference.photoId == 'one').tabId,
        'existing-tab');
    expect(
        references
            .where((reference) => reference.photoId != 'one')
            .every((reference) => reference.tabId == null),
        isTrue);
  });

  test(
      'Folder batch is idempotent and writes copies rather than draft mutation',
      () async {
    final photos = [
      _photo('one', folders: ['old']),
      _photo('two')
    ];
    final photoRepository = _PhotoRepository(photos);
    final committer = AddToDestinationCommitter(
      photoRepository: photoRepository,
      conceptRepository: InMemoryConceptRepository(),
      idFactory: _ids(),
    );

    final result = await committer.addToFolders(
      photos: photos,
      destinationFolderIds: {'target'},
      knownFolderIds: {'target'},
    );

    expect(result.changed, isTrue);
    expect(photos[0].folderIds, ['old']);
    expect(photos[1].folderIds, isEmpty);
    expect(photoRepository.byId['one']!.folderIds, ['old', 'target']);
    expect(photoRepository.byId['two']!.folderIds, ['target']);
  });

  testWidgets('Cancel leaves folder membership untouched after draft toggles',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final photo = _photo('one');
    final photoRepository = _PhotoRepository([photo]);
    final folderRepository = _FolderRepository([
      Folder(
        id: 'target',
        name: 'Target',
        categoryId: 'category',
        photoIds: const [],
        dateCreated: DateTime(2026),
        sortOrder: 0,
      ),
    ]);
    final folders = FolderBloc(folderRepository: folderRepository)
      ..add(LoadFolders());
    final categories = CategoryBloc(
      categoryRepository: _CategoryRepository([
        Category(
          id: 'category',
          name: 'People',
          folderIds: const ['target'],
          sortOrder: 0,
        ),
      ]),
    )..add(LoadCategories());
    final photoBloc = PhotoBloc(photoRepository: photoRepository);
    final concepts = InMemoryConceptRepository();
    await tester.pumpWidget(MaterialApp(
      home: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ConceptRepository>.value(value: concepts)
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<FolderBloc>.value(value: folders),
            BlocProvider<CategoryBloc>.value(value: categories),
            BlocProvider<PhotoBloc>.value(value: photoBloc),
          ],
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAddToDestinationDialog(context, [photo]),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Folders'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-to-new-folder')), findsOneWidget);
    expect(find.byKey(const Key('add-to-folder-view-mode')), findsOneWidget);
    expect(find.byKey(const Key('add-to-folder-sort')), findsOneWidget);
    await tester.tap(find.byKey(const Key('add-to-folder-view-mode')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-to-category-category')), findsOneWidget);
    await tester.tap(find.byKey(const Key('add-to-category-category')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-to-folder-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(photo.folderIds, isEmpty);
    expect(photoRepository.updateCalls, 0);
  });

  testWidgets('New Concept creates a title-only concept with selected photos',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final photos = [_photo('one'), _photo('two')];
    final concepts = InMemoryConceptRepository();
    final folderBloc = FolderBloc(folderRepository: _FolderRepository([]))
      ..add(LoadFolders());
    final photoBloc = PhotoBloc(photoRepository: _PhotoRepository(photos));
    await tester.pumpWidget(_dialogHarness(
      concepts: concepts,
      folderBloc: folderBloc,
      photoBloc: photoBloc,
      photos: photos,
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-to-new-concept')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-concept-title')),
      'Night portraits',
    );
    await tester.tap(find.byKey(const Key('confirm-new-concept')));
    await tester.pumpAndSettle();

    final created = (await concepts.getConcepts()).single;
    expect(created.title, 'Night portraits');
    expect(created.shortBrief, isEmpty);
    expect(created.shootNotes, isEmpty);
    expect(
      (await concepts.getReferences(created.id))
          .map((reference) => reference.photoId),
      containsAll(<String>['one', 'two']),
    );
  });

  test('transactional stores leave no partial destination updates on failure',
      () async {
    final photos = [_photo('one'), _photo('two')];
    final failingPhotos = _PhotoRepository(photos, true);
    final folders = AddToDestinationCommitter(
      photoRepository: failingPhotos,
      conceptRepository: InMemoryConceptRepository(),
      idFactory: _ids(),
    );
    await expectLater(
      folders.addToFolders(
        photos: photos,
        destinationFolderIds: {'target'},
        knownFolderIds: {'target'},
      ),
      throwsStateError,
    );
    expect(failingPhotos.byId.values.every((photo) => photo.folderIds.isEmpty),
        isTrue);

    final concepts = _FailingConceptRepository();
    final concept = _concept();
    await concepts.saveConcept(concept);
    final conceptCommitter = AddToDestinationCommitter(
      photoRepository: _PhotoRepository(),
      conceptRepository: concepts,
      idFactory: _ids(),
    );
    await expectLater(
      conceptCommitter.addToConcept(
        photos: photos,
        conceptId: concept.id,
        tabId: null,
      ),
      throwsStateError,
    );
    expect(await concepts.getReferences(concept.id), isEmpty);
  });

  testWidgets(
      'Concept destination is searchable, ordered, and commits batch to its explicit tab',
      (tester) async {
    final photos = [_photo('one'), _photo('two')];
    final photoRepository = _PhotoRepository(photos);
    final concepts = InMemoryConceptRepository();
    final target = _concept(
      id: 'alpha',
      title: 'Alpha',
      lastActiveTabKey: ConceptTabKey.named('other'),
    );
    await concepts.saveConcept(target);
    await concepts.saveConcept(_concept(id: 'zebra', title: 'Zebra'));
    await concepts.saveTab(ConceptTab(
      id: 'other',
      conceptId: target.id,
      name: 'Other',
      order: 0,
    ));
    await concepts.saveTab(ConceptTab(
      id: 'lighting',
      conceptId: target.id,
      name: 'Lighting',
      order: 1,
    ));
    final folderBloc = FolderBloc(folderRepository: _FolderRepository([]))
      ..add(LoadFolders());
    final photoBloc = PhotoBloc(photoRepository: photoRepository);
    await tester.pumpWidget(_dialogHarness(
      concepts: concepts,
      folderBloc: folderBloc,
      photoBloc: photoBloc,
      photos: photos,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Alpha')).dy,
        lessThan(tester.getTopLeft(find.text('Zebra')).dy));
    await tester.enterText(find.byKey(const Key('add-to-search')), 'Alpha');
    await tester.pumpAndSettle();
    expect(find.text('Zebra'), findsNothing);
    await tester.tap(find.byKey(const Key('add-to-concept-alpha')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-to-concept-tab')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lighting').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final references = await concepts.getReferences(target.id);
    expect(references, hasLength(2));
    expect(
        references.every((reference) => reference.tabId == 'lighting'), isTrue);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-to-concept-zebra')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await concepts.getReferences('zebra'), isEmpty);
  });
}

Concept _concept({
  String id = 'concept',
  String title = 'Concept',
  String lastActiveTabKey = ConceptTabKey.all,
}) =>
    Concept(
      id: id,
      title: title,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      lastActiveTabKey: lastActiveTabKey,
    );

Photo _photo(String id, {List<String> folders = const []}) => Photo(
      id: id,
      path: '/$id.jpg',
      fileName: '$id.jpg',
      folderIds: List<String>.from(folders),
      tagIds: const [],
      dateAdded: DateTime(2026),
      sortOrder: 0,
      mediaType: 'image',
    );

String Function() _ids() {
  var current = 0;
  return () => 'generated-${current++}';
}

class _PhotoRepository implements PhotoRepository {
  _PhotoRepository([Iterable<Photo> photos = const [], this.failBatch = false])
      : byId = {for (final photo in photos) photo.id: photo};

  final Map<String, Photo> byId;
  int updateCalls = 0;
  final bool failBatch;

  @override
  Future<void> addPhoto(Photo photo) async => byId[photo.id] = photo;

  @override
  Future<void> clearTemporaryFiles() async {}

  @override
  Future<void> deletePhoto(String id) async => byId.remove(id);

  @override
  Future<List<Photo>> getPhotos() async => byId.values.toList();

  @override
  Future<void> updatePhoto(Photo photo) async {
    updateCalls += 1;
    byId[photo.id] = photo;
  }

  @override
  Future<void> updatePhotosAtomically(List<Photo> photos) async {
    if (failBatch) throw StateError('transaction rejected');
    final next = Map<String, Photo>.from(byId);
    for (final photo in photos) {
      next[photo.id] = photo;
    }
    updateCalls += photos.length;
    byId
      ..clear()
      ..addAll(next);
  }
}

class _FailingConceptRepository extends InMemoryConceptRepository {
  @override
  Future<List<ConceptReference>> addReferencesAtomically(
    List<ConceptReference> references,
  ) async =>
      throw StateError('transaction rejected');
}

Widget _dialogHarness({
  required ConceptRepository concepts,
  required FolderBloc folderBloc,
  required PhotoBloc photoBloc,
  required List<Photo> photos,
}) =>
    MaterialApp(
      home: MultiRepositoryProvider(
        providers: [
          RepositoryProvider<ConceptRepository>.value(value: concepts)
        ],
        child: MultiBlocProvider(
          providers: [
            BlocProvider<FolderBloc>.value(value: folderBloc),
            BlocProvider(
              create: (_) => CategoryBloc(
                categoryRepository: _CategoryRepository(const []),
              )..add(LoadCategories()),
            ),
            BlocProvider<PhotoBloc>.value(value: photoBloc),
          ],
          child: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showAddToDestinationDialog(context, photos),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

class _FolderRepository implements FolderRepository {
  _FolderRepository(this.folders);
  final List<Folder> folders;

  @override
  Future<void> addFolder(Folder folder) async => folders.add(folder);

  @override
  Future<void> deleteFolder(String id) async =>
      folders.removeWhere((folder) => folder.id == id);

  @override
  Future<List<Folder>> getFolders() async => List<Folder>.from(folders);

  @override
  Future<void> updateFolder(Folder folder) async {}
}

class _CategoryRepository implements CategoryRepository {
  _CategoryRepository(this.categories);

  final List<Category> categories;

  @override
  Future<void> addCategory(Category category) async => categories.add(category);

  @override
  Future<void> deleteCategory(String id) async =>
      categories.removeWhere((category) => category.id == id);

  @override
  Future<List<Category>> getCategories() async =>
      List<Category>.from(categories);

  @override
  Future<void> updateCategory(Category category) async {}
}
