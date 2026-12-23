import 'dart:async';

import 'package:photographers_reference_app/src/domain/entities/collage.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:uuid/uuid.dart';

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
  final Map<String, MemoTemplate> _memoTemplates = <String, MemoTemplate>{};
  final Map<String, ChecklistTemplate> _checklistTemplates =
      <String, ChecklistTemplate>{};
  final Map<String, ShootMemo> _conceptMemos = <String, ShootMemo>{};
  final Map<String, ConceptChecklistItem> _checklistItems =
      <String, ConceptChecklistItem>{};
  final Map<String, StreamController<ShootMemo>> _conceptMemoChanges =
      <String, StreamController<ShootMemo>>{};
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
    final memoAssetIds = _memoAssetIds(
      _conceptMemos[conceptId] ?? ShootMemo(blocks: const []),
    );
    final documentIds = _documents.values
        .where((document) => document.conceptId == conceptId)
        .map((document) => document.id)
        .toSet();
    _references.removeWhere((_, reference) => reference.conceptId == conceptId);
    _tabs.removeWhere((_, tab) => tab.conceptId == conceptId);
    _todos.removeWhere((_, todo) => todo.conceptId == conceptId);
    _conceptMemos.remove(conceptId);
    _checklistItems.removeWhere((_, item) => item.conceptId == conceptId);
    _documents.removeWhere((_, document) => document.conceptId == conceptId);
    _instances.removeWhere(
        (_, instance) => documentIds.contains(instance.documentId));
    _assets.removeWhere(
      (_, asset) =>
          asset.owner == ManagedMediaOwner.conceptCover &&
          asset.ownerId == conceptId,
    );
    _concepts.remove(conceptId);
    await _cleanupUnusedMemoAssets(memoAssetIds);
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
  Future<List<ConceptReference>> getReferencesForTab(
    String conceptId,
    String tabKey,
  ) async {
    _requireConcept(conceptId);
    if (tabKey == ConceptTabKey.all) return getReferences(conceptId);
    if (tabKey == ConceptTabKey.todo) {
      final byId = <String, ConceptReference>{
        for (final reference in _references.values)
          if (reference.conceptId == conceptId) reference.id: reference,
      };
      final ordered = await getTodos(conceptId);
      return <ConceptReference>[
        for (final todo in ordered)
          if (byId[todo.referenceId] case final reference?) reference,
      ];
    }
    final tabId = _requireNamedTabKey(conceptId, tabKey);
    return _references.values
        .where((reference) =>
            reference.conceptId == conceptId &&
            reference.belongsToNamedTab(tabId))
        .toList()
      ..sort(
          (a, b) => a.namedTabOrder(tabId).compareTo(b.namedTabOrder(tabId)));
  }

  @override
  Future<void> reorderReferences(
    String conceptId,
    String tabKey,
    List<String> orderedReferenceIds,
  ) async {
    final current = await getReferencesForTab(conceptId, tabKey);
    _validateCompleteReferenceOrder(current, orderedReferenceIds);
    if (tabKey == ConceptTabKey.todo) {
      final todoByReferenceId = <String, ConceptTodo>{
        for (final todo in _todos.values)
          if (todo.conceptId == conceptId) todo.referenceId: todo,
      };
      for (var index = 0; index < orderedReferenceIds.length; index++) {
        final todo = todoByReferenceId[orderedReferenceIds[index]]!;
        _todos[todo.id] = todo.copyWith(order: index);
      }
      return;
    }
    for (var index = 0; index < orderedReferenceIds.length; index++) {
      final reference = _references[orderedReferenceIds[index]]!;
      _references[reference.id] = tabKey == ConceptTabKey.all
          ? reference.copyWith(order: index)
          : reference.copyWith(namedTabOrders: <String, int>{
              ...reference.namedTabOrders,
              _requireNamedTabKey(conceptId, tabKey): index,
            });
    }
  }

  @override
  Future<void> addReferencesToTab(
    String conceptId,
    String targetTabKey,
    List<String> orderedReferenceIds,
  ) async {
    final adding = _requireTransferReferences(conceptId, orderedReferenceIds);
    if (targetTabKey == ConceptTabKey.all || adding.isEmpty) return;
    if (targetTabKey == ConceptTabKey.todo) {
      final existing = await getTodos(conceptId);
      final existingIds = existing.map((todo) => todo.referenceId).toSet();
      var order = existing.length;
      for (final reference in adding) {
        if (!existingIds.add(reference.id)) continue;
        final id = const Uuid().v4();
        _todos[id] = ConceptTodo(
          id: id,
          conceptId: conceptId,
          referenceId: reference.id,
          order: order++,
        );
      }
      return;
    }
    final tabId = _requireNamedTabKey(conceptId, targetTabKey);
    final current = await getReferencesForTab(conceptId, targetTabKey);
    var order = current.length;
    for (final reference in adding) {
      if (reference.belongsToNamedTab(tabId)) continue;
      _references[reference.id] = reference.copyWith(
        namedTabOrders: <String, int>{
          ...reference.namedTabOrders,
          tabId: order++,
        },
      );
    }
  }

  @override
  Future<void> moveReferencesBetweenTabs(
    String conceptId,
    String sourceTabKey,
    String targetTabKey,
    List<String> orderedReferenceIds,
  ) async {
    if (sourceTabKey == targetTabKey) return;
    await addReferencesToTab(conceptId, targetTabKey, orderedReferenceIds);
    if (sourceTabKey == ConceptTabKey.all) return;
    final selected = orderedReferenceIds.toSet();
    if (sourceTabKey == ConceptTabKey.todo) {
      _todos.removeWhere((_, todo) =>
          todo.conceptId == conceptId && selected.contains(todo.referenceId));
      await _normalizeTodos(conceptId);
      return;
    }
    final sourceTabId = _requireNamedTabKey(conceptId, sourceTabKey);
    for (final reference in _references.values.toList()) {
      if (!selected.contains(reference.id) ||
          !reference.belongsToNamedTab(sourceTabId)) {
        continue;
      }
      final memberships = Map<String, int>.of(reference.namedTabOrders)
        ..remove(sourceTabId);
      _references[reference.id] = reference.copyWith(
        clearTabId: reference.tabId == sourceTabId,
        namedTabOrders: memberships,
      );
    }
    await _normalizeNamedTab(conceptId, sourceTabId);
  }

  @override
  Future<void> transferReferencesToTab(
    String conceptId,
    String targetTabKey,
    List<String> orderedReferenceIds,
  ) async {
    final moving = _requireTransferReferences(conceptId, orderedReferenceIds);
    if (targetTabKey == ConceptTabKey.all) {
      final movingIds = orderedReferenceIds.toSet();
      final sourceTabIds =
          moving.expand((reference) => reference.namedTabOrders.keys).toSet();
      final staged = <String, ConceptReference>{
        for (final reference in moving)
          reference.id: reference.copyWith(
            clearTabId: true,
            namedTabOrders: const <String, int>{},
          ),
      };
      for (final sourceTabId in sourceTabIds) {
        final retained = _references.values
            .where((reference) =>
                reference.conceptId == conceptId &&
                reference.belongsToNamedTab(sourceTabId) &&
                !movingIds.contains(reference.id))
            .toList()
          ..sort((a, b) => a
              .namedTabOrder(sourceTabId)
              .compareTo(b.namedTabOrder(sourceTabId)));
        for (var index = 0; index < retained.length; index++) {
          staged[retained[index].id] = retained[index].copyWith(
            namedTabOrders: <String, int>{
              ...retained[index].namedTabOrders,
              sourceTabId: index,
            },
          );
        }
      }
      _references.addAll(staged);
      return;
    }
    if (targetTabKey == ConceptTabKey.todo) {
      if (moving.isEmpty) return;
      final selected = orderedReferenceIds.toSet();
      final existing = _todos.values
          .where((todo) => todo.conceptId == conceptId)
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      final retained = existing
          .where((todo) => !selected.contains(todo.referenceId))
          .toList();
      final byReferenceId = <String, ConceptTodo>{
        for (final todo in existing) todo.referenceId: todo,
      };
      final ordered = <ConceptTodo>[
        ...retained,
        for (final reference in moving)
          byReferenceId[reference.id] ??
              ConceptTodo(
                id: const Uuid().v4(),
                conceptId: conceptId,
                referenceId: reference.id,
                order: 0,
              ),
      ];
      _todos.addAll(<String, ConceptTodo>{
        for (var index = 0; index < ordered.length; index++)
          ordered[index].id: ordered[index].copyWith(order: index),
      });
      return;
    }

    final targetTabId = _requireNamedTabKey(conceptId, targetTabKey);
    if (moving.isEmpty) return;
    final movingIds = orderedReferenceIds.toSet();
    final sourceTabIds = moving
        .expand((reference) => reference.namedTabOrders.keys)
        .where((tabId) => tabId != targetTabId)
        .toSet();
    final target = _references.values
        .where((reference) =>
            reference.conceptId == conceptId &&
            reference.belongsToNamedTab(targetTabId) &&
            !movingIds.contains(reference.id))
        .toList()
      ..sort((a, b) =>
          a.namedTabOrder(targetTabId).compareTo(b.namedTabOrder(targetTabId)));
    final staged = <String, ConceptReference>{};
    final nextTarget = <ConceptReference>[...target, ...moving];
    for (var index = 0; index < nextTarget.length; index++) {
      final reference = nextTarget[index];
      staged[reference.id] = reference.copyWith(
        tabId: targetTabId,
        tabOrder: index,
        namedTabOrders: <String, int>{targetTabId: index},
      );
    }
    for (final sourceTabId in sourceTabIds) {
      final retained = _references.values
          .where((reference) =>
              reference.conceptId == conceptId &&
              reference.belongsToNamedTab(sourceTabId) &&
              !movingIds.contains(reference.id))
          .toList()
        ..sort((a, b) => a
            .namedTabOrder(sourceTabId)
            .compareTo(b.namedTabOrder(sourceTabId)));
      for (var index = 0; index < retained.length; index++) {
        staged[retained[index].id] = retained[index].copyWith(
          namedTabOrders: <String, int>{
            ...retained[index].namedTabOrders,
            sourceTabId: index,
          },
        );
      }
    }
    _references.addAll(staged);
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
    final reference = _requireReference(referenceId);
    _removePhotoFromEmbeddedCanvases(reference.conceptId, reference.photoId);
    _references.remove(referenceId);
    _todos.removeWhere((_, todo) => todo.referenceId == referenceId);
    final instanceIds = _instances.values
        .where((instance) => instance.referenceId == referenceId)
        .map((instance) => instance.id)
        .toSet();
    _instances.removeWhere((id, _) => instanceIds.contains(id));
    await _normalizeAll(reference.conceptId);
    await _normalizeNamedTab(reference.conceptId, reference.tabId);
    await _normalizeTodos(reference.conceptId);
  }

  void _removePhotoFromEmbeddedCanvases(String conceptId, String photoId) {
    final concept = _requireConcept(conceptId);
    var changed = false;
    final canvases = <String, Collage>{};
    for (final entry in concept.canvasCollages.entries) {
      final retained = entry.value.items
          .where((item) => item.photoId != photoId)
          .toList(growable: false);
      changed |= retained.length != entry.value.items.length;
      final source = entry.value;
      canvases[entry.key] = Collage(
        id: source.id,
        title: source.title,
        backgroundColorValue: source.backgroundColorValue,
        backgroundTextureId: source.backgroundTextureId,
        backgroundTextureOpacity: source.backgroundTextureOpacity,
        items: retained,
        dateCreated: source.dateCreated,
        dateUpdated: DateTime.now(),
        previewPath: source.previewPath,
        isPrivate: source.isPrivate,
        canvasOffsetX: source.canvasOffsetX,
        canvasOffsetY: source.canvasOffsetY,
        canvasScale: source.canvasScale,
        viewZones: source.viewZones,
        drawingStrokes: source.drawingStrokes,
        textItems: source.textItems,
      );
    }
    if (changed) {
      _concepts[conceptId] = concept.copyWith(
        canvasCollages: canvases,
        updatedAt: DateTime.now(),
      );
    }
  }

  @override
  Future<void> assignReferenceToTab(String referenceId, String? tabId) async {
    final reference = _requireReference(referenceId);
    _validateReferenceTab(reference.conceptId, tabId);
    if (tabId != null &&
        reference.namedTabOrders.length == 1 &&
        reference.belongsToNamedTab(tabId)) {
      return;
    }
    if (tabId == null && reference.namedTabOrders.isEmpty) return;
    final destination = _references.values.where((candidate) =>
        candidate.conceptId == reference.conceptId &&
        tabId != null &&
        candidate.belongsToNamedTab(tabId) &&
        candidate.id != referenceId);
    final nextTabOrder = tabId == null || destination.isEmpty
        ? (tabId == null ? reference.tabOrder : 0)
        : destination
                .map((candidate) => candidate.tabOrder)
                .reduce((a, b) => a > b ? a : b) +
            1;
    _references[referenceId] = reference.copyWith(
      tabId: tabId,
      clearTabId: tabId == null,
      tabOrder: nextTabOrder,
    );
    await _normalizeNamedTab(reference.conceptId, reference.tabId);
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
      tabOrder: reference.tabOrder,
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
      tabOrder: reference.tabOrder,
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
      if (!reference.belongsToNamedTab(tabId)) continue;
      final memberships = Map<String, int>.of(reference.namedTabOrders)
        ..remove(tabId);
      _references[reference.id] = reference.copyWith(
        clearTabId: reference.tabId == tabId,
        namedTabOrders: memberships,
      );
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
    } else if (asset.ownerId.startsWith('concept_')) {
      _requireScopedMemoOwnerId(asset.ownerId, 'concept_');
    } else if (asset.ownerId.startsWith('template_')) {
      _requireScopedMemoOwnerId(asset.ownerId, 'template_');
    } else if (asset.ownerId != ManagedMediaAsset.globalShootMemoOwnerId) {
      throw ArgumentError('Unsupported Shoot memo asset owner ID');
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
    for (final entry in _memoTemplates.entries.toList()) {
      _memoTemplates[entry.key] = MemoTemplate(
        id: entry.value.id,
        title: entry.value.title,
        body: _withoutManagedAsset(entry.value.body, assetId),
        createdAt: entry.value.createdAt,
        updatedAt: entry.value.updatedAt,
      );
    }
    for (final entry in _conceptMemos.entries.toList()) {
      _conceptMemos[entry.key] = _withoutManagedAsset(entry.value, assetId);
    }
  }

  @override
  Future<List<MemoTemplate>> getMemoTemplates() async =>
      _memoTemplates.values.toList();

  @override
  Future<void> saveMemoTemplate(MemoTemplate template) async {
    _validateMemoMedia(template.body, 'template_${template.id}');
    final old = _memoTemplates[template.id];
    _memoTemplates[template.id] = MemoTemplate(
      id: template.id,
      title: template.title.trim(),
      body: _cleanMemo(template.body),
      createdAt: template.createdAt,
      updatedAt: template.updatedAt,
    );
    if (old != null) await _cleanupUnusedMemoAssets(_memoAssetIds(old.body));
  }

  @override
  Future<void> deleteMemoTemplate(String templateId) async {
    final template = _memoTemplates.remove(templateId);
    if (template != null) {
      await _cleanupUnusedMemoAssets(_memoAssetIds(template.body));
    }
  }

  @override
  Future<ShootMemo> getConceptMemo(String conceptId) async {
    _requireConcept(conceptId);
    return _conceptMemos[conceptId] ?? ShootMemo(blocks: const []);
  }

  @override
  Stream<ShootMemo> watchConceptMemo(String conceptId) {
    _requireConcept(conceptId);
    final changes = _conceptMemoChanges.putIfAbsent(
      conceptId,
      () => StreamController<ShootMemo>.broadcast(),
    );
    late StreamController<ShootMemo> controller;
    StreamSubscription<ShootMemo>? subscription;
    controller = StreamController<ShootMemo>(
      onListen: () {
        subscription =
            changes.stream.listen(controller.add, onError: controller.addError);
        controller.add(_conceptMemos[conceptId] ?? ShootMemo(blocks: const []));
      },
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> saveConceptMemo(String conceptId, ShootMemo memo) async {
    _requireConcept(conceptId);
    _validateMemoMedia(memo, 'concept_$conceptId');
    final old = _conceptMemos[conceptId];
    _conceptMemos[conceptId] = _cleanMemo(memo);
    _conceptMemoChanges[conceptId]?.add(_conceptMemos[conceptId]!);
    if (old != null) await _cleanupUnusedMemoAssets(_memoAssetIds(old));
  }

  @override
  Future<void> insertMemoTemplates(
      String conceptId, List<String> templateIds) async {
    _requireConcept(conceptId);
    final blocks = (await getConceptMemo(conceptId)).blocks.toList();
    const uuid = Uuid();
    for (final id in templateIds) {
      final template = _memoTemplates[id];
      if (template == null) throw StateError('Unknown memo template');
      blocks.add(ShootMemoBlock.paragraph(
        id: uuid.v4(),
        text: template.title.trim(),
        bold: true,
      ));
      for (final block in template.body.blocks) {
        if (block.type != ShootMemoBlockType.image &&
            block.text.trim().isEmpty) {
          continue;
        }
        blocks.add(_copyMemoBlock(block, uuid.v4()));
      }
    }
    await saveConceptMemo(conceptId, ShootMemo(blocks: blocks));
  }

  @override
  Future<List<ChecklistTemplate>> getChecklistTemplates() async =>
      _checklistTemplates.values.toList();

  @override
  Future<void> saveChecklistTemplate(ChecklistTemplate template) async {
    _checklistTemplates[template.id] = ChecklistTemplate(
      id: template.id,
      text: template.text.trim(),
      createdAt: template.createdAt,
      updatedAt: template.updatedAt,
    );
  }

  @override
  Future<void> deleteChecklistTemplate(String templateId) async {
    _checklistTemplates.remove(templateId);
  }

  @override
  Future<List<ConceptChecklistItem>> getConceptChecklist(
      String conceptId) async {
    _requireConcept(conceptId);
    final result = _checklistItems.values
        .where((item) => item.conceptId == conceptId)
        .toList();
    result.sort((a, b) => a.order.compareTo(b.order));
    return result;
  }

  @override
  Future<void> saveConceptChecklistItem(ConceptChecklistItem item) async {
    _requireConcept(item.conceptId);
    final old = _checklistItems[item.id];
    if (old != null && old.conceptId != item.conceptId) {
      throw ArgumentError('Checklist item cannot change Concept');
    }
    _checklistItems[item.id] = item;
  }

  @override
  Future<void> deleteConceptChecklistItem(String itemId) async {
    _checklistItems.remove(itemId);
  }

  @override
  Future<void> insertChecklistTemplates(
      String conceptId, List<String> templateIds) async {
    _requireConcept(conceptId);
    final existing = await getConceptChecklist(conceptId);
    final templates = <ChecklistTemplate>[];
    final seen = <String>{};
    for (final id in templateIds) {
      if (!seen.add(id)) continue;
      final template = _checklistTemplates[id];
      if (template == null) throw StateError('Unknown checklist template');
      templates.add(template);
    }
    const uuid = Uuid();
    var order = existing.length;
    for (final template in templates) {
      await saveConceptChecklistItem(ConceptChecklistItem(
        id: uuid.v4(),
        conceptId: conceptId,
        text: template.text.trim(),
        order: order++,
      ));
    }
  }

  Set<String> _memoAssetIds(ShootMemo value) => value.blocks
      .map((block) => block.imageSource)
      .whereType<MemoImageSource>()
      .where((source) => source.type == MemoImageSourceType.managedMedia)
      .map((source) => source.sourceId)
      .toSet();

  void _validateMemoMedia(ShootMemo value, String expectedOwnerId) {
    for (final assetId in _memoAssetIds(value)) {
      final asset = _assets[assetId];
      if (asset == null ||
          asset.owner != ManagedMediaOwner.shootMemo ||
          asset.ownerId.isEmpty) {
        throw ArgumentError('Memo image must reference available memo media');
      }
    }
  }

  void _requireScopedMemoOwnerId(String value, String prefix) {
    final id = value.substring(prefix.length).trim();
    if (id.isEmpty || id.contains('/') || id.contains('\\')) {
      throw ArgumentError.value(value, 'ownerId', 'Invalid scoped memo owner');
    }
  }

  Future<void> _cleanupUnusedMemoAssets(Set<String> candidates) async {
    for (final id in candidates) {
      final used = _memoAssetIds(_memo).contains(id) ||
          _memoTemplates.values
              .any((value) => _memoAssetIds(value.body).contains(id)) ||
          _conceptMemos.values
              .any((value) => _memoAssetIds(value).contains(id));
      if (!used) _assets.remove(id);
    }
  }

  ShootMemo _cleanMemo(ShootMemo memo) => ShootMemo(
      blocks: memo.blocks.where((block) =>
          block.type == ShootMemoBlockType.image ||
          block.text.trim().isNotEmpty));

  ShootMemo _withoutManagedAsset(ShootMemo memo, String assetId) => ShootMemo(
      blocks: memo.blocks.where((block) =>
          block.imageSource?.sourceId != assetId ||
          block.imageSource?.type != MemoImageSourceType.managedMedia));

  ShootMemoBlock _copyMemoBlock(ShootMemoBlock block, String id) {
    if (block.type == ShootMemoBlockType.image) {
      return ShootMemoBlock.image(id: id, imageSource: block.imageSource!);
    }
    if (block.type == ShootMemoBlockType.list) {
      return ShootMemoBlock.list(id: id, text: block.text, bold: block.bold);
    }
    return ShootMemoBlock.paragraph(id: id, text: block.text, bold: block.bold);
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

  String _requireNamedTabKey(String conceptId, String tabKey) {
    if (!tabKey.startsWith('tab:') || tabKey.length == 4) {
      throw ArgumentError.value(tabKey, 'tabKey', 'Unknown Concept tab key');
    }
    final tabId = tabKey.substring(4);
    _validateReferenceTab(conceptId, tabId);
    return tabId;
  }

  void _validateCompleteReferenceOrder(
    List<ConceptReference> current,
    List<String> orderedReferenceIds,
  ) {
    final expected = current.map((reference) => reference.id).toSet();
    final supplied = orderedReferenceIds.toSet();
    if (supplied.length != orderedReferenceIds.length ||
        supplied.length != expected.length ||
        !supplied.containsAll(expected)) {
      throw ArgumentError(
        'orderedReferenceIds must be a complete duplicate-free tab order',
      );
    }
  }

  List<ConceptReference> _requireTransferReferences(
    String conceptId,
    List<String> orderedReferenceIds,
  ) {
    _requireConcept(conceptId);
    if (orderedReferenceIds.toSet().length != orderedReferenceIds.length) {
      throw ArgumentError('Transfer reference IDs must be unique');
    }
    return <ConceptReference>[
      for (final id in orderedReferenceIds)
        _requireReference(id).conceptId == conceptId
            ? _requireReference(id)
            : throw ArgumentError('Transferred reference belongs elsewhere'),
    ];
  }

  Future<void> _normalizeNamedTab(String conceptId, String? tabId) async {
    if (tabId == null) return;
    final references = _references.values
        .where((reference) =>
            reference.conceptId == conceptId &&
            reference.belongsToNamedTab(tabId))
        .toList()
      ..sort(
          (a, b) => a.namedTabOrder(tabId).compareTo(b.namedTabOrder(tabId)));
    for (var index = 0; index < references.length; index++) {
      final reference = references[index];
      _references[reference.id] = reference.copyWith(
        namedTabOrders: <String, int>{
          ...reference.namedTabOrders,
          tabId: index,
        },
      );
    }
  }

  Future<void> _normalizeAll(String conceptId) async {
    final references = _references.values
        .where((reference) => reference.conceptId == conceptId)
        .toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    for (var index = 0; index < references.length; index++) {
      final reference = references[index];
      _references[reference.id] = reference.copyWith(order: index);
    }
  }

  Future<void> _normalizeTodos(String conceptId) async {
    final todos = _todos.values
        .where((todo) => todo.conceptId == conceptId)
        .toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    for (var index = 0; index < todos.length; index++) {
      final todo = todos[index];
      _todos[todo.id] = todo.copyWith(order: index);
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
    if (!reference.belongsToNamedTab(tabId)) {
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
