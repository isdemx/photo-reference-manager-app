# Concept: storage and migration contract (C01)

**Status:** implementation contract for C02–C03. It reserves storage only; it
does not add a domain object, adapter, UI, or camera behaviour.

## Current inventory

| Area | Current contract | C01 decision |
| --- | --- | --- |
| Hive type IDs | Category 0, Folder 1, Photo 2, Tag 3, UserSettings 4, Collage family 100–104, TagCategory 200 | Concept uses only 201–210, recorded in `ConceptHiveTypeIds`. |
| Hive boxes | `tags`, `categories`, `folders`, `photos`, `collages`, `tag_categories` | No old box is renamed, repurposed, or rewritten. New box names are reserved in `ConceptHiveBoxes`. |
| Bootstrap | `main.dart` registers adapters before opening the six existing boxes | C03 registers all Concept adapters before opening `ConceptHiveBoxes.bootstrapOrder`; old boxes keep their current opening sequence. |
| Gallery media | `Photo.isStoredInApp` files live in Documents/`photos/` | Concept never writes to `photos/` unless C15 explicitly creates a normal Refma Photo. |
| Backup / restore | Hive files plus Documents/`photos/`; restore is a full replacement snapshot | Documents/`managed_media/` is a second managed root and is included by the backup contract from C01 onward. |

## Reserved data layout

The full IDs and box names live in
`lib/src/storage/concept_storage_contract.dart`. These IDs are part of the
persisted Hive wire format: once an adapter is generated, its ID cannot change.
All proposed IDs (201–210) are unique, do not overlap released IDs, and remain
below Hive's custom type-ID ceiling.

`managed_media/v1/<owner-type>/<owner-id>/<asset-id>.<extension>` is the only
managed-media layout. Current owner types are:

* `concept_cover` — an import used only as a Concept cover;
* `shoot_memo` — an import used only by the global Shoot memo.

The persisted value is always the relative path. C03 resolves it against the
application Documents directory and accepts it for deletion only if it passes
`ManagedMediaLayout.isOwnedRelativePath`. This prevents a corrupt record from
deleting arbitrary media. C03's asset record is the ownership authority; a
file may be removed only after its owner record has been removed in the same
operation and no remaining asset record refers to it.

## Upgrade and bootstrap sequence

1. Preserve all existing Hive files and `photos/` exactly as they are.
2. Register existing adapters, then all C02 Concept adapters, idempotently.
3. Open existing boxes exactly as now, then open the reserved Concept boxes in
   `ConceptHiveBoxes.bootstrapOrder`.
4. Run an idempotent storage migration marker only after every required box is
   open. A fresh install creates empty Concept boxes; an old install receives
   empty boxes and no rewritten `Photo`, `Folder`, or `Collage` values.
5. If opening a new Concept box or migration fails, surface startup recovery
   without truncating any old box. Do not attempt a best-effort migration of
   `Photo.folderIds` into Concepts.

The marker's exact version and mutation code belong to C03 because they depend
on the final C02 adapters. C01 intentionally does not create empty boxes: doing
so before typed adapters exist would create an unsafe, untyped bootstrap path.

## Backup and restore contract

Backup includes all `.hive` / `.lock` files plus both managed roots:

* `photos/` — existing Gallery-owned media;
* `managed_media/` — cover-only and memo-only assets.

Restore is an atomic replacement as far as the current filesystem flow allows:
the backup snapshot replaces both roots together with Hive. Thus restoring an
old backup that has no `managed_media/` also removes managed-only assets from
the current installation, matching the established snapshot semantics. A
failed restore copies the prior snapshot back.

Before extraction, every ZIP entry is normalized to `/` separators and must be
one of: a root-level `*.hive` or `*.lock` file, `photos/**`, or
`managed_media/**`. Absolute paths, Windows volume paths, empty segments,
`.`/`..` segments, unknown roots, and non-file/non-directory archive entries
are rejected. Extraction also verifies the final normalized filesystem path is
within the restore staging directory before writing it.

C03 must add a manifest/lifecycle test for cover-only and memo-only assets.
It must not infer ownership from a filename and must never delete source
`Photo` files through Concept cleanup.

## C01 verification

`test/concept_storage_contract_test.dart` verifies that all reserved IDs and
box names are unique, managed paths are owner-scoped and safe, and an existing
Hive database containing Photo/Folder/Collage values reopens unchanged.
`test/backup_payload_test.dart` verifies that backup includes both media roots,
restore replaces both roots, an old backup removes current managed-only media,
a forced apply failure rolls both roots back, and malicious ZIP entries are
rejected before extraction. These are migration regression tests: no Concept
adapter is required to prove the old wire formats survive this reservation
step.
