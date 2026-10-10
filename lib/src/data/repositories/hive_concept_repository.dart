import 'dart:async';
import 'dart:io';

import 'package:hive/hive.dart';
import 'package:path/path.dart' as p;
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_deletion_observer.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// Persistent C03 implementation of the C02 aggregate contract.
///
/// References remain small links to source [Photo] IDs. This repository never
/// imports the Photo model and therefore has no code path that can delete a
/// shared Photo or its Gallery file.
class HiveConceptRepository
    implements ConceptRepository, PhotoDeletionObserver {
  HiveConceptRepository({
    required this.concepts,
    required this.references,
    required this.tabs,
    required this.todos,
    required this.documents,
    required this.instances,
    required this.memo,
    required this.assets,
    required this.lifecycle,
    this.documentsDirectory,
    this.beforePhotoDeletionCompletion,
    this.beforeManagedMediaDeletion,
    this.beforeMemoAssetCleanupRecheck,
    this.photoExists,
  });

  final Box<Concept> concepts;
  final Box<ConceptReference> references;
  final Box<ConceptTab> tabs;
  final Box<ConceptTodo> todos;
  final Box<CanvasDocument> documents;
  final Box<CanvasInstance> instances;
  final Box<ShootMemo> memo;
  final Box<ManagedMediaAsset> assets;

  /// Small durable outbox for cross-aggregate Photo deletion intents.
  final Box<dynamic> lifecycle;

  /// Needed only when C03 owns lifecycle cleanup for cover/memo-only files.
  /// Leaving it null is useful for pure Hive tests and never removes a file.
  final Directory? documentsDirectory;
  final Future<void> Function(String photoId)? beforePhotoDeletionCompletion;

  /// Test seam for filesystem failures. Production leaves this null; it also
  /// makes the memo cleanup outbox behaviour independently testable.
  final Future<void> Function(ManagedMediaAsset asset)?
      beforeManagedMediaDeletion;

  /// Test seam for a save racing with obsolete memo-media cleanup.
  final Future<void> Function(String assetId)? beforeMemoAssetCleanupRecheck;

  /// A constant-time Gallery lookup supplied by app bootstrap. It avoids
  /// hydrating every Photo merely to resolve a manual Photo cover after restart.
  final bool Function(String photoId)? photoExists;

  final Set<String> _knownAvailablePhotoIds = <String>{};
  final Set<String> _unavailablePhotoIds = <String>{};
  Future<void> _memoMutationTail = Future<void>.value();
  Future<void> _canvasMutationTail = Future<void>.value();
  static const String _memoKey = 'global';
  static const String _photoDeletionIntentPrefix = 'photo_deletion_intent:';
  static const String _memoAssetCleanupIntentPrefix =
      'memo_asset_cleanup_intent:';

  @override
  Future<void> saveConcept(Concept concept) async {
    final cover = concept.cover;
    if (cover.mode == ConceptCoverMode.manual) {
      _validateCoverSource(concept.id, cover.source!, cover.sourceId!);
    }
    await concepts.put(concept.id, concept);
  }

  @override
  Future<Concept?> getConcept(String conceptId) async =>
      concepts.get(conceptId);

  @override
  Future<List<Concept>> getConcepts() async => concepts.values.toList();

  @override
  Future<void> deleteConcept(String conceptId) async {
    _requireConcept(conceptId);
    final documentIds = documents.values
        .where((document) => document.conceptId == conceptId)
        .map((document) => document.id)
        .toSet();
    final ownedAssets = assets.values
        .where(
          (asset) =>
              asset.owner == ManagedMediaOwner.conceptCover &&
              asset.ownerId == conceptId,
        )
        .toList();

    await Future.wait(<Future<void>>[
      for (final reference in references.values
          .where((reference) => reference.conceptId == conceptId)
          .toList())
        references.delete(reference.id),
      for (final tab
          in tabs.values.where((tab) => tab.conceptId == conceptId).toList())
        tabs.delete(tab.id),
      for (final todo
          in todos.values.where((todo) => todo.conceptId == conceptId).toList())
        todos.delete(todo.id),
      for (final document in documents.values
          .where((document) => document.conceptId == conceptId)
          .toList())
        documents.delete(document.id),
      for (final instance in instances.values
          .where((instance) => documentIds.contains(instance.documentId))
          .toList())
        instances.delete(instance.id),
      for (final asset in ownedAssets) assets.delete(asset.id),
      concepts.delete(conceptId),
    ]);
    for (final asset in ownedAssets) {
      await _deleteAssetFileIfUnreferenced(asset);
    }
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
    await concepts.put(conceptId, concept.copyWith(cover: cover));
    final oldAssetId = concept.cover.mode == ConceptCoverMode.manual &&
            concept.cover.source == ConceptCoverSource.managedMedia
        ? concept.cover.sourceId
        : null;
    if (oldAssetId != null && oldAssetId != cover.sourceId) {
      await _cleanupUnreferencedManagedAsset(oldAssetId);
    }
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
        source: manual.source!,
        sourceId: manual.sourceId!,
      );
    }
    final first = (await getReferences(conceptId)).where(
      (reference) =>
          !reference.isOrphaned &&
          !_unavailablePhotoIds.contains(reference.photoId),
    );
    if (first.isNotEmpty) {
      return ResolvedConceptCover(
        source: ConceptCoverSource.conceptReference,
        sourceId: first.first.id,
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
    final existing = references.values.where(
      (candidate) =>
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == reference.photoId,
    );
    if (existing.isNotEmpty) {
      return existing.single;
    }
    if (references.containsKey(reference.id)) {
      throw StateError('Reference ID is already in use');
    }
    await references.put(reference.id, reference);
    return reference;
  }

  @override
  Future<List<ConceptReference>> addReferencesAtomically(
    List<ConceptReference> batch,
  ) async {
    final staged = <String, ConceptReference>{};
    final result = <ConceptReference>[];
    final linkedPhotoKeys = <String>{
      for (final value in references.values)
        '${value.conceptId}\u0000${value.photoId}',
    };
    for (final reference in batch) {
      _requireConcept(reference.conceptId);
      _validateReferenceTab(reference.conceptId, reference.tabId);
      final linkKey = '${reference.conceptId}\u0000${reference.photoId}';
      final existing = references.values
          .where((value) =>
              value.conceptId == reference.conceptId &&
              value.photoId == reference.photoId)
          .toList();
      if (existing.isNotEmpty) {
        result.add(existing.single);
        continue;
      }
      if (!linkedPhotoKeys.add(linkKey) ||
          references.containsKey(reference.id) ||
          staged.containsKey(reference.id)) {
        throw StateError('Duplicate Concept reference in batch');
      }
      staged[reference.id] = reference;
      result.add(reference);
    }
    await references.putAll(staged);
    return result;
  }

  @override
  Future<List<ConceptReference>> getReferences(String conceptId) async {
    final result = references.values
        .where((reference) => reference.conceptId == conceptId)
        .toList();
    result.sort((a, b) => a.order.compareTo(b.order));
    return result;
  }

  @override
  Future<void> updateReference(ConceptReference reference) async {
    final old = _requireReference(reference.id);
    if (old.conceptId != reference.conceptId ||
        old.photoId != reference.photoId) {
      throw ArgumentError(
        'Reference identity cannot be changed; replace orphan instead',
      );
    }
    _validateReferenceTab(reference.conceptId, reference.tabId);
    await references.put(reference.id, reference);
  }

  @override
  Future<void> removeReference(String referenceId) async {
    _requireReference(referenceId);
    final instanceIds = instances.values
        .where((instance) => instance.referenceId == referenceId)
        .map((instance) => instance.id)
        .toList();
    await Future.wait(<Future<void>>[
      references.delete(referenceId),
      for (final todo in todos.values
          .where((todo) => todo.referenceId == referenceId)
          .toList())
        todos.delete(todo.id),
      for (final instanceId in instanceIds) instances.delete(instanceId),
    ]);
  }

  @override
  Future<void> assignReferenceToTab(String referenceId, String? tabId) async {
    final reference = _requireReference(referenceId);
    _validateReferenceTab(reference.conceptId, tabId);
    await references.put(
      referenceId,
      reference.copyWith(tabId: tabId, clearTabId: tabId == null),
    );
  }

  @override
  Future<void> markPhotoOrphaned(String photoId, DateTime orphanedAt) async {
    await reportPhotoAvailability(photoId, false);
    await Future.wait(<Future<void>>[
      for (final reference in references.values
          .where((reference) => reference.photoId == photoId)
          .toList())
        references.put(
            reference.id, reference.copyWith(orphanedAt: orphanedAt)),
    ]);
  }

  @override
  Future<void> onPhotoDeleted(String photoId, DateTime deletedAt) =>
      _completePhotoDeletion(photoId, deletedAt);

  @override
  Future<void> preparePhotoDeletion(
      String photoId, DateTime requestedAt) async {
    await lifecycle.put(
      '$_photoDeletionIntentPrefix$photoId',
      requestedAt.millisecondsSinceEpoch,
    );
  }

  /// Called at app bootstrap once the legacy Photo box is open. An intent is
  /// cleared if its Photo survived; otherwise every Concept link becomes an
  /// orphan and the intent is cleared only after that durable write succeeds.
  Future<void> reconcilePendingPhotoDeletionIntents({
    required bool Function(String photoId) photoExists,
  }) async {
    final entries = lifecycle.toMap().entries.where(
          (entry) =>
              entry.key is String &&
              (entry.key as String).startsWith(_photoDeletionIntentPrefix),
        );
    for (final entry in entries) {
      final key = entry.key as String;
      final photoId = key.substring(_photoDeletionIntentPrefix.length);
      if (photoId.isEmpty) {
        await lifecycle.delete(key);
        continue;
      }
      if (photoExists(photoId)) {
        await lifecycle.delete(key);
        continue;
      }
      final timestamp = entry.value is int
          ? DateTime.fromMillisecondsSinceEpoch(entry.value as int)
          : DateTime.now();
      await markPhotoOrphaned(photoId, timestamp);
      await lifecycle.delete(key);
    }

    // Memo cleanup happens after the memo itself is durable. Failed cleanup is
    // retained as an outbox entry and retried on the next bootstrap. Never
    // delete an asset that a later memo save has referenced again.
    final memoEntries = lifecycle.toMap().entries.where(
          (entry) =>
              entry.key is String &&
              (entry.key as String).startsWith(_memoAssetCleanupIntentPrefix),
        );
    for (final entry in memoEntries) {
      final key = entry.key as String;
      final assetId = key.substring(_memoAssetCleanupIntentPrefix.length);
      if (assetId.isEmpty) {
        await lifecycle.delete(key);
        continue;
      }
      try {
        await _deleteMemoAssetIfStillUnreferenced(assetId);
        await lifecycle.delete(key);
      } catch (_) {
        // Leave the intent for the next safe retry.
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
    final duplicate = references.values.any(
      (candidate) =>
          candidate.id != referenceId &&
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == photoId,
    );
    if (duplicate) throw StateError('Photo is already linked to this Concept');
    await references.put(
      referenceId,
      ConceptReference(
        id: reference.id,
        conceptId: reference.conceptId,
        photoId: photoId,
        tabId: reference.tabId,
        order: reference.order,
        frame: reference.frame,
        note: reference.note,
      ),
    );
  }

  @override
  Future<void> replaceUnavailableReferencePhoto(
    String referenceId,
    String photoId,
  ) async {
    final reference = _requireReference(referenceId);
    final duplicate = references.values.any(
      (candidate) =>
          candidate.id != referenceId &&
          candidate.conceptId == reference.conceptId &&
          candidate.photoId == photoId,
    );
    if (duplicate) throw StateError('Photo is already linked to this Concept');
    await references.put(
      referenceId,
      ConceptReference(
        id: reference.id,
        conceptId: reference.conceptId,
        photoId: photoId,
        tabId: reference.tabId,
        order: reference.order,
        frame: reference.frame,
        note: reference.note,
      ),
    );
  }

  @override
  Future<void> saveTab(ConceptTab tab) async {
    _requireConcept(tab.conceptId);
    final old = tabs.get(tab.id);
    if (old != null && old.conceptId != tab.conceptId) {
      throw StateError('A tab cannot change Concept');
    }
    await tabs.put(tab.id, tab);
  }

  @override
  Future<List<ConceptTab>> getTabs(String conceptId) async {
    final result =
        tabs.values.where((tab) => tab.conceptId == conceptId).toList();
    result.sort((a, b) => a.order.compareTo(b.order));
    return result;
  }

  @override
  Future<void> deleteTab(String tabId) async {
    final tab = tabs.get(tabId);
    if (tab == null) throw StateError('Unknown named tab');
    final key = ConceptTabKey.named(tabId);
    final documentIds = documents.values
        .where((document) =>
            document.conceptId == tab.conceptId && document.tabKey == key)
        .map((document) => document.id)
        .toSet();
    await Future.wait(<Future<void>>[
      tabs.delete(tabId),
      for (final reference in references.values
          .where((reference) => reference.tabId == tabId)
          .toList())
        references.put(reference.id, reference.copyWith(clearTabId: true)),
      for (final documentId in documentIds) documents.delete(documentId),
      for (final instance in instances.values
          .where((instance) => documentIds.contains(instance.documentId))
          .toList())
        instances.delete(instance.id),
    ]);
    final concept = _requireConcept(tab.conceptId);
    if (concept.lastActiveTabKey == key) {
      await concepts.put(
        concept.id,
        concept.copyWith(lastActiveTabKey: ConceptTabKey.all),
      );
    }
  }

  @override
  Future<ConceptTodo> addTodo(ConceptTodo todo) async {
    final reference = _requireReference(todo.referenceId);
    if (reference.conceptId != todo.conceptId) {
      throw ArgumentError(
          'To-do and reference must belong to the same Concept');
    }
    final existing = todos.values.where(
      (candidate) =>
          candidate.conceptId == todo.conceptId &&
          candidate.referenceId == todo.referenceId,
    );
    if (existing.isNotEmpty) {
      return existing.single;
    }
    if (todos.containsKey(todo.id)) {
      throw StateError('To-do ID is already in use');
    }
    await todos.put(todo.id, todo);
    return todo;
  }

  @override
  Future<List<ConceptTodo>> getTodos(String conceptId) async {
    final result =
        todos.values.where((todo) => todo.conceptId == conceptId).toList();
    result.sort((a, b) => a.order.compareTo(b.order));
    return result;
  }

  @override
  Future<void> updateTodo(ConceptTodo todo) async {
    final old = todos.get(todo.id);
    if (old == null) throw StateError('Unknown To-do');
    if (old.conceptId != todo.conceptId ||
        old.referenceId != todo.referenceId) {
      throw ArgumentError('To-do identity cannot be changed');
    }
    await todos.put(todo.id, todo);
  }

  @override
  Future<void> saveCanvasDocument(CanvasDocument document) async {
    _requireConcept(document.conceptId);
    _validateCanvasTabKey(document.conceptId, document.tabKey);
    final duplicate = documents.values.any(
      (candidate) =>
          candidate.id != document.id &&
          candidate.conceptId == document.conceptId &&
          candidate.tabKey == document.tabKey,
    );
    if (duplicate) throw StateError('One canvas document per Concept tab');
    await documents.put(document.id, document);
  }

  @override
  Future<CanvasDocument?> getCanvasDocument(
      String conceptId, String tabKey) async {
    final candidates = documents.values.where(
      (document) =>
          document.conceptId == conceptId && document.tabKey == tabKey,
    );
    return candidates.isEmpty ? null : candidates.single;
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
        final created = CanvasDocument(
          id: documentId,
          conceptId: conceptId,
          tabKey: tabKey,
        );
        await saveCanvasDocument(created);
        return created;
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
    final document = documents.get(instance.documentId);
    if (document == null) throw StateError('Unknown canvas document');
    _validateCanvasSource(document, _requireReference(instance.referenceId));
    await instances.put(instance.id, instance);
  }

  @override
  Future<List<CanvasInstance>> getCanvasInstances(String documentId) async {
    final result = instances.values
        .where((instance) => instance.documentId == documentId)
        .toList();
    result.sort((a, b) => a.zIndex.compareTo(b.zIndex));
    return result;
  }

  @override
  Future<void> removeCanvasInstance(String instanceId) =>
      instances.delete(instanceId);

  Future<T> _serializeCanvasMutation<T>(Future<T> Function() action) {
    final result = _canvasMutationTail.then((_) => action());
    _canvasMutationTail = result.then<void>((_) {}, onError: (_, __) {});
    return result;
  }

  @override
  Future<ShootMemo> getShootMemo() async =>
      memo.get(_memoKey) ?? ShootMemo(blocks: const <ShootMemoBlock>[]);

  @override
  Stream<ShootMemo> watchShootMemo() {
    late StreamController<ShootMemo> controller;
    StreamSubscription<BoxEvent>? changes;
    final pending = <ShootMemo>[];
    var initialDelivered = false;
    String? lastFingerprint;

    void emitIfChanged(ShootMemo value) {
      final fingerprint = _memoFingerprint(value);
      if (fingerprint == lastFingerprint || controller.isClosed) return;
      lastFingerprint = fingerprint;
      controller.add(value);
    }

    controller = StreamController<ShootMemo>(
      onListen: () async {
        // Attach first, then buffer events until the initial read is emitted.
        // Thus a write concurrent with `getShootMemo()` can only result in
        // initial→newer, never newer→stale initial; equal snapshots coalesce.
        changes = memo.watch(key: _memoKey).listen(
          (event) {
            final value = event.value as ShootMemo? ??
                ShootMemo(blocks: const <ShootMemoBlock>[]);
            if (initialDelivered) {
              emitIfChanged(value);
            } else {
              pending.add(value);
            }
          },
          onError: controller.addError,
        );
        final initial = await getShootMemo();
        if (controller.isClosed) return;
        emitIfChanged(initial);
        initialDelivered = true;
        for (final value in pending) {
          emitIfChanged(value);
        }
        pending.clear();
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> saveShootMemo(ShootMemo value) =>
      _withMemoMutationLock(() async {
        for (final block in value.blocks) {
          final source = block.imageSource;
          if (source == null) continue;
          if (source.type == MemoImageSourceType.managedMedia) {
            final asset = assets.get(source.sourceId);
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
        final old = await getShootMemo();
        final previousAssetIds = _memoAssetIds(old);
        final nextAssetIds = _memoAssetIds(value);
        // This is the commit point. Anything after it is maintenance only and
        // may not turn a durable memo save into a failed UI outcome.
        await memo.put(_memoKey, value);
        for (final assetId in previousAssetIds.difference(nextAssetIds)) {
          // Cleanup runs after the commit. A later save may reuse this asset
          // before cleanup gets the same serialized mutation guard.
          unawaited(_scheduleAndTryMemoAssetCleanup(assetId));
        }
      });

  @override
  Future<void> saveManagedMediaAsset(ManagedMediaAsset asset) async {
    if (asset.owner == ManagedMediaOwner.conceptCover) {
      _requireConcept(asset.ownerId);
    } else if (asset.ownerId != ManagedMediaAsset.globalShootMemoOwnerId) {
      throw ArgumentError('Shoot memo assets must use the global owner ID');
    }
    final old = assets.get(asset.id);
    if (old != null &&
        (old.owner != asset.owner || old.ownerId != asset.ownerId)) {
      throw ArgumentError('Managed-media owner cannot be changed');
    }
    if (old != null && old.relativePath != asset.relativePath) {
      throw ArgumentError(
        'Managed-media path cannot change for an existing asset ID; '
        'create a replacement asset instead',
      );
    }
    await assets.put(asset.id, asset);
  }

  @override
  Future<List<ManagedMediaAsset>> getManagedMediaAssets() async =>
      assets.values.toList();

  @override
  Future<void> deleteManagedMediaAsset(String assetId) async {
    final asset = assets.get(assetId);
    if (asset == null) return;
    if (asset.owner == ManagedMediaOwner.shootMemo &&
        _memoAssetIds(await getShootMemo()).contains(assetId)) {
      throw StateError(
          'Cannot delete a managed asset referenced by Shoot memo');
    }
    await beforeManagedMediaDeletion?.call(asset);
    await assets.delete(assetId);
    if (asset.owner == ManagedMediaOwner.conceptCover) {
      final concept = concepts.get(asset.ownerId);
      if (concept?.cover.mode == ConceptCoverMode.manual &&
          concept?.cover.source == ConceptCoverSource.managedMedia &&
          concept?.cover.sourceId == assetId) {
        await concepts.put(
            asset.ownerId, concept!.copyWith(cover: const ConceptCover.auto()));
      }
    } else {
      final old = await getShootMemo();
      final retained = old.blocks.where((block) {
        final source = block.imageSource;
        return source?.type != MemoImageSourceType.managedMedia ||
            source?.sourceId != assetId;
      });
      await memo.put(_memoKey, ShootMemo(blocks: retained));
    }
    await _deleteAssetFileIfUnreferenced(asset);
  }

  Future<void> _completePhotoDeletion(
      String photoId, DateTime deletedAt) async {
    await beforePhotoDeletionCompletion?.call(photoId);
    await markPhotoOrphaned(photoId, deletedAt);
    await lifecycle.delete('$_photoDeletionIntentPrefix$photoId');
  }

  Future<void> _cleanupUnreferencedManagedAsset(String assetId) async {
    if (_isManagedAssetReferenced(assetId)) return;
    await deleteManagedMediaAsset(assetId);
  }

  bool _isManagedAssetReferenced(String assetId) {
    final usedByCover = concepts.values.any(
      (candidate) =>
          candidate.cover.mode == ConceptCoverMode.manual &&
          candidate.cover.source == ConceptCoverSource.managedMedia &&
          candidate.cover.sourceId == assetId,
    );
    if (usedByCover) return true;
    return _memoAssetIds(memo.get(_memoKey) ?? ShootMemo(blocks: const []))
        .contains(assetId);
  }

  Concept _requireConcept(String id) {
    final value = concepts.get(id);
    if (value == null) throw StateError('Unknown Concept');
    return value;
  }

  ConceptReference _requireReference(String id) {
    final value = references.get(id);
    if (value == null) throw StateError('Unknown Concept reference');
    return value;
  }

  void _validateReferenceTab(String conceptId, String? tabId) {
    if (tabId == null) return;
    final tab = tabs.get(tabId);
    if (tab == null || tab.conceptId != conceptId) {
      throw ArgumentError('Named tab must belong to the Concept');
    }
  }

  void _validateCanvasTabKey(String conceptId, String tabKey) {
    if (ConceptTabKey.isSystem(tabKey)) return;
    _validateReferenceTab(conceptId, tabKey.substring(4));
  }

  void _validateCanvasSource(
      CanvasDocument document, ConceptReference reference) {
    if (reference.conceptId != document.conceptId) {
      throw ArgumentError('Canvas source must belong to the document Concept');
    }
    if (document.tabKey == ConceptTabKey.all) return;
    if (document.tabKey == ConceptTabKey.todo) {
      final hasTodo = todos.values.any(
        (todo) =>
            todo.conceptId == document.conceptId &&
            todo.referenceId == reference.id,
      );
      if (!hasTodo) throw ArgumentError('To-do canvas needs a To-do reference');
      return;
    }
    if (reference.tabId != document.tabKey.substring(4)) {
      throw ArgumentError('Named-tab canvas source must belong to that tab');
    }
  }

  void _validateCoverSource(
      String conceptId, ConceptCoverSource source, String sourceId) {
    if (!_isCoverSourceAvailable(conceptId, source, sourceId)) {
      throw ArgumentError('Manual cover source is unavailable or mismatched');
    }
  }

  bool _isCoverSourceAvailable(
      String conceptId, ConceptCoverSource source, String sourceId) {
    switch (source) {
      case ConceptCoverSource.conceptReference:
        final reference = references.get(sourceId);
        return reference != null &&
            reference.conceptId == conceptId &&
            !reference.isOrphaned &&
            !_unavailablePhotoIds.contains(reference.photoId);
      case ConceptCoverSource.photo:
        final exists = photoExists?.call(sourceId) ??
            _knownAvailablePhotoIds.contains(sourceId);
        return exists && !_unavailablePhotoIds.contains(sourceId);
      case ConceptCoverSource.managedMedia:
        final asset = assets.get(sourceId);
        return asset != null &&
            asset.owner == ManagedMediaOwner.conceptCover &&
            asset.ownerId == conceptId;
    }
  }

  Set<String> _memoAssetIds(ShootMemo value) => value.blocks
      .map((block) => block.imageSource)
      .whereType<MemoImageSource>()
      .where((source) => source.type == MemoImageSourceType.managedMedia)
      .map((source) => source.sourceId)
      .toSet();

  Future<void> _scheduleAndTryMemoAssetCleanup(String assetId) async {
    try {
      await lifecycle.put(
        '$_memoAssetCleanupIntentPrefix$assetId',
        DateTime.now().millisecondsSinceEpoch,
      );
      await beforeMemoAssetCleanupRecheck?.call(assetId);
      final removed = await _deleteMemoAssetIfStillUnreferenced(assetId);
      if (!removed) {
        await lifecycle.delete('$_memoAssetCleanupIntentPrefix$assetId');
        return;
      }
      await lifecycle.delete('$_memoAssetCleanupIntentPrefix$assetId');
    } catch (_) {
      // The memo has already committed. Keep (or attempt to keep) an outbox
      // item for startup retry, but never rethrow into the editor save path.
      try {
        if (!lifecycle.containsKey('$_memoAssetCleanupIntentPrefix$assetId')) {
          await lifecycle.put(
            '$_memoAssetCleanupIntentPrefix$assetId',
            DateTime.now().millisecondsSinceEpoch,
          );
        }
      } catch (_) {
        // A broken lifecycle box cannot invalidate the committed memo.
      }
    }
  }

  /// The check and delete share the exact mutation guard used by
  /// [saveShootMemo]. A later save therefore either writes before this check
  /// (and keeps the asset), or waits until deletion is complete.
  Future<bool> _deleteMemoAssetIfStillUnreferenced(String assetId) =>
      _withMemoMutationLock(() async {
        if (_memoAssetIds(await getShootMemo()).contains(assetId)) {
          return false;
        }
        await deleteManagedMediaAsset(assetId);
        return true;
      });

  Future<T> _withMemoMutationLock<T>(Future<T> Function() operation) {
    final result = _memoMutationTail.then<T>((_) => operation());
    _memoMutationTail = result.then<void>(
      (_) {},
      onError: (_, __) {},
    );
    return result;
  }

  static String _memoFingerprint(ShootMemo value) => value.blocks.map((block) {
        final source = block.imageSource;
        return '${block.id}\u0000${block.type.index}\u0000${block.bold}'
            '\u0000${block.text}\u0000${source?.type.index}'
            '\u0000${source?.sourceId}';
      }).join('\u0001');

  Future<void> _deleteAssetFileIfUnreferenced(ManagedMediaAsset asset) async {
    final root = documentsDirectory;
    if (root == null ||
        assets.values
            .any((other) => other.relativePath == asset.relativePath)) {
      return;
    }
    if (!ManagedMediaLayout.isOwnedRelativePath(asset.relativePath)) return;
    final targetPath = p.normalize(p.join(root.path, asset.relativePath));
    if (!p.isWithin(root.absolute.path, targetPath)) return;
    final file = File(targetPath);
    if (await file.exists()) await file.delete();
  }
}
