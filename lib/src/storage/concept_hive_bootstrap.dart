import 'dart:io';

import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/data/adapters/concept_hive_adapters.dart';
import 'package:photographers_reference_app/src/data/repositories/hive_concept_repository.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// C03 bootstrap is deliberately additive: it never opens, rewrites, or
/// migrates a legacy Photo/Folder/Collage box. Safe to call for a second Flutter
/// engine after its own Hive initialization.
void registerConceptHiveAdapters() {
  _register(ConceptAdapter());
  _register(ConceptReferenceAdapter());
  _register(ConceptTabAdapter());
  _register(ConceptTodoAdapter());
  _register(CanvasDocumentAdapter());
  _register(CanvasInstanceAdapter());
  _register(ShootMemoAdapter());
  _register(ShootMemoBlockAdapter());
  _register(ManagedMediaAssetAdapter());
}

void _register<T>(TypeAdapter<T> adapter) {
  if (!Hive.isAdapterRegistered(adapter.typeId)) {
    Hive.registerAdapter<T>(adapter);
  }
}

/// Opens every C03 box after the legacy app bootstrap has opened its own
/// stable boxes. Camera preferences intentionally use primitive maps in their
/// own dynamic box: C13 can evolve user lens/format presets without coupling
/// them to a Concept or changing legacy Photo/Folder/Collage storage.
Future<void> openConceptHiveBoxes() async {
  await Hive.openBox<Concept>(ConceptHiveBoxes.concepts);
  await Hive.openBox<ConceptReference>(ConceptHiveBoxes.conceptReferences);
  await Hive.openBox<ConceptTab>(ConceptHiveBoxes.conceptTabs);
  await Hive.openBox<ConceptTodo>(ConceptHiveBoxes.conceptTodos);
  await Hive.openBox<CanvasDocument>(ConceptHiveBoxes.canvasDocuments);
  await Hive.openBox<CanvasInstance>(ConceptHiveBoxes.canvasInstances);
  await Hive.openBox<ShootMemo>(ConceptHiveBoxes.shootMemo);
  await Hive.openBox<ManagedMediaAsset>(ConceptHiveBoxes.managedMediaAssets);
  final cameraPreferences =
      await Hive.openBox<dynamic>(ConceptHiveBoxes.cameraPreferences);
  // The marker proves every Concept box opened successfully. It intentionally
  // lives in a new box, so upgrading never rewrites legacy records.
  if (!cameraPreferences.containsKey(_storageVersionKey)) {
    await cameraPreferences.put(_storageVersionKey, _storageVersion);
  }
}

const String _storageVersionKey = 'concept_storage_schema_version';
const int _storageVersion = 1;

/// The sole app-level construction point for durable Concept storage. Keeping
/// it next to box bootstrap prevents future UI work from accidentally falling
/// back to the in-memory repository.
HiveConceptRepository createHiveConceptRepository({
  required Directory documentsDirectory,
  bool Function(String photoId)? photoExists,
}) =>
    HiveConceptRepository(
      concepts: Hive.box<Concept>(ConceptHiveBoxes.concepts),
      references:
          Hive.box<ConceptReference>(ConceptHiveBoxes.conceptReferences),
      tabs: Hive.box<ConceptTab>(ConceptHiveBoxes.conceptTabs),
      todos: Hive.box<ConceptTodo>(ConceptHiveBoxes.conceptTodos),
      documents: Hive.box<CanvasDocument>(ConceptHiveBoxes.canvasDocuments),
      instances: Hive.box<CanvasInstance>(ConceptHiveBoxes.canvasInstances),
      memo: Hive.box<ShootMemo>(ConceptHiveBoxes.shootMemo),
      assets: Hive.box<ManagedMediaAsset>(
        ConceptHiveBoxes.managedMediaAssets,
      ),
      lifecycle: Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences),
      documentsDirectory: documentsDirectory,
      photoExists: photoExists,
    );
