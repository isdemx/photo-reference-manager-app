import 'dart:async';

import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';

/// Reference implementation of the C02 aggregate rules.
///
/// It is intentionally useful in unit tests and does not open Hive boxes.
/// C03 can implement the same [ConceptRepository] contract with persistence.
class InMemoryConceptRepository implements ConceptRepository {
  final Map<String, Concept> _concepts = <String, Concept>{};
  final Map<String, ConceptReference> _references =
      <String, ConceptReference>{};
  final Map<String, ConceptTab> _tabs = <String, ConceptTab>{};
  final Map<String, ConceptTodo> _todos = <String, ConceptTodo>{};
  final Map<String, CanvasDocument> _documents = <String, CanvasDocument>{};
  final Map<String, CanvasInstance> _instances = <String, CanvasInstance>{};
  final Map<String, ManagedMediaAsset> _assets = <String, ManagedMediaAsset>{};
  final Set<String> _knownAvailablePhotoIds = <String>{};
  final Set<String> _unavailablePhotoIds = <String>{};
  ShootMemo _memo = ShootMemo(blocks: const <ShootMemoBlock>[]);
  final StreamController<ShootMemo> _memoChanges =
      StreamController<ShootMemo>.broadcast();
  Future<void> _canvasMutationTail = Future<void>.value();

  @override
  Future<void> saveConcept(Concept concept) async {
    final cover = concept.cover;
    if (cover.mode == ConceptCoverMode.manual) {
      if (cover.source == null || cover.sourceId == null) {
        throw ArgumentError('Manual cover must have a source');
      }
      _validateCoverSource(concept.id, cover.source!, cover.sourceId!);
    }
    _concepts[concept.id] = concept;
  }

  @override
  Future<Concept?> getConcept(String conceptId) async => _concepts[conceptId];

  @override
  Future<List<Concept>> getConcepts() async => _concepts.values.toList();

  @override
  Future<void> deleteConcept(String conceptId) async {
    _requireConcept(conceptId);
    final documentIds = _documents.values
        .where((document) => document.conceptId == conceptId)
        .map((document) => document.id)
        .toSet();
    _references.removeWhere((_, reference) => reference.conceptId == conceptId);
    _tabs.removeWhere((_, tab) => tab.conceptId == conceptId);
    _todos.removeWhere((_, todo) => todo.conceptId == conceptId);
    _documents.removeWhere((_, document) => document.conceptId == conceptId);
    _instances.removeWhere(
        (_, instance) => documentIds.contains(instance.documentId));
    _assets.removeWhere(
      (_, asset) =>
          asset.owner == ManagedMediaOwner.conceptCover &&
          asset.ownerId == conceptId,
    );
    _concepts.remove(conceptId);
  }

  @override
  Future<void> setManualCover(String conceptId, ConceptCover cover) async {
    final concept = _requireConcept(conceptId);
    if (cover.mode != ConceptCoverMode.manual ||
        cover.source == null ||
        cover.sourceId == null) {
      throw ArgumentError('setManualCover requires a manual Concept cover');
    }
    _validateCoverSource(conceptId, cover.source!, cover.sourceId!);
    _concepts[conceptId] = concept.copyWith(cover: cover);
  }

  @override
  Future<ResolvedConceptCover> getResolvedCover(String conceptId) async {
    final concept = _requireConcept(conceptId);
    final manual = concept.cover;
    if (manual.mode == ConceptCoverMode.manual &&
        manual.source != null &&
        manual.sourceId != null &&
        _isCoverSourceAvailable(conceptId, manual.source!, manual.sourceId!)) {
      return ResolvedConceptCover(
          source: manual.source!, sourceId: manual.sourceId!);
    }
    final firstAvailable = (await getReferences(conceptId)).where(
      (reference) =>
          !reference.isOrphaned &&
          !_unavailablePhotoIds.contains(reference.photoId),
    );
    if (firstAvailable.isNotEmpty) {
      return ResolvedConceptCover(
        source: ConceptCoverSource.conceptReference,
        sourceId: firstAvailable.first.id,
      );
    }
    return const ResolvedConceptCover.none();
  }

