import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/services/camera/camera_capture_persistence.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
      'Refma save persists a normal Gallery photo with Concept capture metadata',
      () async {
    final temporary = await File(
      '${Directory.systemTemp.path}/refma-capture-save-test.jpg',
    ).writeAsBytes(Uint8List.fromList(<int>[0xff, 0xd8, 0xff]));
    addTearDown(() async {
      if (await temporary.exists()) await temporary.delete();
    });
    final repository = _RecordingPhotos();
    final saved =
        await RepositoryCameraCapturePersistence(repository).saveToRefma(
      CameraCaptureSaveRequest(
        still: CameraCapturedStill(path: temporary.path),
        formatLabel: '6×7',
        focalLengthMm: 85,
        referenceContext: const CameraReferenceContext(
          conceptId: 'concept-1',
          referenceId: 'reference-1',
          photoId: 'photo-1',
        ),
      ),
    );

    expect(repository.added, hasLength(1));
    expect(saved, same(repository.added.single));
    expect(saved.isStoredInApp, isTrue);
    expect(saved.mediaType, 'image');
    expect(saved.folderIds, isEmpty);
    expect(saved.captureMetadata, <String, String>{
      'captureSource': 'conceptViewfinder',
      'filmFormat': '6×7',
      'focalLengthMm': '85',
      'conceptId': 'concept-1',
      'sourceReferenceId': 'reference-1',
      'sourcePhotoId': 'photo-1',
    });
  });

  test('Refma save rejects a missing temporary frame before writing Gallery',
      () async {
    final repository = _RecordingPhotos();
    await expectLater(
      RepositoryCameraCapturePersistence(repository).saveToRefma(
        const CameraCaptureSaveRequest(
          still: CameraCapturedStill(path: '/definitely/missing/refma.jpg'),
          formatLabel: '135 · 3:2',
          focalLengthMm: 35,
        ),
      ),
      throwsA(isA<CameraCapturePersistenceException>().having(
        (error) => error.failure,
        'failure',
        CameraCapturePersistenceFailure.sourceUnavailable,
      )),
    );
    expect(repository.added, isEmpty);
  });

  test('native gallery exporter maps platform permission failure explicitly',
      () async {
    final temporary = await File(
      '${Directory.systemTemp.path}/refma-capture-export-test.jpg',
    ).writeAsBytes(Uint8List.fromList(<int>[0xff, 0xd8, 0xff]));
    addTearDown(() async {
      if (await temporary.exists()) await temporary.delete();
    });
    const channel = MethodChannel('refma/test-camera-export');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'permission_denied',
        message: 'Allow Refma to add images.',
      );
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    await expectLater(
      NativePhoneGalleryExporter(channel: channel)
          .exportCleanStill(temporary.path),
      throwsA(isA<PhoneGalleryExportException>().having(
        (error) => error.failure,
        'failure',
        PhoneGalleryExportFailure.permissionDenied,
      )),
    );
  });

  test('native gallery exporter maps a native out-of-space error explicitly',
      () async {
    final temporary = await File(
      '${Directory.systemTemp.path}/refma-capture-export-storage-test.jpg',
    ).writeAsBytes(Uint8List.fromList(<int>[0xff, 0xd8, 0xff]));
    addTearDown(() async {
      if (await temporary.exists()) await temporary.delete();
    });
    const channel = MethodChannel('refma/test-camera-export-storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'insufficient_storage',
        message: 'The phone gallery could not store this image.',
      );
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    await expectLater(
      NativePhoneGalleryExporter(channel: channel)
          .exportCleanStill(temporary.path),
      throwsA(isA<PhoneGalleryExportException>().having(
        (error) => error.failure,
        'failure',
        PhoneGalleryExportFailure.storage,
      )),
    );
  });
}

class _RecordingPhotos implements PhotoRepository {
  final List<Photo> added = <Photo>[];

  @override
  Future<void> addPhoto(Photo photo) async => added.add(photo);

  @override
  Future<void> clearTemporaryFiles() async {}

  @override
  Future<void> deletePhoto(String id) async {}

  @override
  Future<List<Photo>> getPhotos() async => added;

  @override
  Future<void> updatePhoto(Photo photo) async {}

  @override
  Future<void> updatePhotosAtomically(List<Photo> photos) async {}
}
