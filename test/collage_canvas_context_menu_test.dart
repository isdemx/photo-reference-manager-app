import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_canvas_context_menu.dart';

void main() {
  testWidgets('canvas context menu exposes Add image and invokes it',
      (tester) async {
    var addImageCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: GestureDetector(
            key: const Key('canvas'),
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (details) {
              CollageCanvasContextMenu.show(
                context: context,
                globalPosition: details.globalPosition,
                onAddImage: () => addImageCalls++,
              );
            },
          ),
        ),
      ),
    ));

    await tester.tap(
      find.byKey(const Key('canvas')),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(find.text('Add image'), findsOneWidget);
    expect(find.byType(PopupMenuItem<String>), findsOneWidget);

    await tester.tap(find.text('Add image'));
    await tester.pumpAndSettle();
    expect(addImageCalls, 1);
  });
}
