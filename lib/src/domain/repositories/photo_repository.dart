// lib/src/domain/repositories/photo_repository.dart

import 'package:photographers_reference_app/src/domain/entities/photo.dart';

abstract class PhotoRepository {
  Future<void> addPhoto(Photo photo);
  Future<List<Photo>> getPhotos();
  Future<void> deletePhoto(String id);
  Future<void> updatePhoto(Photo photo);

  /// Commits a collection of already-validated changes as one durable unit.
  /// UI draft flows use this instead of issuing independent updates.
  Future<void> updatePhotosAtomically(List<Photo> photos);
  Future<void> clearTemporaryFiles();
}
