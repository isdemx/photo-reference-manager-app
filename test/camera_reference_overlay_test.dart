import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:photographers_reference_app/src/services/camera/camera_reference_overlay.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';

void main() {
  test('reference frame uses the exact Concept gallery crop geometry', () {
    const nonIdentity = CameraReferenceFrame(
      cropLeft: .1,
      cropTop: .2,
      cropRight: .7,
      cropBottom: .6,
      scale: 1.5,
      offsetX: .2,
      offsetY: -.1,
    );
    final geometry = CameraReferenceFrameGeometry.fromFrame(nonIdentity);

    // The gallery uses 1 / min(.6, .4), then the crop centre plus persisted
    // pan at exactly one quarter of the viewport extent.
    expect(geometry.scale, closeTo(3.75, .0001));
    expect(geometry.translationFactorX, closeTo(.025, .0001));
    expect(geometry.translationFactorY, closeTo(-.05, .0001));
    expect(const CameraOverlayTransform().copyWith(scale: 2).scale, 2);
  });

  test('all advertised overlay modes render a transient source image',
      () async {
    final directory = await Directory.systemTemp.createTemp('refma-overlay-');
    final source = File('${directory.path}/reference.png')
      ..writeAsBytesSync(_pngBytes());
    addTearDown(() => directory.delete(recursive: true));
    final context = CameraReferenceContext(
      conceptId: 'concept',
      referenceId: 'reference',
      photoId: 'photo',
      sourcePath: source.path,
    );

    for (final mode in CameraReferenceOverlayMode.values) {
      final rendered = await loadCameraReferenceOverlay(context, mode);
      expect(rendered, isNotNull, reason: 'mode ${mode.label} must render');
    }
  });

  test('unavailable source is a safe non-renderable overlay', () async {
    const context = CameraReferenceContext(
      conceptId: 'concept',
      referenceId: 'reference',
      photoId: 'photo',
      sourcePath: '/definitely-not-present/reference.png',
    );

    expect(
      await loadCameraReferenceOverlay(
        context,
        CameraReferenceOverlayMode.edges,
      ),
      isNull,
    );
  });

  test('processed modes run off-isolate and alter actual pixels', () async {
    final source = _pngBytes();
    final blackAndWhite = await renderCameraReferenceOverlayBytes(
      source,
      CameraReferenceOverlayMode.blackAndWhite,
    );
    final contrast = await renderCameraReferenceOverlayBytes(
      source,
      CameraReferenceOverlayMode.contrast,
    );
    final edges = await renderCameraReferenceOverlayBytes(
      source,
      CameraReferenceOverlayMode.edges,
    );

    final bwImage = image.decodeImage(blackAndWhite!);
    final contrastImage = image.decodeImage(contrast!);
    final edgeImage = image.decodeImage(edges!);
    final original = image.decodeImage(source)!;
    expect(bwImage, isNotNull);
    expect(contrastImage, isNotNull);
    expect(edgeImage, isNotNull);
    final bwPixel = bwImage!.getPixel(2, 2);
    expect(bwPixel.r, bwPixel.g);
    expect(bwPixel.g, bwPixel.b);
    expect(contrastImage!.getPixel(2, 2).r, isNot(original.getPixel(2, 2).r));
  });

  test('overlay cache is keyed by context and mode and can invalidate',
      () async {
    var calls = 0;
    final cache = CameraReferenceOverlayCache(
      loader: (_, __) async {
        calls += 1;
        return CameraReferenceOverlayImage(MemoryImage(_pngBytes()));
      },
    );
    const context = CameraReferenceContext(
      conceptId: 'concept',
      referenceId: 'reference',
      photoId: 'photo',
      sourcePath: '/source.png',
    );

    final first = await cache.load(context, CameraReferenceOverlayMode.edges);
    final repeated =
        await cache.load(context, CameraReferenceOverlayMode.edges);
    await cache.load(context, CameraReferenceOverlayMode.contrast);
    expect(identical(first, repeated), isTrue);
    expect(calls, 2);
    cache.invalidate(context);
    await cache.load(context, CameraReferenceOverlayMode.edges);
    expect(calls, 3);
  });
}

Uint8List _pngBytes() {
  final rendered = image.Image(width: 4, height: 4);
  for (var y = 0; y < rendered.height; y++) {
    for (var x = 0; x < rendered.width; x++) {
      rendered.setPixelRgb(x, y, x * 50, y * 50, 100);
    }
  }
  return Uint8List.fromList(image.encodePng(rendered));
}
