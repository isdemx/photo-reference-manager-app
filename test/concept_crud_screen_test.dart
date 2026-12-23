import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/in_memory_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/concepts_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';

void main() {
  group('Concept C04 editor', () {
    test('unavailable manual cover falls back to the first available reference',
        () async {
      final concepts = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await concepts.saveConcept(Concept(
        id: 'cover-fallback',
        title: 'Cover fallback',
        createdAt: now,
        updatedAt: now,
      ));
      await concepts.reportPhotoAvailability('missing-photo', true);
      await concepts.reportPhotoAvailability('available-photo', true);
      await concepts.addReference(ConceptReference(
        id: 'reference-1',
        conceptId: 'cover-fallback',
        photoId: 'available-photo',
        order: 0,
      ));
      await concepts.setManualCover(
        'cover-fallback',
        ConceptCover.manual(
          source: ConceptCoverSource.photo,
          sourceId: 'missing-photo',
        ),
      );
      await concepts.reportPhotoAvailability('missing-photo', false);

      final resolved = await concepts.getResolvedCover('cover-fallback');
      expect(resolved.source, ConceptCoverSource.conceptReference);
      expect(resolved.sourceId, 'reference-1');
    });

    testWidgets('creates and edits durable Concept fields', (tester) async {
      final concepts = InMemoryConceptRepository();
      final photos = _TestPhotoRepository();

      await tester.pumpWidget(_app(concepts: concepts, photos: photos));
      await tester.tap(find.byKey(const Key('create-concept')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('concept-title')), findsOneWidget);

      await tester.enterText(
          find.byKey(const Key('concept-title')), 'Quiet Motion');
      await tester.enterText(
          find.byKey(const Key('concept-brief')), 'Soft and unsettled');
      await tester.scrollUntilVisible(
        find.byKey(const Key('concept-notes')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
          find.byKey(const Key('concept-notes')), 'Keep the pace unforced.');
      await tester.scrollUntilVisible(
        find.byKey(const Key('concept-location')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
          find.byKey(const Key('concept-location')), 'Old Harbour Studio');
      await tester.tap(find.byKey(const Key('save-concept')));
      await tester.pumpAndSettle();

      final created = await concepts.getConcepts();
      expect(created, hasLength(1));
      expect(created.single.title, 'Quiet Motion');
      expect(created.single.shortBrief, 'Soft and unsettled');
      expect(created.single.shootNotes, 'Keep the pace unforced.');
      expect(created.single.location, 'Old Harbour Studio');

      await tester.enterText(
          find.byKey(const Key('concept-location')), 'Sea Point');
      await tester.tap(find.byKey(const Key('save-concept')));
      await tester.pumpAndSettle();
      expect((await concepts.getConcepts()).single.location, 'Sea Point');
    });

    testWidgets('list navigates into an existing Concept', (tester) async {
      final concepts = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      await concepts.saveConcept(Concept(
        id: 'quiet-motion',
        title: 'Quiet Motion',
        shortBrief: 'A study in stillness',
        createdAt: now,
        updatedAt: now,
      ));

      await tester
          .pumpWidget(_app(concepts: concepts, photos: _TestPhotoRepository()));
      await tester.pumpAndSettle();

      expect(find.text('Quiet Motion'), findsOneWidget);
      await tester.tap(find.byKey(const Key('concept-card-quiet-motion')));
      await tester.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('A study in stillness'), findsOneWidget);
    });

    testWidgets('long press deletes a Concept only after confirmation',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      const conceptId = 'delete-me';
      await concepts.saveConcept(Concept(
        id: conceptId,
        title: 'Delete me',
        createdAt: now,
        updatedAt: now,
      ));

      await tester
          .pumpWidget(_app(concepts: concepts, photos: _TestPhotoRepository()));
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('concept-card-delete-me'));
      await tester.longPress(card);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete-concept-dialog')), findsOneWidget);
      expect(find.textContaining('Photos in Gallery will not be deleted.'),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('cancel-delete-concept')));
      await tester.pumpAndSettle();
      expect(await concepts.getConcept(conceptId), isNotNull);
      expect(card, findsOneWidget);

      await tester.longPress(card);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-delete-concept')));
      await tester.pumpAndSettle();

      expect(await concepts.getConcept(conceptId), isNull);
      expect(card, findsNothing);
      expect(find.text('Concept deleted.'), findsOneWidget);
    });

    testWidgets('embedded create action stays above the bottom safe area',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final photos = _TestPhotoRepository();

      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<ConceptRepository>.value(value: concepts),
            RepositoryProvider<PhotoRepository>.value(value: photos),
          ],
          child: BlocProvider(
            create: (_) =>
                PhotoBloc(photoRepository: photos)..add(LoadPhotos()),
            child: const MediaQuery(
              data: MediaQueryData(
                size: Size(800, 600),
                padding: EdgeInsets.only(bottom: 34),
              ),
              child: MaterialApp(
                home: Scaffold(body: ConceptsScreen(embedded: true)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final actionBottom =
          tester.getBottomRight(find.byKey(const Key('create-concept'))).dy;
      expect(actionBottom, 550);
    });

    testWidgets('persists a selected shoot date and can clear it',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final selected = DateTime(2026, 11, 4);
      await tester.pumpWidget(_editorApp(
        concepts: concepts,
        photos: _TestPhotoRepository(),
        editor: ConceptEditorScreen(
          pickShootDate: (_, __) async => selected,
        ),
      ));
      await tester.enterText(
          find.byKey(const Key('concept-title')), 'Date check');
      await tester.scrollUntilVisible(
        find.byKey(const Key('concept-shoot-date')),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('concept-shoot-date')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save-concept')));
      await tester.pumpAndSettle();
      expect((await concepts.getConcepts()).single.shootDate, selected);

      await tester.tap(find.byTooltip('Clear date'));
      await tester.tap(find.byKey(const Key('save-concept')));
      await tester.pumpAndSettle();
      expect((await concepts.getConcepts()).single.shootDate, isNull);
    });

    testWidgets('cover picker exposes gallery and Concept sources',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final photo = _photo(id: 'gallery-photo', path: '/not/rendered.jpg');
      final photos = _TestPhotoRepository(<Photo>[photo]);
      final now = DateTime(2026, 10, 10);
      final concept = Concept(
        id: 'covers',
        title: 'Covers',
        createdAt: now,
        updatedAt: now,
      );
      await concepts.saveConcept(concept);
      await concepts.reportPhotoAvailability(photo.id, true);

      await tester.pumpWidget(_editorApp(
        concepts: concepts,
        photos: photos,
        editor: ConceptEditorScreen(concept: concept),
      ));
      await tester.tap(find.byKey(const Key('edit-concept-cover')));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Choose from Refma Gallery'), findsOneWidget);
      expect(find.text('Choose from this Concept'), findsOneWidget);

      await concepts.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.photo,
          sourceId: photo.id,
        ),
      );
      expect((await concepts.getConcept(concept.id))!.cover.source,
          ConceptCoverSource.photo);

      await concepts.addReference(ConceptReference(
        id: 'reference-cover',
        conceptId: concept.id,
        photoId: photo.id,
        order: 0,
      ));
      await concepts.setManualCover(
        concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.conceptReference,
          sourceId: 'reference-cover',
        ),
      );
      expect((await concepts.getConcept(concept.id))!.cover.source,
          ConceptCoverSource.conceptReference);
    });

    testWidgets('vanished Concept references stay visible but cannot be chosen',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      final concept = Concept(
        id: 'missing-cover',
        title: 'Missing cover',
        createdAt: now,
        updatedAt: now,
      );
      final missing = _photo(id: 'gone', path: '/does/not/exist.jpg');
      await concepts.saveConcept(concept);
      await concepts.addReference(ConceptReference(
        id: 'gone-reference',
        conceptId: concept.id,
        photoId: missing.id,
        order: 0,
      ));
      await tester.pumpWidget(_editorApp(
        concepts: concepts,
        photos: _TestPhotoRepository(<Photo>[missing]),
        editor: ConceptEditorScreen(concept: concept),
      ));
      await tester.tap(find.byKey(const Key('edit-concept-cover')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose from this Concept'));
      await tester.pumpAndSettle();
      expect(find.text('This reference is unavailable'), findsOneWidget);
      expect((await concepts.getConcept(concept.id))!.cover.mode,
          ConceptCoverMode.auto);
    });

    testWidgets('stored-in-app Concept references use the managed photo path',
        (tester) async {
      final helper = PhotoPathHelper();
      helper.setPhotosDirectoryForTesting(Directory('/dev'));
      addTearDown(() => helper.setPhotosDirectoryForTesting(null));

      final storedPhoto = _photo(
        id: 'stored-reference-photo',
        path: '/stale/source/path.jpg',
      )
        ..fileName = 'null'
        ..isStoredInApp = true;
      final reference = ConceptReference(
        id: 'stored-reference',
        conceptId: 'stored-reference-cover',
        photoId: storedPhoto.id,
        order: 0,
      );
      var selected = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ConceptReferenceCoverChoice(
            reference: reference,
            photo: storedPhoto,
            onSelected: () => selected = true,
          ),
        ),
      ));
      expect(find.text('This reference is unavailable'), findsNothing);
      await tester.tap(find.text('null'));
      expect(selected, isTrue);
    });

    testWidgets('unavailable stored Gallery cover photos cannot be selected',
        (tester) async {
      final helper = PhotoPathHelper();
      helper.setPhotosDirectoryForTesting(Directory('/dev'));
      addTearDown(() => helper.setPhotosDirectoryForTesting(null));
      final photo = _photo(id: 'missing-stored-gallery', path: '/stale.jpg')
        ..fileName = 'does-not-exist.jpg'
        ..isStoredInApp = true;
      var selected = false;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: GalleryCoverChoice(
            photo: photo,
            onSelected: () => selected = true,
          ),
        ),
      ));
      expect(find.text('This photo is unavailable'), findsOneWidget);
      await tester.tap(find.text('does-not-exist.jpg'));
      expect(selected, isFalse);
    });

    testWidgets('phone-import failure is contained and does not mutate cover',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      final now = DateTime(2026, 10, 10);
      final concept = Concept(
        id: 'phone-cover',
        title: 'Phone cover',
        createdAt: now,
        updatedAt: now,
      );
      await concepts.saveConcept(concept);
      await tester.pumpWidget(_editorApp(
        concepts: concepts,
        photos: _TestPhotoRepository(),
        editor: ConceptEditorScreen(
          concept: concept,
          pickCoverFile: () async => '/not/a/file.jpg',
          importCoverFile: ({
            required conceptId,
            required sourcePath,
            required repository,
          }) async =>
              throw StateError('picker import failed'),
        ),
      ));
      await tester.tap(find.byKey(const Key('edit-concept-cover')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('cover-picker-options')),
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import from phone').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('Could not update the cover image.'), findsOneWidget);
      expect((await concepts.getConcept(concept.id))!.cover.mode,
          ConceptCoverMode.auto);
    });

    testWidgets('back from an unsaved Concept does not create one',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      await tester.pumpWidget(_app(
        concepts: concepts,
        photos: _TestPhotoRepository(),
      ));
      await tester.tap(find.byKey(const Key('create-concept')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('concept-title')), 'Never saved');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await concepts.getConcepts(), isEmpty);
    });

    testWidgets('dependency changes do not reinitialize Concept repositories',
        (tester) async {
      final concepts = InMemoryConceptRepository();
      await tester.pumpWidget(_DependencyChangingConceptHost(
        concepts: concepts,
        photos: _TestPhotoRepository(),
      ));
      await tester.tap(find.byKey(const Key('concept-test-theme-change')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('create-concept')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('concept-title')), 'Stable');
      await tester.tap(find.byKey(const Key('save-concept')));
      await tester.pumpAndSettle();
      expect((await concepts.getConcepts()).single.title, 'Stable');
    });

    testWidgets('macOS top bar exposes the optional Concepts entry',
        (tester) async {
      var opened = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: MacosTopBar(
            onToggleSidebar: () {},
            onOpenNewWindow: () {},
            onBack: () {},
            onForward: () {},
            canGoBack: false,
            canGoForward: false,
            onUpload: () {},
            onAllPhotos: () {},
            onCollages: () {},
            onConcepts: () => opened = true,
            onTags: () {},
            onSettings: () {},
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('macos-concepts-action')));
      expect(opened, isTrue);
    });
  });
}