  @override
  Future<void> reportPhotoAvailability(String photoId, bool isAvailable) async {
    if (isAvailable) {
      _knownAvailablePhotoIds.add(photoId);
      _unavailablePhotoIds.remove(photoId);
    } else {
      _knownAvailablePhotoIds.remove(photoId);
      _unavailablePhotoIds.add(photoId);
    }
  }

  @override
  Future<ConceptReference> addReference(ConceptReference reference) async {
    _requireConcept(reference.conceptId);
    _validateReferenceTab(reference.conceptId, reference.tabId);
    final existing = _references.values.where(
      (candidate) =>
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == reference.photoId,
    );
    if (existing.isNotEmpty) return existing.single;
    if (_references.containsKey(reference.id)) {
      throw StateError('Reference ID is already in use');
    }
    _references[reference.id] = reference;
    return reference;
  }

  @override
  Future<List<ConceptReference>> addReferencesAtomically(
    List<ConceptReference> references,
  ) async {
    final staged = <String, ConceptReference>{};
    final result = <ConceptReference>[];
    final linkedPhotoKeys = <String>{
      for (final value in _references.values)
        '${value.conceptId}\u0000${value.photoId}',
    };
    for (final reference in references) {
      _requireConcept(reference.conceptId);
      _validateReferenceTab(reference.conceptId, reference.tabId);
      final linkKey = '${reference.conceptId}\u0000${reference.photoId}';
      final existing = _references.values
          .where((value) =>
              value.conceptId == reference.conceptId &&
              value.photoId == reference.photoId)
          .toList();
      if (existing.isNotEmpty) {
        result.add(existing.single);
        continue;
      }
      if (!linkedPhotoKeys.add(linkKey) ||
          _references.containsKey(reference.id) ||
          staged.containsKey(reference.id)) {
        throw StateError('Duplicate Concept reference in batch');
      }
      staged[reference.id] = reference;
      result.add(reference);
    }
    _references.addAll(staged);
    return result;
  }

  @override
  Future<List<ConceptReference>> getReferences(String conceptId) async {
    return _references.values
        .where((reference) => reference.conceptId == conceptId)
        .toList()
      ..sort((a, b) => a.order.compareTo(b.order));
  }

  @override
  Future<void> updateReference(ConceptReference reference) async {
    final old = _references[reference.id];
    if (old == null) throw StateError('Unknown Concept reference');
    if (old.conceptId != reference.conceptId ||
        old.photoId != reference.photoId) {
      throw ArgumentError(
          'Reference identity cannot be changed; replace orphan instead');
    }
    _validateReferenceTab(reference.conceptId, reference.tabId);
    _references[reference.id] = reference;
  }

  @override
  Future<void> removeReference(String referenceId) async {
    _requireReference(referenceId);
    _references.remove(referenceId);
    _todos.removeWhere((_, todo) => todo.referenceId == referenceId);
    final instanceIds = _instances.values
        .where((instance) => instance.referenceId == referenceId)
        .map((instance) => instance.id)
        .toSet();
    _instances.removeWhere((id, _) => instanceIds.contains(id));
  }

  @override
  Future<void> assignReferenceToTab(String referenceId, String? tabId) async {
    final reference = _requireReference(referenceId);
    _validateReferenceTab(reference.conceptId, tabId);
    _references[referenceId] = reference.copyWith(
      tabId: tabId,
      clearTabId: tabId == null,
    );
  }

  @override
  Future<void> markPhotoOrphaned(String photoId, DateTime orphanedAt) async {
    await reportPhotoAvailability(photoId, false);
    for (final reference in _references.values.toList()) {
      if (reference.photoId == photoId) {
        _references[reference.id] = reference.copyWith(orphanedAt: orphanedAt);
      }
    }
  }

  @override
  Future<void> replaceOrphanReferencePhoto(
      String referenceId, String photoId) async {
    final reference = _requireReference(referenceId);
    if (!reference.isOrphaned) {
      throw StateError('Only an orphan reference may be replaced');
    }
    final duplicate = _references.values.any(
      (candidate) =>
          candidate.id != referenceId &&
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == photoId,
    );
    if (duplicate) throw StateError('Photo is already linked to this Concept');
    _references[referenceId] = ConceptReference(
      id: reference.id,
      conceptId: reference.conceptId,
      photoId: photoId,
      tabId: reference.tabId,
      order: reference.order,
      frame: reference.frame,
      note: reference.note,
    );
  }

