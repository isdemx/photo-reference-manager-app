# SD task — Desktop Video Editor: unified monochrome sidebar and filmstrip

**Owner:** Software Development  
**Platform:** macOS/desktop wide layout  
**Status:** ready for development  
**Product decision:** the photo and video editors keep one shared desktop shell and one resizable sidebar. Playback has one control surface; trim, adjustments, metadata, and export live in the sidebar.

## Problem

The desktop video editor currently places a compact linear trim control, media
metadata, export chips, comment, and actions into the shared edit sidebar, but
the information hierarchy is weak and much of the canvas can look unused. A
concept redesign accidentally widened the video inspector and duplicated
playback controls. That would break consistency with the photo editor and make
two timelines appear authoritative.

The redesigned video editor must reuse the photo editor's existing
`ResizableEditSidebar` (224–336 px), make the video itself the dominant canvas
content, provide a technically real frame filmstrip, and keep a restrained
black-and-white visual language. Color is reserved for controls where hue
communicates a value and for destructive feedback.

## Product goals

1. Make the current frame large enough to judge without changing the shared
   photo/video editor shell.
2. Make seeking and trimming understandable through real video frames.
3. Remove duplicate playback/scrubbing affordances.
4. Give video the subset of photo adjustments that has a truthful live preview
   and exported result.
5. Preserve fast access to export, metadata, comment, tags, folders, and delete.

## Non-goals

- No multitrack timeline, clips, transitions, filters, LUTs, keyframes, text, or
  audio editing.
- No histogram for video.
- No standalone wide video dashboard and no new sidebar width model.
- No redesign of the iOS/mobile editor in this task.
- No blue/cyan brand accent in video editor controls.
- No second scrubber beneath the main video preview.

## Required desktop layout

### Shared shell

- Keep the current `PhotoEditorOverlay`, macOS top bar, canvas/sidebar split,
  and `ResizableEditSidebar`.
- Sidebar maximum width remains 336 px; minimum remains 224 px.
- The main canvas contains a centered `AspectRatio` video at the largest size
  available with black letterboxing where needed. It must not create padding
  intended only to imitate a separate dashboard.
- Clicking the video or its centered overlay toggles play/pause.
- On pointer hover, the canvas may expose volume and fullscreen actions in the
  lower-right corner. These controls must not include another seek track.

### Sidebar information architecture

Use one continuous scrollable panel with the existing `CONTROLS` label,
hairline separators, compact spacing, and no large floating cards.

Order:

1. Trim
2. Adjust
3. Export
4. Existing compact media information
5. Comment
6. Existing tags/folder/delete actions
7. Cut Video / Save as New File

## Interaction specification

### 1. Trim filmstrip

- Replace the plain line in the desktop sidebar with 7–8 sampled frames across
  the full source duration. Choose the count from available width so frames
  cover the strip without gaps.
- Use `VideoThumbnailCache.getOrCreate(timeMs: ...)`; do not decode frames on
  the UI isolate and do not create a second cache.
- Load asynchronously. Before frames arrive, show neutral skeleton cells that
  retain the final filmstrip height and never shift the layout.
- Individual thumbnail failures show a dark neutral cell; other frames remain
  usable. A total failure falls back to the existing plain trim track.
- The selected interval is indicated with a light/white outline and two white
  in/out handles. Outside-range frames are dimmed.
- A thin white playhead shows the current position. Clicking or dragging within
  the strip seeks the existing `VideoPlayerController`.
- Dragging the in/out handles updates `_trimStartFrac` / `_trimEndFrac` and must
  preserve the existing minimum valid range of 200 ms.
- Show current position at the lower left and total duration at the lower
  right. Format as `mm:ss`, or `h:mm:ss` when duration is at least one hour.
- Do not show a play button below the filmstrip. Play/pause belongs to the video
  canvas only.
- The playhead and video position are one shared state. Seeking, playback ticks,
  and trim-handle movement must never maintain independent positions.

### 2. Video adjustments

Expose only these photo-editor concepts:

- Exposure
- Contrast
- Highlights
- Shadows
- Saturation
- Temperature

Rules:

- Defaults are zero and Reset returns all six values to zero.
- Controls use the same compact slider component, numeric conventions, neutral
  snap, and keyboard/accessibility behavior as the photo editor.
- Exposure, Contrast, Highlights, and Shadows are grayscale.
- Only Saturation may use a restrained desaturated spectrum track.
- Only Temperature may use a restrained cool-to-warm track.
- Every adjustment must affect both the live video preview and exported file.
  Shipping a control that affects only one path is prohibited.
- Preview may be GPU-approximated for responsiveness, but export mappings must
  be deterministic and visual differences at reference points must be covered
  by tests. Document any unavoidable approximation.
- `Cut Video` remains stream-copy trim and does not bake adjustments. When any
  adjustment is non-zero, the UI must make clear that `Save as New File` is the
  action that renders them.

