import 'dart:io';
import 'dart:typed_data';

import 'package:extended_image/extended_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photographers_reference_app/src/presentation/widgets/photo_editor_overlay.dart';
import 'package:photographers_reference_app/src/utils/photo_file_overwrite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('overwrite flushes bytes and evicts ExtendedImage raw data', () async {
    final directory = await Directory.systemTemp.createTemp('refma-overwrite-');
    addTearDown(() => directory.delete(recursive: true));

    final file = File('${directory.path}/photo.jpg');
    await file.writeAsBytes(const [1, 2, 3], flush: true);

    final extendedProvider = ExtendedFileImageProvider(
      file,
      cacheRawData: true,
    );
    rawImageDataMap[extendedProvider] = Uint8List.fromList(const [1, 2, 3]);

    final replacement = Uint8List.fromList(const [9, 8, 7, 6]);
    await overwritePhotoFile(path: file.path, bytes: replacement);

    expect(await file.readAsBytes(), replacement);
    expect(rawImageDataMap.containsKey(extendedProvider), isFalse);
  });

  test('adjusted export bytes survive overwrite and reload', () async {
    final directory = await Directory.systemTemp.createTemp('refma-edit-save-');
    addTearDown(() => directory.delete(recursive: true));

    final source = img.Image(width: 4, height: 4);
    img.fill(source, color: img.ColorRgb8(48, 48, 48));
    final sourceBytes = Uint8List.fromList(img.encodePng(source));

    final editedBytes = cropEncodeJpgIsolate({
      'bytes': sourceBytes,
      'x': 0,
      'y': 0,
      'w': 4,
      'h': 4,
      'format': 'png',
      'exposure': 1.0,
    });
    final file = File('${directory.path}/photo.png');
    await overwritePhotoFile(path: file.path, bytes: editedBytes);

    final reloaded = img.decodePng(await file.readAsBytes());
    expect(reloaded, isNotNull);
    expect(reloaded!.getPixel(0, 0).r, greaterThan(source.getPixel(0, 0).r));
  });
}
