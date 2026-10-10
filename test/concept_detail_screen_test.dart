import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/tag_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/tag_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_detail_screen.dart';
import 'package:photographers_reference_app/src/domain/entities/tag.dart';

void main() {
  test('deleting a named tab only unassigns its references and retains To-dos',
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

    await tester.pumpWidget(_app(repository, photos, concept));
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
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    expect(find.text('All'), findsOneWidget);
    expect(find.text('To-do'), findsOneWidget);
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

  testWidgets('shows an empty reference state', (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    await repository.saveConcept(concept);
    await tester.pumpWidget(_app(repository, const [], concept));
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
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-concept')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('editor-return-save')));
    await tester.pumpAndSettle();
    expect(find.text('Changed after edit'), findsWidgets);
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

  testWidgets('To-do hides completed entries then can show and reopen them',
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
    await tester.tap(find.text('To-do'));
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

  testWidgets(
      'reference actions assign a named tab and add To-do while All retains it',
      (tester) async {
    final repository = InMemoryConceptRepository();
    final concept = _concept();
    final photo = _photo('action-photo', path: '/dev/null');
    await repository.saveConcept(concept);
    await repository.saveTab(ConceptTab(
      id: 'poses',
      conceptId: concept.id,
      name: 'Poses',
      order: 0,
    ));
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

    await tester.tap(
        find.byKey(const Key('concept-reference-actions-action-reference')));
    await tester.pumpAndSettle();
    await tester.tap(
        find.byKey(const Key('assign-reference-action-reference-to-poses')));
    await tester.pumpAndSettle();
    expect((await repository.getReferences(concept.id)).single.tabId, 'poses');
    // Assignment is metadata only: All's source/reference still exists.
    expect(
        (await repository.getReferences(concept.id)).single.photoId, photo.id);

    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, 700));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();

    await tester.tap(
        find.byKey(const Key('concept-reference-actions-action-reference')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const Key('add-reference-to-todo-action-reference')));
    await tester.pumpAndSettle();
    expect((await repository.getTodos(concept.id)).single.referenceId,
        'action-reference');

    final restored = await repository.getConcept(concept.id);
    await tester.pumpWidget(_app(repository, [photo], restored!));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byKey(const Key('concept-detail-scroll')), const Offset(0, -700));
    await tester.pumpAndSettle();
    await tester.tap(find.text('To-do'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-reference-action-reference')),
        findsOneWidget);
  });
}

Widget _app(
  ConceptRepository concepts,
  List<Photo> photos,
  Concept concept, {
  Widget Function(Concept concept)? editorBuilder,
  Widget Function(List<Photo> photos, int initialIndex)? viewerBuilder,
  Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder,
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
            referenceImageBuilder: referenceImageBuilder,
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