  @override
  Future<void> replaceUnavailableReferencePhoto(
    String referenceId,
    String photoId,
  ) async {
    final reference = _requireReference(referenceId);
    final duplicate = _references.values.any(
      (candidate) =>
          candidate.id != referenceId &&
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == photoId,
    );
    if (duplicate) throw StateError('Photo is already linked to this Concept');
    _references[referenceId] = ConceptReference(
      id: reference.id,
      conceptId: reference.conceptId,
      photoId: photoId,
      tabId: reference.tabId,
      order: reference.order,
      frame: reference.frame,
      note: reference.note,
    );
  }

  @override
  Future<void> saveTab(ConceptTab tab) async {
    _requireConcept(tab.conceptId);
    if (_tabs.containsKey(tab.id) &&
        _tabs[tab.id]!.conceptId != tab.conceptId) {
      throw StateError('A tab cannot change Concept');
    }
    _tabs[tab.id] = tab;
  }

  @override
  Future<List<ConceptTab>> getTabs(String conceptId) async {
    return _tabs.values.where((tab) => tab.conceptId == conceptId).toList()
      ..sort((a, b) => a.order.compareTo(b.order));
  }

  @override
  Future<void> deleteTab(String tabId) async {
    final tab = _tabs[tabId];
    if (tab == null) throw StateError('Unknown named tab');
    _tabs.remove(tabId);
    for (final reference in _references.values.toList()) {
      if (reference.tabId == tabId) {
        _references[reference.id] = reference.copyWith(clearTabId: true);
      }
    }
    final key = ConceptTabKey.named(tabId);
    final documentIds = _documents.values
        .where((document) =>
            document.conceptId == tab.conceptId && document.tabKey == key)
        .map((document) => document.id)
        .toSet();
    _documents.removeWhere((_, document) => documentIds.contains(document.id));
    _instances.removeWhere(
        (_, instance) => documentIds.contains(instance.documentId));
    final concept = _requireConcept(tab.conceptId);
    if (concept.lastActiveTabKey == key) {
      _concepts[concept.id] =
          concept.copyWith(lastActiveTabKey: ConceptTabKey.all);
    }
  }

  @override
  Future<ConceptTodo> addTodo(ConceptTodo todo) async {
    final reference = _requireReference(todo.referenceId);
    if (reference.conceptId != todo.conceptId) {
      throw ArgumentError(
          'To-do and reference must belong to the same Concept');
    }
    final existing = _todos.values.where(
      (candidate) =>
          candidate.conceptId == todo.conceptId &&
          candidate.referenceId == todo.referenceId,
    );
    if (existing.isNotEmpty) return existing.single;
    if (_todos.containsKey(todo.id)) {
      throw StateError('To-do ID is already in use');
    }
    _todos[todo.id] = todo;
    return todo;
  }

  @override
  Future<List<ConceptTodo>> getTodos(String conceptId) async {
    return _todos.values.where((todo) => todo.conceptId == conceptId).toList()
      ..sort((a, b) => a.order.compareTo(b.order));
  }

  @override
  Future<void> updateTodo(ConceptTodo todo) async {
    final old = _todos[todo.id];
    if (old == null) throw StateError('Unknown To-do');
    if (old.conceptId != todo.conceptId ||
        old.referenceId != todo.referenceId) {
      throw ArgumentError('To-do identity cannot be changed');
    }
    _todos[todo.id] = todo;
  }

  @override
  Future<void> saveCanvasDocument(CanvasDocument document) async {
    _requireConcept(document.conceptId);
    _validateCanvasTabKey(document.conceptId, document.tabKey);
    final sameTab = _documents.values.where(
      (candidate) =>
          candidate.id != document.id &&
          candidate.conceptId == document.conceptId &&
          candidate.tabKey == document.tabKey,
    );
    if (sameTab.isNotEmpty) {
      throw StateError('One canvas document per Concept tab');
    }
    _documents[document.id] = document;
  }

