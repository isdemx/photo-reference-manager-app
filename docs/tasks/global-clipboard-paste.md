# Global clipboard paste

## Goal

On desktop, Refma handles the platform paste shortcut while its window is
active. Clipboard media follows the existing desktop file-import path; canvas
destinations retain their existing default placement rules.

## Scope

- `Command+V` on macOS and `Control+V` on Windows/Linux are handled when the
  focused control is not an editable text input.
- Clipboard images and file-backed media supported by the existing desktop
  importer are saved through the same validation/storage flow as dragged
  files. An ordinary screen imports them to the global library.
- An active Collage receives imported media through its existing imported-photo
  handler. A Concept canvas therefore adds media to the library, the Concept
  references, and the embedded canvas; a standalone Collage adds media with
  the same default layout used for desktop drag-and-drop.
- Clipboard plain text is ignored outside a canvas. A focused standalone or
  Concept Collage canvas creates one text item at the canvas's existing default
  placement, with the pasted text as its value.

## Non-goals

- No cursor-relative placement, clipboard inbox, sharing/versioning work, or
  new media model.
- No override of native paste inside `TextField`, the collage text editor, or
  any other active editable control.

## Acceptance criteria

1. Pasting a clipboard image on an ordinary desktop screen imports it to the
   global library once.
2. Pasting on a Concept canvas uses the existing Concept reference and canvas
   import callbacks; pasting on a standalone Collage uses its existing
   drag-and-drop-equivalent handler.
3. Pasting text creates a canvas text object only while a Collage canvas is
   active; text is ignored on ordinary and Concept-detail screens.
4. The global shortcut returns unhandled for an active editable input so native
   text paste continues to work.
5. Clipboard reads and source conversion are isolated behind a service so
   routing is widget-testable without a real system clipboard.

## Platform note

`super_clipboard` normalizes native clipboard images to PNG on desktop.
File-URI clipboard entries are passed through the existing file import
validation. The first build may need the package's native support artifacts.