Widget _app({
  required ConceptRepository concepts,
  required PhotoRepository photos,
}) {
  return MultiRepositoryProvider(
    providers: [
      RepositoryProvider<ConceptRepository>.value(value: concepts),
      RepositoryProvider<PhotoRepository>.value(value: photos),
    ],
    child: BlocProvider(
      create: (_) => PhotoBloc(photoRepository: photos)..add(LoadPhotos()),
      child: const MaterialApp(home: ConceptsScreen()),
    ),
  );
}

Widget _editorApp({
  required ConceptRepository concepts,
  required PhotoRepository photos,
  required Widget editor,
}) {
  return MultiRepositoryProvider(
    providers: [
      RepositoryProvider<ConceptRepository>.value(value: concepts),
      RepositoryProvider<PhotoRepository>.value(value: photos),
    ],
    child: BlocProvider(
      create: (_) => PhotoBloc(photoRepository: photos)..add(LoadPhotos()),
      child: MediaQuery(
        data: const MediaQueryData(size: Size(800, 600)),
        child: MaterialApp(home: editor),
      ),
    ),
  );
}

Photo _photo({required String id, required String path}) => Photo(
      id: id,
      path: path,
      fileName: '$id.jpg',
      folderIds: <String>[],
      tagIds: <String>[],
      dateAdded: DateTime(2026, 10, 10),
      sortOrder: 0,
      mediaType: 'image',
    );

