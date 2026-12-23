# SD task — iOS Photo Editor: Lightroom-style full-screen workflow

**Owner:** Software Development  
**Platform:** iOS only  
**Status:** implemented, pending device visual QA  
**Reference:** user screenshots from 2026-10-10; Lightroom mobile interaction pattern.

## Problem

The current mobile editor reserves most of the screen for permanent controls and
keeps the crop frame visible at all times. The image becomes too small to judge
or manipulate. macOS already has an appropriate sidebar workflow and must not
change.

## Scope

1. Keep the edited photo fitted to the full available iOS canvas. Pinch zoom and
   drag remain available while tools and overlays are open.
2. Replace the large permanent bottom panel with a compact horizontal tool rail:
   Colors, Crop, Histogram, Info, Save as, Overwrite.
3. Colors opens a bounded, vertically scrollable floating panel above the image.
4. Crop alone shows the crop frame and a floating transform strip with rotate
   left/right and horizontal/vertical flip.
5. Histogram toggles a floating panel at the top of the photo.
6. Info opens a bounded, scrollable panel containing comment, current metadata,
   tags, add-to-folder, compression (when applicable), and delete.
7. Save as and Overwrite execute directly from the end of the tool rail.
8. Keep the existing desktop/macOS sidebar and the existing video editor layout.
9. Keep slider thumbs synchronous with touch input; coalesce expensive photo
   redraws to the display frame and defer histogram recomputation until input
   settles.
10. Add a small magnetic neutral zone and one iOS haptic selection tick when a
    slider crosses its zero/neutral value.
11. A canvas tap toggles a photo-only mode that hides and restores all editor
    chrome without losing the selected tool or edits.
12. Histogram is a compact translucent Colors overlay toggled beside Reset; it
    is not a standalone bottom tool.
13. Reserve canvas space above the Crop transform strip so it never covers the
    crop frame or photo edge.

## Acceptance criteria

- On iPhone portrait, no editing panel permanently reduces the photo to a small
  thumbnail.
- Pinch and pan continue to work with Colors, Histogram, or Info visible.
- The crop mask/grid/handles are invisible until Crop is selected and return when
  Crop is selected without recreating or losing the editor state.
- Colors and Info panels never exceed the available canvas and their contents
  scroll vertically.
- Histogram is independent from Colors and reflects current adjustments.
- Save as and Overwrite remain reachable by horizontal scrolling on narrow
  devices and use the existing save pipeline.
- Android and macOS continue using their previous layouts.
- Flutter analysis introduces no new warnings/errors; relevant tests pass.

## QA matrix

- iPhone SE-size portrait and a modern large iPhone portrait.
- Portrait and landscape source images; zoomed and panned states.
- Open/dismiss each tool twice; move between Colors and Crop.
- Rotate/flip, crop, then Save as; repeat with Overwrite.
- Long filename, multiple tags, comment keyboard open, and compressible file.
- macOS smoke test: sidebar, histogram, transforms, save buttons unchanged.
