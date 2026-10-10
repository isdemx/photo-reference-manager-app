import 'package:photographers_reference_app/src/domain/entities/concept.dart';

/// Persistence-neutral Concept aggregate API. C03 supplies Hive storage;
/// this contract deliberately has no Hive Box or adapter dependency.
abstract class ConceptRepository {
  Future<void> saveConcept(Concept concept);
  Future<Concept?> getConcept(String conceptId);
  Future<List<Concept>> getConcepts();
  Future<void> deleteConcept(String conceptId);
  Future<void> setManualCover(String conceptId, ConceptCover cover);
  Future<ResolvedConceptCover> getResolvedCover(String conceptId);

  /// The Photo store reports source availability without Concept ever owning
  /// or mutating a Photo record.
  Future<void> reportPhotoAvailability(String photoId, bool isAvailable);

  /// Adding an already-linked photo returns its existing reference unchanged.
  Future<ConceptReference> addReference(ConceptReference reference);

  /// Validates and persists the supplied references as one all-or-nothing
  /// operation. Existing links are returned unchanged in their input slots.
  Future<List<ConceptReference>> addReferencesAtomically(
    List<ConceptReference> references,
  );
  Future<List<ConceptReference>> getReferences(String conceptId);
  Future<void> updateReference(ConceptReference reference);
  Future<void> removeReference(String referenceId);
  Future<void> assignReferenceToTab(String referenceId, String? tabId);
  Future<void> markPhotoOrphaned(String photoId, DateTime orphanedAt);
  Future<void> replaceOrphanReferencePhoto(String referenceId, String photoId);

  /// Replaces just one unavailable reference. This is intentionally distinct
  /// from [markPhotoOrphaned], which records deletion of a shared source Photo
  /// and therefore marks every link to that Photo unavailable.
  Future<void> replaceUnavailableReferencePhoto(
    String referenceId,
    String photoId,
  );

  Future<void> saveTab(ConceptTab tab);
  Future<List<ConceptTab>> getTabs(String conceptId);
  Future<void> deleteTab(String tabId);

  /// Creates only one checklist relation for a reference, even after retry.
  Future<ConceptTodo> addTodo(ConceptTodo todo);
  Future<List<ConceptTodo>> getTodos(String conceptId);
  Future<void> updateTodo(ConceptTodo todo);

  Future<void> saveCanvasDocument(CanvasDocument document);
  Future<CanvasDocument?> getCanvasDocument(String conceptId, String tabKey);

  /// Creates the per-tab document exactly once even when Add and Draw race.
  Future<CanvasDocument> getOrCreateCanvasDocument(
    String conceptId,
    String tabKey,
    String documentId,
  );

  /// Appends a mark against the latest durable document state. This avoids a
  /// rapid sequence of strokes overwriting one another with stale snapshots.
  Future<CanvasDocument> appendCanvasStroke(
    String conceptId,
    String tabKey,
    CanvasStroke stroke,
    String documentId,
  );
  Future<void> saveCanvasInstance(CanvasInstance instance);
  Future<List<CanvasInstance>> getCanvasInstances(String documentId);
  Future<void> removeCanvasInstance(String instanceId);

  Future<ShootMemo> getShootMemo();

  /// Emits the current global memo immediately and after every durable edit.
  ///
  /// The memo appears in every Concept, so this keeps two open Concept views
  /// in sync without making it a field of either Concept.
  Stream<ShootMemo> watchShootMemo();
  Future<void> saveShootMemo(ShootMemo memo);
  Future<void> saveManagedMediaAsset(ManagedMediaAsset asset);
  Future<List<ManagedMediaAsset>> getManagedMediaAssets();
  Future<void> deleteManagedMediaAsset(String assetId);
}