  @override
  Future<CanvasDocument?> getCanvasDocument(
      String conceptId, String tabKey) async {
    final matches = _documents.values.where(
      (document) =>
          document.conceptId == conceptId && document.tabKey == tabKey,
    );
    return matches.isEmpty ? null : matches.single;
  }

  @override
  Future<CanvasDocument> getOrCreateCanvasDocument(
    String conceptId,
    String tabKey,
    String documentId,
  ) =>
      _serializeCanvasMutation(() async {
        final existing = await getCanvasDocument(conceptId, tabKey);
        if (existing != null) return existing;
        final document = CanvasDocument(
          id: documentId,
          conceptId: conceptId,
          tabKey: tabKey,
        );
        await saveCanvasDocument(document);
        return document;
      });

  @override
  Future<CanvasDocument> appendCanvasStroke(
    String conceptId,
    String tabKey,
    CanvasStroke stroke,
    String documentId,
  ) =>
      _serializeCanvasMutation(() async {
        final document = await getCanvasDocument(conceptId, tabKey) ??
            CanvasDocument(
              id: documentId,
              conceptId: conceptId,
              tabKey: tabKey,
            );
        final updated =
            document.copyWith(strokes: [...document.strokes, stroke]);
        await saveCanvasDocument(updated);
        return updated;
      });

  @override
  Future<void> saveCanvasInstance(CanvasInstance instance) async {
    final document = _documents[instance.documentId];
    if (document == null) throw StateError('Unknown canvas document');
    final reference = _requireReference(instance.referenceId);
    _validateCanvasSource(document, reference);
    _instances[instance.id] = instance;
  }