class _DependencyChangingConceptHost extends StatefulWidget {
  const _DependencyChangingConceptHost({
    required this.concepts,
    required this.photos,
  });

  final ConceptRepository concepts;
  final PhotoRepository photos;

  @override
  State<_DependencyChangingConceptHost> createState() =>
      _DependencyChangingConceptHostState();
}

class _DependencyChangingConceptHostState
    extends State<_DependencyChangingConceptHost> {
  bool _dark = false;

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider<ConceptRepository>.value(value: widget.concepts),
        RepositoryProvider<PhotoRepository>.value(value: widget.photos),
      ],
      child: BlocProvider(
        create: (_) =>
            PhotoBloc(photoRepository: widget.photos)..add(LoadPhotos()),
        child: MaterialApp(
          theme:
              ThemeData(brightness: _dark ? Brightness.dark : Brightness.light),
          home: Stack(
            children: [
              const ConceptsScreen(),
              Positioned(
                top: 8,
                right: 8,
                child: IconButton(
                  key: const Key('concept-test-theme-change'),
                  icon: const Icon(Icons.brightness_4),
                  onPressed: () => setState(() => _dark = !_dark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TestPhotoRepository implements PhotoRepository {
  _TestPhotoRepository([Iterable<Photo> photos = const <Photo>[]])
      : _photos = List<Photo>.of(photos);

  final List<Photo> _photos;

  @override
  Future<void> addPhoto(Photo photo) async => _photos.add(photo);

  @override
  Future<void> clearTemporaryFiles() async {}

  @override
  Future<void> deletePhoto(String id) async {
    _photos.removeWhere((photo) => photo.id == id);
  }

  @override
  Future<List<Photo>> getPhotos() async => List<Photo>.of(_photos);

  @override
  Future<void> updatePhoto(Photo photo) async {
    final index = _photos.indexWhere((candidate) => candidate.id == photo.id);
    if (index >= 0) _photos[index] = photo;
  }

  @override
  Future<void> updatePhotosAtomically(List<Photo> photos) async {
    final replacements = {for (final photo in photos) photo.id: photo};
    for (var index = 0; index < _photos.length; index++) {
      _photos[index] = replacements[_photos[index].id] ?? _photos[index];
    }
  }
}
