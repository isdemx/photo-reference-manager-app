import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_gallery_context_menu.dart';

void main() {
  test('context destinations include system and ordered named tabs', () {
    final destinations = ConceptGalleryContextMenu.destinations(<ConceptTab>[
      ConceptTab(id: 'last', conceptId: 'concept', name: 'Last', order: 3),
      ConceptTab(id: 'first', conceptId: 'concept', name: 'First', order: 0),
    ]);

    expect(
      destinations.map((destination) => destination.key),
      <String>[
        ConceptTabKey.all,
        ConceptTabKey.todo,
        ConceptTabKey.named('first'),
        ConceptTabKey.named('last'),
      ],
    );
    expect(
      destinations.map((destination) => destination.label),
      <String>['All', 'Shot list', 'First', 'Last'],
    );
  });

  testWidgets('empty gallery menu contains only Add photos and invokes it',
      (tester) async {
    var addPhotosCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: GestureDetector(
            key: const Key('whitespace'),
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (details) {
              ConceptGalleryContextMenu.showEmptyGalleryMenu(
                context: context,
                globalPosition: details.globalPosition,
                onAddPhotos: () => addPhotosCalls++,
              );
            },
          ),
        ),
      ),
    ));

    await tester.tap(
      find.byKey(const Key('whitespace')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Add photos'), findsOneWidget);
    expect(find.byType(PopupMenuItem<String>), findsOneWidget);

    await tester.tap(find.text('Add photos'));
    await tester.pumpAndSettle();
    expect(addPhotosCalls, 1);
  });
}
