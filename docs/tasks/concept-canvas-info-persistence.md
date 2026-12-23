# Concept Canvas persistence and inline Shoot memo

## Scope

This task covers the embedded per-tab Collage inside a Concept and desktop
editing of the Concept-local Shoot memo. It does not change standalone Collage
navigation or the mobile Shoot memo route.

## State model

Each `Concept.canvasCollages[tabKey]` is the durable snapshot for one Concept
tab. The snapshot owns the background, photo/video instances and all their
transforms, crop and visual properties, canvas pan/zoom, view zones, drawing
strokes, and text items.

An embedded Canvas has two lifecycle phases:

1. **Hydrating** — domain items are reconstructed and the saved canvas matrix
   is applied after layout. Autosave is disabled in this phase.
2. **Ready** — user mutations are debounced and serialized into the owning
   Concept. A final ready-state snapshot is handed off on disposal.

The initial snapshot signature is registered after hydration. Consequently,
layout/tutorial rebuilds do not create a false mutation and an identity matrix
can never overwrite a saved transform before restoration completes.

Shoot memo remains a Concept-local document plus preparation checklist. On
desktop the reader card switches to the complete editor in the Concept Info
column. Save returns the card to reader mode with the saved data; Cancel
returns without saving. On mobile, Edit continues to open the existing
full-screen route.

## UX

- Reopening a Concept/tab restores the exact saved Canvas zoom, pan, item
  transforms, crop/filter/video state, drawings, text, view zones, and
  background.
- The Canvas remains interactive immediately after restoration.
- Desktop Shoot memo editing stays inside Concept Info and uses the column's
  full width and the inspector's existing scrolling surface.
- Inline editor offers explicit Cancel and Save actions and retains all
  template, media, text, and checklist controls.
- Mobile Shoot memo navigation and editor layout are unchanged.

## Acceptance criteria

1. A saved embedded Canvas is not autosaved until its saved transform has been
   restored.
2. Reopening a Concept restores non-default canvas scale/translation and all
   item transforms; it does not reset to minimum zoom.
3. Early framework rebuilds during hydration cannot overwrite the durable
   snapshot.
4. A transform-only user change schedules embedded autosave once the Canvas is
   ready, and disposal sends the final ready snapshot.
5. Standalone Collage continues using its existing save and restore flow.
6. On desktop, `Edit` in Shoot memo replaces the reader contents with the full
   editor inside Concept Info; no route/dialog is pushed.
7. Saving inline persists the memo/checklist and returns to the refreshed
   reader. Cancel returns to the reader without persisting changes.
8. Mobile `Edit` still pushes the full-screen Shoot memo editor.
9. Domain/storage and widget regression tests cover embedded snapshot fields,
   hydration-safe restore, inline edit/save/cancel, and mobile route behavior.