  @override
  Future<List<CanvasInstance>> getCanvasInstances(String documentId) async {
    return _instances.values
        .where((instance) => instance.documentId == documentId)
        .toList()
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));
  }

  @override
  Future<void> removeCanvasInstance(String instanceId) async {
    _instances.remove(instanceId);
  }

  Future<T> _serializeCanvasMutation<T>(Future<T> Function() action) {
    final result = _canvasMutationTail.then((_) => action());
    _canvasMutationTail = result.then<void>((_) {}, onError: (_, __) {});
    return result;
  }

  @override
  Future<ShootMemo> getShootMemo() async => _memo;

  @override
  Stream<ShootMemo> watchShootMemo() {
    late StreamController<ShootMemo> controller;
    StreamSubscription<ShootMemo>? changes;
    controller = StreamController<ShootMemo>(
      onListen: () {
        // Subscribe before taking the snapshot. This avoids the short gap an
        // async* `yield initial; yield* changes` has between its two yields.
        changes = _memoChanges.stream.listen(
          controller.add,
          onError: controller.addError,
        );
        controller.add(_memo);
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> saveShootMemo(ShootMemo memo) async {
    for (final block in memo.blocks) {
      final source = block.imageSource;
      if (source == null) continue;
      if (source.type == MemoImageSourceType.managedMedia) {
        final asset = _assets[source.sourceId];
        if (asset == null ||
            asset.owner != ManagedMediaOwner.shootMemo ||
            asset.ownerId != ManagedMediaAsset.globalShootMemoOwnerId) {
          throw ArgumentError(
              'Memo image must reference an available memo asset');
        }
      } else if (_unavailablePhotoIds.contains(source.sourceId)) {
        throw ArgumentError('Memo image Photo is unavailable');
      }
    }
    final previousAssetIds = _memo.blocks
        .map((block) => block.imageSource)
        .whereType<MemoImageSource>()
        .where((source) => source.type == MemoImageSourceType.managedMedia)
        .map((source) => source.sourceId)
        .toSet();
    final nextAssetIds = memo.blocks
        .map((block) => block.imageSource)
        .whereType<MemoImageSource>()
        .where((source) => source.type == MemoImageSourceType.managedMedia)
        .map((source) => source.sourceId)
        .toSet();
    _memo = memo;
    _memoChanges.add(_memo);
    for (final assetId in previousAssetIds.difference(nextAssetIds)) {
      _assets.remove(assetId);
    }
  }

  @override
  Future<void> saveManagedMediaAsset(ManagedMediaAsset asset) async {
    if (asset.owner == ManagedMediaOwner.conceptCover) {
      _requireConcept(asset.ownerId);
    } else if (asset.ownerId != ManagedMediaAsset.globalShootMemoOwnerId) {
      throw ArgumentError('Shoot memo assets must use the global owner ID');
    }
    final existing = _assets[asset.id];
    if (existing != null &&
        (existing.owner != asset.owner || existing.ownerId != asset.ownerId)) {
      throw ArgumentError('Managed-media owner cannot be changed');
    }
    _assets[asset.id] = asset;
  }

  @override
  Future<List<ManagedMediaAsset>> getManagedMediaAssets() async =>
      _assets.values.toList();

  @override
  Future<void> deleteManagedMediaAsset(String assetId) async {
    final asset = _assets.remove(assetId);
    if (asset == null) return;
    if (asset.owner == ManagedMediaOwner.conceptCover) {
      final concept = _concepts[asset.ownerId];
      if (concept?.cover.mode == ConceptCoverMode.manual &&
          concept?.cover.source == ConceptCoverSource.managedMedia &&
          concept?.cover.sourceId == assetId) {
        _concepts[asset.ownerId] = concept!.copyWith(
          cover: const ConceptCover.auto(),
        );
      }
      return;
    }
    _memo = ShootMemo(
      blocks: _memo.blocks.where((block) {
        final source = block.imageSource;
        return source?.type != MemoImageSourceType.managedMedia ||
            source?.sourceId != assetId;
      }),
    );
    _memoChanges.add(_memo);
  }

  Concept _requireConcept(String id) {
    final concept = _concepts[id];
    if (concept == null) throw StateError('Unknown Concept');
    return concept;
  }

  ConceptReference _requireReference(String id) {
    final reference = _references[id];
    if (reference == null) throw StateError('Unknown Concept reference');
    return reference;
  }

  void _validateReferenceTab(String conceptId, String? tabId) {
    if (tabId == null) return;
    final tab = _tabs[tabId];
    if (tab == null || tab.conceptId != conceptId) {
      throw ArgumentError('Named tab must belong to the Concept');
    }
  }

  void _validateCanvasTabKey(String conceptId, String tabKey) {
    if (ConceptTabKey.isSystem(tabKey)) return;
    final tabId = tabKey.substring(4);
    _validateReferenceTab(conceptId, tabId);
  }

  void _validateCanvasSource(
    CanvasDocument document,
    ConceptReference reference,
  ) {
    if (reference.conceptId != document.conceptId) {
      throw ArgumentError('Canvas source must belong to the document Concept');
    }
    if (document.tabKey == ConceptTabKey.all) return;
    if (document.tabKey == ConceptTabKey.todo) {
      final hasTodo = _todos.values.any(
        (todo) =>
            todo.conceptId == document.conceptId &&
            todo.referenceId == reference.id,
      );
      if (!hasTodo) throw ArgumentError('To-do canvas needs a To-do reference');
      return;
    }
    final tabId = document.tabKey.substring(4);
    if (reference.tabId != tabId) {
      throw ArgumentError('Named-tab canvas source must belong to that tab');
    }
  }

  void _validateCoverSource(
    String conceptId,
    ConceptCoverSource source,
    String sourceId,
  ) {
    if (!_isCoverSourceAvailable(conceptId, source, sourceId)) {
      throw ArgumentError('Manual cover source is unavailable or mismatched');
    }
  }

  bool _isCoverSourceAvailable(
    String conceptId,
    ConceptCoverSource source,
    String sourceId,
  ) {
    switch (source) {
      case ConceptCoverSource.conceptReference:
        final reference = _references[sourceId];
        return reference != null &&
            reference.conceptId == conceptId &&
            !reference.isOrphaned &&
            !_unavailablePhotoIds.contains(reference.photoId);
      case ConceptCoverSource.photo:
        return _knownAvailablePhotoIds.contains(sourceId) &&
            !_unavailablePhotoIds.contains(sourceId);
      case ConceptCoverSource.managedMedia:
        final asset = _assets[sourceId];
        return asset != null &&
            asset.owner == ManagedMediaOwner.conceptCover &&
            asset.ownerId == conceptId;
    }
  }
}
