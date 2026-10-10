import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:permission_handler/permission_handler.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/services/camera/camera_runtime.dart';
import 'package:uuid/uuid.dart';

/// Describes the *clean* temporary camera file being explicitly persisted.
///
/// Overlay pixels are never accepted here: the only source is the native
/// camera's [CameraCapturedStill.path]. This makes the persistence boundary a
/// useful guard against accidentally baking a reference into a saved capture.
class CameraCaptureSaveRequest {
  const CameraCaptureSaveRequest({
    required this.still,
    required this.formatLabel,
    required this.focalLengthMm,
    this.referenceContext,
  });

  final CameraCapturedStill still;
  final String formatLabel;
  final double focalLengthMm;
  final CameraReferenceContext? referenceContext;

  Map<String, String> get metadata => <String, String>{
        'captureSource': 'conceptViewfinder',
        'filmFormat': formatLabel,
        'focalLengthMm': focalLengthMm.toStringAsFixed(
          focalLengthMm == focalLengthMm.roundToDouble() ? 0 : 1,
        ),
        if (referenceContext != null) ...<String, String>{
          'conceptId': referenceContext!.conceptId,
          'sourceReferenceId': referenceContext!.referenceId,
          'sourcePhotoId': referenceContext!.photoId,
        },
      };
}

/// A deliberate Refma save path.  The repository performs the durable copy
/// into its managed Gallery media directory before writing the Photo record.
abstract interface class CameraCapturePersistence {
  Future<Photo> saveToRefma(CameraCaptureSaveRequest request);
}

class RepositoryCameraCapturePersistence implements CameraCapturePersistence {
  RepositoryCameraCapturePersistence(this._photos, {Uuid? uuid})
      : _uuid = uuid ?? const Uuid();

  final PhotoRepository _photos;
  final Uuid _uuid;

  @override
  Future<Photo> saveToRefma(CameraCaptureSaveRequest request) async {
    final sourcePath = request.still.path;
    if (sourcePath.isEmpty || !await File(sourcePath).exists()) {
      throw const CameraCapturePersistenceException(
        CameraCapturePersistenceFailure.sourceUnavailable,
        'The temporary camera frame is no longer available.',
      );
    }
    final extension = path.extension(sourcePath).toLowerCase();
    if (extension.isEmpty || !_imageExtensions.contains(extension)) {
      throw const CameraCapturePersistenceException(
        CameraCapturePersistenceFailure.unsupported,
        'The camera returned an unsupported image format.',
      );
    }

    final id = _uuid.v4();
    final photo = Photo(
      id: id,
      path: sourcePath,
      fileName: 'refma_capture_$id$extension',
      folderIds: <String>[],
      tagIds: <String>[],
      dateAdded: DateTime.now(),
      sortOrder: 0,
      mediaType: 'image',
      isStoredInApp: true,
      captureMetadata: request.metadata,
    );
    try {
      // Camera originals should remain exactly as captured. In particular,
      // compression must not create a different crop/aspect from the frozen
      // still that was explicitly approved by the photographer.
      if (_photos is CameraUncompressedCaptureRepository) {
        await (_photos as CameraUncompressedCaptureRepository)
            .addCameraCapture(photo);
      } else {
        await _photos.addPhoto(photo);
      }
      return photo;
    } on FileSystemException catch (error) {
      throw CameraCapturePersistenceException(
        CameraCapturePersistenceFailure.storage,
        'Refma could not save this frame: ${error.message}',
      );
    } catch (error) {
      throw CameraCapturePersistenceException(
        CameraCapturePersistenceFailure.storage,
        'Refma could not save this frame.',
        cause: error,
      );
    }
  }
}

/// Kept private to avoid expanding the general gallery repository contract.
/// The production implementation offers it; test repositories retain the
/// public [PhotoRepository] surface and still exercise the transaction.
abstract interface class CameraUncompressedCaptureRepository {
  Future<void> addCameraCapture(Photo photo);
}

const Set<String> _imageExtensions = <String>{
  '.jpg',
  '.jpeg',
  '.png',
  '.heic',
  '.heif',
  '.webp',
};

enum CameraCapturePersistenceFailure { sourceUnavailable, unsupported, storage }

class CameraCapturePersistenceException implements Exception {
  const CameraCapturePersistenceException(this.failure, this.message,
      {this.cause});

  final CameraCapturePersistenceFailure failure;
  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// Sends one clean still to the device's system photo library. It is separate
/// from Refma storage so a user can opt into either or both destinations.
abstract interface class PhoneGalleryExporter {
  Future<void> exportCleanStill(String sourcePath);
}

class NativePhoneGalleryExporter implements PhoneGalleryExporter {
  const NativePhoneGalleryExporter({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('refma/camera_export');

  final MethodChannel _channel;

  @override
  Future<void> exportCleanStill(String sourcePath) async {
    if (sourcePath.isEmpty || !await File(sourcePath).exists()) {
      throw const PhoneGalleryExportException(
        PhoneGalleryExportFailure.sourceUnavailable,
        'The temporary camera frame is no longer available.',
      );
    }
    try {
      await _invokeSave(sourcePath);
    } on PlatformException catch (error) {
      // Android 9 and earlier still need the legacy write grant. Request it
      // only after this explicit export action, never at camera entry. Modern
      // Android uses scoped MediaStore and will never enter this recovery.
      if (error.code == 'permission_denied' && Platform.isAndroid) {
        final status = await Permission.storage.request();
        if (status.isGranted) {
          try {
            await _invokeSave(sourcePath);
            return;
          } on PlatformException catch (retryError) {
            throw _mapPlatformError(retryError);
          }
        }
        if (status.isPermanentlyDenied || status.isRestricted) {
          throw const PhoneGalleryExportException(
            PhoneGalleryExportFailure.permissionDenied,
            'Allow Refma to add images in system settings, then try again.',
          );
        }
      }
      throw _mapPlatformError(error);
    } on MissingPluginException {
      throw const PhoneGalleryExportException(
        PhoneGalleryExportFailure.unsupported,
        'Saving to the phone gallery is unavailable on this device.',
      );
    }
  }

  Future<void> _invokeSave(String sourcePath) async {
    final saved = await _channel.invokeMethod<bool>(
      'saveImageToPhoneGallery',
      <String, Object>{'path': sourcePath},
    );
    if (saved != true) {
      throw const PhoneGalleryExportException(
        PhoneGalleryExportFailure.failed,
        'The phone gallery did not confirm this save.',
      );
    }
  }

  PhoneGalleryExportException _mapPlatformError(PlatformException error) {
    final failure = switch (error.code) {
      'permission_denied' => PhoneGalleryExportFailure.permissionDenied,
      'insufficient_storage' => PhoneGalleryExportFailure.storage,
      'source_unavailable' => PhoneGalleryExportFailure.sourceUnavailable,
      'unsupported' => PhoneGalleryExportFailure.unsupported,
      _ => PhoneGalleryExportFailure.failed,
    };
    return PhoneGalleryExportException(
      failure,
      error.message ?? 'Could not save to the phone gallery.',
    );
  }
}

enum PhoneGalleryExportFailure {
  sourceUnavailable,
  permissionDenied,
  storage,
  unsupported,
  failed,
}

class PhoneGalleryExportException implements Exception {
  const PhoneGalleryExportException(this.failure, this.message);

  final PhoneGalleryExportFailure failure;
  final String message;

  @override
  String toString() => message;
}