### 3. Export

- Preserve the existing values and behavior: quality Balanced/Small/Tiny;
  resolution Original/1080p/720p/480p; frame rate Keep/30/24; audio Keep/Mute.
- Replace free-floating chips with compact monochrome segmented rows/dropdowns
  that work at both 224 px and 336 px.
- Selected segments use a light neutral fill and dark text, not a color accent.
- Keep the estimated output size visible near the Export heading.
- Existing export progress, cancellation-by-closing restrictions, errors, and
  generated `Photo` behavior remain intact.

### 4. Metadata and actions

- Reuse `EditMediaInfo`; do not create a thumbnail/header card in the sidebar.
- Keep the one-line Comment field.
- Reuse existing tag, add-to-folder, and delete actions. Delete remains red;
  ordinary icons remain monochrome.
- `Cut Video` is a neutral outlined secondary action.
- `Save as New File` is the primary action with light/white fill and dark text.
- No blue/cyan accent may appear in the video editor except inside meaningful
  Saturation/Temperature gradients; delete red remains allowed.

## States and failure behavior

- Loading video: retain the existing progress state and do not start filmstrip
  generation until duration is known.
- Missing/unreadable video: retain the current unavailable/error message and
  disable trim, adjustments, and export actions.
- Filmstrip loading/failure must not block playback or export.
- While dragging a trim handle, playback pauses. If the current position falls
  outside the new range, clamp and seek it into the range.
- Playback stops at the trim end and does not silently jump to a second state.
- Export failure leaves all settings and trim boundaries intact for retry.
- Closing the editor discards unsaved video adjustments, consistent with the
  existing photo editor behavior.

## Accessibility and input

- All icon-only actions require tooltips/semantic labels.
- Interactive targets are at least 28×28 logical px on desktop.
- Sliders and segmented controls support keyboard focus.
- Filmstrip contrast and handles must remain understandable without color.
- Do not use hue alone to communicate selection or trim boundaries.

## Engineering work packages

### SD-1 — Filmstrip generation and timeline widget

- Add a reusable desktop filmstrip timeline widget separated from
  `PhotoEditorOverlay`.
- Sample/cache frames, render loading/failure states, playhead, dimmed tails,
  and draggable in/out handles.
- Add widget/unit tests for sampling timestamps, seeking, range clamping,
  handle behavior, narrow widths, and partial thumbnail failure.
- Integrate only through a small callback/value API; do not own a video player.

### SD-2 — Video adjustment preview/export pipeline

- Introduce a typed six-value video adjustment model with neutral/reset helpers.
- Reuse the photo editor's established UI ranges where compatible.
- Implement a responsive preview transform and a deterministic FFmpeg filter
  chain for export.
- Ensure export combines adjustment filters with scale and FPS filters in a
  stable order and escapes arguments safely.
- Add unit/golden-style reference tests for neutral output, each control's
  direction, combined filters, filter ordering, and command construction.

### SD-3 — Desktop editor integration and visual system

- Integrate SD-1 and SD-2 into the existing shared 224–336 px sidebar.
- Remove the obsolete histogram-unavailable copy and the old plain video
  control row on desktop.
- Keep one playback affordance on the canvas and no second scrubber.
- Recompose Adjust, Export, media info, comment, and actions in the specified
  order and monochrome styling.
- Preserve current mobile/bottom layout unless explicitly required for build
  compatibility.
- Add widget tests for sidebar width extremes, section order, monochrome
  selection states, absence of duplicate scrubbers/play buttons, and unchanged
  photo-editor behavior.

## Acceptance criteria

- At desktop widths, photo and video still use the same resizable sidebar and
  its measured width remains within 224–336 px.
- The video occupies the available canvas and preserves its aspect ratio.
- Exactly one seek/trim surface exists: the sidebar filmstrip. The canvas has
  play/pause but no seek bar.
- The filmstrip displays sampled cached frames, remains usable while frames are
  loading or partially failing, and stays synchronized with playback.
- All six adjustments have visible preview impact and are present in the
  exported video; neutral settings do not add unnecessary adjustment filters.
- Export combinations (trim, resize, FPS, mute/keep audio, quality, and visual
  adjustments) continue to work.
- Video editor UI is monochrome except Saturation/Temperature gradients, video
  pixels, and destructive red.
- At 224 px no control is clipped horizontally; at 336 px the layout does not
  expand into dashboard-sized cards.
- Photo editor desktop layout and behavior remain unchanged.
- `flutter analyze` introduces no new issues and all relevant tests pass.

## Product review verdict

**Ready for dev.** The feature solves a clear usability problem and reuses
existing architecture and thumbnail infrastructure. No product-blocking gaps
remain after establishing one authoritative timeline, strict preview/export
parity for adjustments, monochrome color rules, failure behavior, and explicit
desktop-only scope. The main residual risk is preview/export color parity; the
pipeline task must prove reference mappings before UI integration is considered
complete.
