# UI fixes batch — Design

Date: 2026-11-29
Status: approved 2026-11-29
Part 1 of 3 (then `2026-11-29-file-organizing-design.md`, then
`2026-11-29-model-viewer-design.md`).

## Intent

Polish and bug fixes from the user's first hands-on use of the app, before it
grows into a file organizer. Small, independent changes.

## Changes

1. **Folder info when nothing is selected.** With no selection, the details
   pane shows the currently open folder exactly as it would show that folder
   if it were selected (preview, file count, path, project override controls,
   README / model list for projects). This replaces "Select a file or folder".
   For the root folder the override controls are hidden. Selecting an item
   still shows that item; clearing the selection (opening a folder) goes back
   to the folder.
2. **Action toolbar above the grid.** Open, Show in Finder and Copy move from
   the details pane to a toolbar at the top of the middle panel, next to the
   existing Up / folder name / Include subfolders controls. They act on the
   selection, or on the open folder when nothing is selected. The details pane
   no longer has these buttons. The per-model Open buttons in a project's
   "Model files" list stay. Exception (user request 2026-11-30): for model
   files (STL, 3MF) the details pane keeps an Open button next to the 3D
   toggle. The toolbar is shown in the search view too
   (acting on the selected result). *(Builder may choose icons with tooltips
   or text buttons; keep it compact.)*
3. **Tree follows the middle panel.** Whenever `currentFolder` changes (double
   click in the grid, Up, opening a search result, the tree itself), the tree
   expands every ancestor of that folder and scrolls the row into view. Manual
   collapse by the user is respected until the next navigation. If the folder
   is a `part` folder (not shown in the tree), its nearest shown ancestor is
   highlighted instead.
6. **Resizable panes.** Draggable dividers between tree / middle and middle /
   details. Sensible min widths (tree ≥ 160, details ≥ 260, middle keeps
   ≥ 300). Widths are saved in `Settings` (not the cache) and restored on
   launch.
7. **3MF in the 3D viewer.** The bundled three.js `3MFLoader` fails on
   Bambu/Prusa files whose objects live in separate model parts
   (`undefined is not an object (evaluating 'objectData['mesh']')`). Fix: the
   local server gets a `mesh` endpoint (same token and root checks as `file`)
   that runs the existing Dart `readThreeMfMesh` off the UI isolate and
   returns a binary STL. The viewer loads `.3mf` files through that endpoint
   with `STLLoader`; `.stl` stays as is. The vendored `3MFLoader.js` is
   removed. Add a test with a Bambu-style fixture (components referencing
   `3D/Objects/*.model`) if one isn't there already.
8. **Remove Zip.** Delete the Zip button, `FileActions.zipFolder` and its
   helpers, `pickDesktopDirectory` / `pickZipDestination` plumbing and the
   related tests. The `archive` package stays (the 3MF reader uses it).

## Approaches (for 7)

- **(a) Convert to STL in Dart — chosen.** Reuses the parser that already
  handles every 3MF in the collection for thumbnails; one viewer code path.
  Loses 3MF colours, which the failing files don't render today anyway.
- **(b) Patch the vendored three.js loader** to resolve production-extension
  components. Keeps colours, but means maintaining changes in fragile vendored
  code. Rejected.

## Non-goals

Anything from the file-organizing or model-viewer designs.

## Spec updates

Update `2026-11-29-print-browser-design.md`: drop Zip from Goals and Actions,
and note that the app is now an organizer (see the file-organizing design).
