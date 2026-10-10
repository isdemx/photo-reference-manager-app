/// Cross-aggregate notification emitted only after a Photo has been deleted
/// from its owning Gallery store. Consumers must preserve their own history;
/// they must never try to recreate or delete the source Photo.
abstract interface class PhotoDeletionObserver {
  /// Durable intent written before a Gallery record is deleted. If the process
  /// stops between source deletion and Concept notification, startup
  /// reconciliation can still produce the required orphan placeholder.
  Future<void> preparePhotoDeletion(String photoId, DateTime requestedAt);

  Future<void> onPhotoDeleted(String photoId, DateTime deletedAt);
}
