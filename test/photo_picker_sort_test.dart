import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_picker_widget.dart';

void main() {
  test('photo picker keeps repository order for DESC', () {
    expect(
      orderPhotoPickerItems(<int>[3, 2, 1], descending: true),
      <int>[3, 2, 1],
    );
  });

  test('photo picker reverses filtered results for ASC', () {
    expect(
      orderPhotoPickerItems(<int>[3, 2, 1], descending: false),
      <int>[1, 2, 3],
    );
  });

  test('photo picker can move almost fully beyond either viewport edge', () {
    expect(
      horizontalPhotoPickerOffsetAfterDrag(
        currentOffset: 0,
        dragDelta: 2000,
        viewportWidth: 1600,
        panelWidth: 1000,
      ),
      1282,
    );
    expect(
      horizontalPhotoPickerOffsetAfterDrag(
        currentOffset: 0,
        dragDelta: -2000,
        viewportWidth: 1600,
        panelWidth: 1000,
      ),
      -1282,
    );
  });
}
