import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/edit_sidebar_components.dart';

void main() {
  test('sidebar width limits use maximum and maximum divided by 1.5', () {
    expect(editSidebarMinimumWidth(336), 224);
    expect(clampEditSidebarWidth(400, 336), 336);
    expect(clampEditSidebarWidth(100, 336), 224);
    expect(clampEditSidebarWidth(280, 336), 280);
  });

  testWidgets('drag resizes sidebar and clamps to minimum and maximum',
      (tester) async {
    final reportedWidths = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              height: 500,
              child: ResizableEditSidebar(
                maximumWidth: 336,
                onWidthChanged: reportedWidths.add,
                child: const ColoredBox(
                  key: ValueKey('sidebar-content'),
                  color: Colors.black12,
                  child: SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final widthFinder = find.byKey(const ValueKey('edit-sidebar-width'));
    final handleFinder =
        find.byKey(const ValueKey('edit-sidebar-resize-handle'));
    expect(tester.getSize(widthFinder).width, 336);

    await tester.drag(handleFinder, const Offset(140, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(widthFinder).width, 224);
    expect(reportedWidths.last, 224);

    await tester.drag(handleFinder, const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(widthFinder).width, 336);
    expect(reportedWidths.last, 336);
    expect(tester.takeException(), isNull);
  });

  testWidgets('minimum width content lays out without overflow',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              height: 500,
              child: ResizableEditSidebar(
                maximumWidth: 336,
                child: const SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      EditMediaInfo(
                        fileName:
                            'an-extremely-long-filename-with-many-details.jpg',
                        sizeLabel: '12.4 MB',
                        metadata: ['JPEG', 'Added 2026-09-26', '6000 × 4000'],
                      ),
                      Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('Controls remain within the resized panel'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(
      find.byKey(const ValueKey('edit-sidebar-resize-handle')),
      const Offset(500, 0),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byKey(const ValueKey('edit-sidebar-width'))).width,
      224,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('media info shows filename, size and only supplied metadata',
      (tester) async {
    const longName =
        'very-long-photo-name-with-a-lot-of-details-and-a-date-2026.jpg';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 210,
            child: EditMediaInfo(
              fileName: longName,
              sizeLabel: '12.4 MB',
              metadata: ['JPEG', '', 'Added 2026-09-26'],
            ),
          ),
        ),
      ),
    );

    final nameText = tester.widget<Text>(
      find.byKey(const ValueKey('edit-media-file-name')),
    );
    expect(nameText.data, longName);
    expect(nameText.overflow, TextOverflow.ellipsis);
    expect(find.byTooltip(longName), findsOneWidget);
    expect(find.text('12.4 MB'), findsOneWidget);
    expect(find.text('JPEG'), findsOneWidget);
    expect(find.text('Added 2026-09-26'), findsOneWidget);
    expect(find.text(''), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'media info keeps the mandatory name when optional fields are absent',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: EditMediaInfo(fileName: 'portrait.png'),
        ),
      ),
    );

    expect(find.text('portrait.png'), findsOneWidget);
    expect(find.byType(Wrap), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
