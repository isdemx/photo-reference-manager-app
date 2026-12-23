/// Storage names and IDs reserved before the Concept domain models land.
///
/// This file intentionally contains no Hive adapters. C02 owns the concrete
/// entities and C03 owns adapter registration/opening. Keeping the registry
/// separate lets those tasks extend storage without accidentally changing the
/// wire format of the existing Photo, Folder, or Collage models.
library;

/// Hive type IDs already used by the released application.
abstract final class LegacyHiveTypeIds {
  static const int category = 0;
  static const int folder = 1;
  static const int photo = 2;
  static const int tag = 3;
  static const int userSettings = 4;
  static const int collage = 100;
  static const int collageItem = 101;
  static const int collageViewZoneEntry = 102;
  static const int collageDrawingStroke = 103;
  static const int collageTextItem = 104;
  static const int tagCategory = 200;

  static const Set<int> all = <int>{
    category,
    folder,
    photo,
    tag,
    userSettings,
    collage,
    collageItem,
    collageViewZoneEntry,
    collageDrawingStroke,
    collageTextItem,
    tagCategory,
  };
}

/// Hive IDs reserved exclusively for the Concept sprint.
///
/// Hive type IDs are part of the on-disk format: once C02 generates an
/// adapter with one of these values, it must never be reassigned. The range
/// stays below Hive's 224 custom-type limit and starts after the currently
/// released high-water mark (200).
abstract final class ConceptHiveTypeIds {
  static const int concept = 201;
  static const int conceptReference = 202;
  static const int conceptTab = 203;
  static const int conceptTodo = 204;
  static const int canvasDocument = 205;
  static const int canvasInstance = 206;
  static const int shootMemo = 207;
  static const int shootMemoBlock = 208;
  static const int managedMediaAsset = 209;
  static const int cameraPreferences = 210;
  static const int memoTemplate = 211;
  static const int checklistTemplate = 212;
  static const int conceptChecklistItem = 213;

  static const Set<int> all = <int>{
    concept,
    conceptReference,
    conceptTab,
    conceptTodo,
    canvasDocument,
    canvasInstance,
    shootMemo,
    shootMemoBlock,
    managedMediaAsset,
    cameraPreferences,
    memoTemplate,
    checklistTemplate,
    conceptChecklistItem,
  };
}

/// New box names. Existing box names deliberately remain untouched.
abstract final class ConceptHiveBoxes {
  static const String concepts = 'concepts';
  static const String conceptReferences = 'concept_references';
  static const String conceptTabs = 'concept_tabs';
  static const String conceptTodos = 'concept_todos';
  static const String canvasDocuments = 'canvas_documents';
  static const String canvasInstances = 'canvas_instances';
  static const String shootMemo = 'shoot_memo';
  static const String managedMediaAssets = 'managed_media_assets';
  static const String cameraPreferences = 'camera_preferences';
  static const String memoTemplates = 'memo_templates';
  static const String checklistTemplates = 'memo_checklist_templates';
  static const String conceptChecklistItems = 'concept_memo_checklist_items';

  /// Deterministic bootstrap order for C03. Adapters must be registered first.
  static const List<String> bootstrapOrder = <String>[
    concepts,
    conceptReferences,
    conceptTabs,
    conceptTodos,
    canvasDocuments,
    canvasInstances,
    shootMemo,
    managedMediaAssets,
    cameraPreferences,
    memoTemplates,
    checklistTemplates,
    conceptChecklistItems,
  ];
}

/// Files not represented by [Photo] live below a single backup-managed root.
///
/// `relativePath` is persisted by C03. Never persist an absolute Documents
/// path: restoring on another device would make it invalid. The path embeds
/// the owner type and owner ID so cleanup can inspect an asset's lifecycle
/// without guessing from its filename.
abstract final class ManagedMediaLayout {
  static const String rootDirectoryName = 'managed_media';
  static const String versionDirectoryName = 'v1';
  static const String conceptCoverOwner = 'concept_cover';
  static const String shootMemoOwner = 'shoot_memo';

  static const Set<String> supportedOwners = <String>{
    conceptCoverOwner,
    shootMemoOwner,
  };

  static String relativeDirectory({
    required String ownerType,
    required String ownerId,
  }) {
    _validateOwner(ownerType, ownerId);
    return '$rootDirectoryName/$versionDirectoryName/$ownerType/$ownerId';
  }

  static String relativePath({
    required String ownerType,
    required String ownerId,
    required String assetId,
    required String extension,
  }) {
    _validateOwner(ownerType, ownerId);
    _validatePathSegment(assetId, 'assetId');
    final normalizedExtension = extension.startsWith('.')
        ? extension.substring(1).toLowerCase()
        : extension.toLowerCase();
    _validatePathSegment(normalizedExtension, 'extension');
    return '${relativeDirectory(ownerType: ownerType, ownerId: ownerId)}/'
        '$assetId.$normalizedExtension';
  }

  /// Accept only paths emitted by this contract; this prevents a stale or
  /// corrupted record from making cleanup escape the managed-media root.
  static bool isOwnedRelativePath(String value) {
    final parts = value.split('/');
    return parts.length == 5 &&
        parts[0] == rootDirectoryName &&
        parts[1] == versionDirectoryName &&
        supportedOwners.contains(parts[2]) &&
        _isSafeSegment(parts[3]) &&
        _isSafeFileName(parts[4]);
  }

  static void _validateOwner(String ownerType, String ownerId) {
    if (!supportedOwners.contains(ownerType)) {
      throw ArgumentError.value(ownerType, 'ownerType', 'Unsupported owner');
    }
    _validatePathSegment(ownerId, 'ownerId');
  }

  static void _validatePathSegment(String value, String name) {
    if (!_isSafeSegment(value)) {
      throw ArgumentError.value(value, name, 'Must be one safe path segment');
    }
  }

  static bool _isSafeSegment(String value) =>
      value.isNotEmpty &&
      value != '.' &&
      value != '..' &&
      !value.contains('/') &&
      !value.contains('\\');

  static bool _isSafeFileName(String value) =>
      _isSafeSegment(value) && value.contains('.') && !value.endsWith('.');
}
