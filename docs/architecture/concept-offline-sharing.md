# Concept: offline package sharing

**Status:** discovery and architecture contract. This document describes the
first offline exchange feature for `Concept`. It does not authorise an
implementation yet.

## Goal

A person can export one Concept and send it through an ordinary system channel
(for example AirDrop, Telegram or Files) without Refma needing an account,
network connection or its own messaging service. A receiving Refma can import
the package and either create, update, or safely compare a Concept.

This is a reusable package mechanism, not a one-off ZIP format: future
shareable entities may use the same envelope and import pipeline.

## Product principles

1. **Use the operating system as the courier.** Export opens the native share
   sheet. Import is available both by opening a registered Refma package from
   another app and by an explicit `Import Concept…` action in Refma. Refma
   must not implement a message inbox or ask users to find messages inside the
   app.
2. **Never mutate silently.** Every import has a review screen that identifies
   the source, package version, intended target and the changes that will be
   made. Corrupt, unsupported or conflicting packages do not partially alter
   local data.
3. **Names are presentation, not identity.** File names, titles and timestamps
   never decide whether two Concepts or media items are the same.
4. **A Concept is imported atomically.** Either its domain records and media
   references are committed together, or the application leaves the library as
   it was before import.

## Recommended first user flow

### Export

From a Concept, the person selects **Share Concept**. Refma creates a package
in temporary storage and invokes the platform share sheet. The person chooses
Telegram, AirDrop, Files, email, or another available destination. The
temporary export is not itself a permanent library item.

The share sheet sends one package file. Refma must not promise that a target
application will attach its own generated caption, preselect a recipient, or
deliver a file and a companion link as one atomic message: these behaviours
belong to the receiving application and differ by platform/version.

The package filename itself is therefore the dependable context shown in a
chat, for example `Portrait-study--2026-10-25.refma-concept`. The export
completion view can offer a separate **Copy install link** action for a
recipient without Refma, but that link is not part of the normal installed-app
import flow.

### Receive

A Refma package declares a dedicated extension and platform document type. A
tap on the package in Files, Telegram, AirDrop, or a compatible app opens
Refma at an **Import Concept** review screen. The same screen is reachable via
`Import Concept…` inside Refma, so the flow also works when automatic handoff
is unavailable.

The review screen must say one of:

| Package state | Default action |
| --- | --- |
| Unknown Concept identity | Create a new local Concept. |
| Known identity; local version equals package base | Update the existing Concept. |
| Known identity; local version differs from package base | Compare and resolve conflict; never overwrite automatically. |
| Malformed, incompatible, or integrity failure | Reject without importing. |

The receiver can always choose **Create a copy** instead of updating an
existing Concept. A copied Concept receives new local identity and no longer
participates in a future return-trip merge with the original.

### Supported delivery channels

The package is deliberately transport-neutral, but Refma should promote only
channels that can actually carry an arbitrary document. The first release
should make the native share sheet the single export UI and test the following
targets on supported OS versions.

| Channel | Use for Concept package | Notes |
| --- | --- | --- |
| Telegram | Yes | Supports document files of arbitrary type. On receipt, download the file and use the document share/open action to hand it to Refma. |
| AirDrop / Files | Yes | Best same-Apple-device flow; a registered document type lets Files open the package in Refma. |
| Email / Messages | Yes, validate per client | Generic attachment-capable couriers are suitable; import still starts by sharing/opening the received file in Refma. |
| Android local file transfer / Files | Yes | Use the Android document/open intent path, then the same Refma review screen. |
| Instagram Direct | No | It is not a reliable arbitrary-document transport. A link to a cloud-hosted package would require internet and contradict the offline package goal. Instagram can be used only to send an install link or an explanatory preview, not the package itself. |

WhatsApp, Signal and other messengers may be added only after device testing
confirms that they preserve the custom extension/MIME type and expose a usable
open/share action. They must not receive a special Refma-specific export
screen before that validation.

### Recipient without Refma

If the receiver does not have Refma, an unknown package cannot reliably take
them to an app store by itself. The sender may copy and send a companion
install link, which opens the platform store when Refma is absent. After
installation, the receiver returns to the original message and opens that
same package in Refma. This fallback must be phrased as **Install Refma**, not
**Open in Refma**, because it does not carry the package into the app.

## Package contract

The package should be a versioned archive, for example `*.refma-concept`, with
a small manifest plus payload directories. The extension is a UX contract; the
manifest is the data contract.

```
manifest.json
concept.json
changes.json              # optional in the first snapshot-only release
media/<content-hash>.<extension>
```

The manifest needs at least:

- package format version and minimum compatible app version;
- immutable `conceptId` and the export's `revisionId`;
- optional `baseRevisionId` when the package returns edits to an earlier export;
- creation time, exporter display label and an optional human-readable title;
- every media payload's content hash, byte size and MIME type;
- checksums for the manifest/domain payloads; and
- an explicit declaration of the package's scope and capabilities.

The import process validates archive paths, size/count limits, hashes and
schema before decoding files or opening a write transaction. It stages all
files under application-controlled temporary storage, then moves or records
them only after validation succeeds.

## Identity and media ownership

Every persistent domain entity must carry a stable opaque ID. In particular:
`Concept`, references, tabs, memo blocks, checklist items, Canvas instances,
and media assets need IDs independent of their Hive keys, order, title, or
path. The current Concept product model already treats a reference as a link
to a `Photo`; the share contract must preserve that distinction.

