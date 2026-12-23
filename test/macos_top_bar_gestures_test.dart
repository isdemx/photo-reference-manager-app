import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  testWidgets('window drag areas do not overlap interactive center actions',
      (tester) async {
    var sliderChanges = 0;
    var sliderValue = 0.5;
    const centerActionsKey = ValueKey('center-actions');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: 800,
              height: MacosTopBar.barHeight,
              child: MacosTopBar(
                onToggleSidebar: () {},
                onOpenNewWindow: () {},
                onBack: () {},
                onForward: () {},
                canGoBack: false,
                canGoForward: false,
                onUpload: () {},
                onAllPhotos: () {},
                onCollages: () {},
                onConcepts: () {},
                onTags: () {},
                onSettings: () {},
                title: 'Collages',
                centerActions: SizedBox(
                  key: centerActionsKey,
                  width: 200,
                  height: 24,
                  child: StatefulBuilder(
                    builder: (context, setState) => Slider(
                      value: sliderValue,
                      onChanged: (value) {
                        sliderChanges++;
                        setState(() => sliderValue = value);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final dragAreas = find.byType(DragToMoveArea);
    expect(dragAreas, findsNWidgets(2));
    expect(
      find.ancestor(
        of: find.byKey(centerActionsKey),
        matching: find.byType(DragToMoveArea),
      ),
      findsNothing,
    );

    final centerRect = tester.getRect(find.byKey(centerActionsKey));
    for (var index = 0; index < 2; index++) {
      final dragRect = tester.getRect(dragAreas.at(index));
      expect(dragRect.width, greaterThan(0));
      expect(dragRect.overlaps(centerRect), isFalse);
    }

    final center = centerRect.center;
    await tester.dragFrom(center, const Offset(50, 0));
    await tester.pump();
    expect(sliderChanges, greaterThan(0));
    expect(find.byKey(const Key('macos-concepts-action')), findsOneWidget);
  });
}
