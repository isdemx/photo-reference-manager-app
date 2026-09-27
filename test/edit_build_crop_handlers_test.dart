import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/utils/edit_build_crop_handlers.dart';

void main() {
  const initial = Rect.fromLTRB(0.2, 0.2, 0.8, 0.8);

  test('clamps top-left without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(-1000, -1000),
      true,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, 0.0);
    expect(result.top, 0.0);
    expect(result.right, initial.right);
    expect(result.bottom, initial.bottom);
  });

  test('clamps top-right without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(1000, -1000),
      false,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, initial.left);
    expect(result.top, 0.0);
    expect(result.right, 1.0);
    expect(result.bottom, initial.bottom);
  });

  test('clamps bottom-left without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(-1000, 1000),
      true,
      false,
      initial,
      100,
      100,
    );

    expect(result.left, 0.0);
    expect(result.top, initial.top);
    expect(result.right, initial.right);
    expect(result.bottom, 1.0);
  });

  test('clamps bottom-right without moving the opposite edges', () {
    final result = calcCropRect(
      const Offset(1000, 1000),
      false,
      false,
      initial,
      100,
      100,
    );

    expect(result.left, initial.left);
    expect(result.top, initial.top);
    expect(result.right, 1.0);
    expect(result.bottom, 1.0);
  });

  test('keeps a minimum crop size when a handle crosses its opposite edge', () {
    final result = calcCropRect(
      const Offset(1000, 1000),
      true,
      true,
      initial,
      100,
      100,
    );

    expect(result.left, closeTo(initial.right - 0.01, 1e-10));
    expect(result.top, closeTo(initial.bottom - 0.01, 1e-10));
    expect(result.right, initial.right);
    expect(result.bottom, initial.bottom);
  });

  test('horizontal drags only move horizontal edges for every corner', () {
    const corners = [
      (isLeft: true, isTop: true),
      (isLeft: false, isTop: true),
      (isLeft: true, isTop: false),
      (isLeft: false, isTop: false),
    ];

    for (final corner in corners) {
      final result = calcCropRect(
        const Offset(10, 0),
        corner.isLeft,
        corner.isTop,
        initial,
        100,
        100,
      );

      expect(result.top, initial.top);
      expect(result.bottom, initial.bottom);
    }
  });

  test('vertical drags only move vertical edges for every corner', () {
    const corners = [
      (isLeft: true, isTop: true),
      (isLeft: false, isTop: true),
      (isLeft: true, isTop: false),
      (isLeft: false, isTop: false),
    ];

    for (final corner in corners) {
      final result = calcCropRect(
        const Offset(0, 10),
        corner.isLeft,
        corner.isTop,
        initial,
        100,
        100,
      );

      expect(result.left, initial.left);
      expect(result.right, initial.right);
    }
  });

  test('right side handle only changes the right edge', () {
    final result = calcCropRect(
      const Offset(20, 35),
      false,
      false,
      initial,
      100,
      100,
      adjustHorizontal: true,
      adjustVertical: false,
    );

    expect(result.left, initial.left);
    expect(result.right, closeTo(1.0, 1e-10));
    expect(result.top, initial.top);
    expect(result.bottom, initial.bottom);
  });

  test('side handle hit blocks the outer photo scale gesture', () {
    const cropPixels = Rect.fromLTRB(20, 20, 80, 80);

    expect(
      isCropHandleHit(const Offset(86, 50), cropPixels, hitSlop: 10),
      isTrue,
    );
    expect(
      shouldStartPhotoScaleGesture(
        isEditing: true,
        localPosition: const Offset(86, 50),
        cropRect: cropPixels,
      ),
      isFalse,
    );
    expect(
      shouldStartPhotoScaleGesture(
        isEditing: true,
        localPosition: const Offset(50, 50),
        cropRect: cropPixels,
      ),
      isTrue,
    );
  });

  test('runtime crop overlay exposes four corners and four side handles', () {
    final item = CollagePhotoState(
      id: 'crop-test',
      photo: Photo(
        id: 'photo-test',
        path: '/tmp/photo.jpg',
        fileName: 'photo.jpg',
        folderIds: [],
        tagIds: [],
        dateAdded: DateTime(2026),
        sortOrder: 0,
        mediaType: 'image',
      ),
      offset: Offset.zero,
      scale: 1.0,
      rotation: 0.0,
      zIndex: 0,
      baseWidth: 100,
      baseHeight: 100,
      cropRect: initial,
      isEditing: true,
    );

    expect(
      buildCropHandles(item, 100, 100, (_) {}),
      hasLength(8),
    );
  });
}