Media deduplication uses a cryptographic hash of the exact bytes, plus byte
size and MIME metadata. It does not use file name, local path, EXIF identifiers
or a device-specific Photo-library identifier.

| Incoming media case | Required behaviour |
| --- | --- |
| A local managed asset has the same verified content hash | Reuse the local bytes and add the required domain link. |
| Hash is absent locally | Store one managed copy and record its ownership/reference count. |
| Same displayed filename, different verified hash | Store separately; names may be disambiguated only for display. |
| Same stable media ID, different verified bytes | Treat as an integrity or merge conflict. Do not overwrite either file. |

Importing a Concept may create normal Refma gallery photos only if the product
explicitly promises that behaviour. That policy is separate from package
deduplication. References should point at the resolved local asset record; they
must not depend on an imported archive remaining on disk.

### Current Refma fit (validated 2026-10-25)

The current domain model already uses `String` IDs generated with UUID v4 for
Concepts and several related records. `ConceptReference` is its own entity with
its own ID and links to a `Photo`; it is not a second copy of a photo. The
storage contract also distinguishes Gallery files in `photos/` from
Concept-owned files in `managed_media/`.

That is a useful starting point, but it is not yet sufficient for sharing:

- existing IDs must be retained in an update/return package and regenerated in
  a deliberate `Create a copy` import;
- current `createdAt`/`updatedAt` values are not a conflict protocol and must
  not be used as the only merge decision;
- the model has no confirmed persistent content hash or Concept revision
  lineage, so both need a dedicated representation and migration plan; and
- the existing backup ZIP validation is relevant precedent for staging and
  archive-path safety, but package import must not reuse backup/restore's
  replacement semantics.

## Return trip and merge model

The desired first collaboration case is serial hand-off: an owner exports a
Concept, a collaborator adds material, and returns it. The returned package
keeps the original `conceptId`, identifies the received revision as
`baseRevisionId`, and carries a new `revisionId`.

On return:

1. If the local Concept is still at `baseRevisionId`, Refma can apply the
   return as an update after the review screen.
2. If both sides changed since the base, Refma performs a three-way comparison:
   base, local, and incoming.
3. Non-overlapping additions can be proposed together. Any two edits to the
   same scalar field, deletion-versus-edit, reordering collision, or same-ID
   media mismatch requires a visible choice.
4. The original local data and the incoming staged package remain recoverable
   until the user confirms the merged result.

The MVP deliberately does **not** claim real-time collaboration or automatic
concurrent conflict resolution. It should support a snapshot round trip first.
Operation logs, vector clocks, CRDTs and automatic list/order merges are
later-level features only when collaborative editing becomes a demonstrated
need.

## Import decisions that require an explicit product choice

1. **Gallery policy:** should package media also appear as normal photos in the
   global Refma library, or stay private to the Concept unless the user chooses
   to add it? The current Concept overview distinguishes ordinary `Photo`
   references from Concept-owned managed media, so this must be precise.
2. **Default on return:** should a compatible return package default to
   `Update`, or to `Review changes` with no preselected destructive action?
3. **Who can update:** may any received package claim an existing Concept ID,
   or should only packages carrying a locally recorded hand-off relationship be
   offered the update path?
4. **Copy semantics:** when the receiver chooses `Create a copy`, should media
   remain deduplicated but domain IDs be regenerated? Recommended: yes.
5. **Trust and privacy:** is the package encrypted/signed in the first release,
   or is it explicitly portable plaintext with a clear warning? Integrity
   checks are required in either case; authenticity is a separate promise.
6. **Deletion:** does a returned package ever express deletion? Recommended
   MVP: no destructive remote delete; it is shown as a proposed change only.

## Non-negotiable edge cases

- importing the same package twice must be idempotent or clearly report that
  the revision is already present;
- an interrupted import must not leave half-created Concepts or orphan files;
- an archive may contain malicious traversal paths, huge files, zip bombs,
  unsupported MIME types or invalid images; reject safely before persistence;
- a package from a newer format must explain that it cannot be imported rather
  than guessing at fields;
- removed references must not delete a shared Gallery photo or an asset still
  referenced by another Concept;
- low disk space, missing permissions and failed image decoding need recoverable
  errors and cleanup of staging data;
- every import/update needs an undo or retained pre-import snapshot strategy;
- the system must work while fully offline, including desktop-to-mobile
  transfer through a third-party courier.

## Staged delivery

1. **Export/import snapshot:** one Concept, its required assets, registered
   package type, native share sheet, explicit import action, validation and
   `Create new` only.
2. **Deduplicated import:** content-addressed media store and idempotent
   re-import of the exact same package.
3. **Serial return trip:** base revision, update eligibility and a review
   screen for compatible returns.
4. **Conflict-aware merge:** three-way comparison and per-conflict choices.
5. **Only if needed:** richer collaboration semantics, package encryption or
   signatures, and sharing of other Refma entity types.

## Open technical validation

Before implementation, validate the exact Android and iOS registration and
handoff behaviour on supported OS versions, including cold-start import,
multi-file sharing, Files/AirDrop delivery, backgrounding during import and
desktop platform equivalents. The UI may differ by platform, but all paths
must converge on the same validated import transaction.
