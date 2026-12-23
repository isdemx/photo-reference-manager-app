import 'dart:io';
import 'dart:typed_data';

import 'package:extended_image/extended_image.dart'
    show ExtendedFileImageProvider;
import 'package:flutter/painting.dart';

/// Replaces an image file and invalidates every in-memory provider used by the
/// viewer and editor. ExtendedImage keeps its own raw-byte cache in addition to
/// Flutter's decoded image cache, so evicting only [FileImage] can make a saved
/// edit appear to revert when the editor is opened again.
Future<void> overwritePhotoFile({
  required String path,
  required Uint8List bytes,
}) async {
  final file = File(path);
  await file.writeAsBytes(bytes, flush: true);

  await Future.wait<bool>([
    FileImage(file).evict(),
    ExtendedFileImageProvider(file, cacheRawData: true).evict(),
  ]);
}
