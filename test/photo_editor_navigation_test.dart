import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_editor_overlay.dart';

void main() {
  test('maps editor arrow keys to neighboring media directions', () {
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.arrowLeft),
      EditorNavigationDirection.previous,
    );
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.arrowRight),
      EditorNavigationDirection.next,
    );
    expect(
      editorNavigationDirectionForKey(LogicalKeyboardKey.enter),
      isNull,
    );
  });
}
