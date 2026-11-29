# Large 3D viewer — Design

Date: 2026-11-29
Status: approved 2026-11-29
Part 3 of 3. Builds on the UI fixes batch (3MF goes through the STL `mesh`
endpoint, action toolbar exists).

## Intent

The 260 px preview in the details pane is too small to inspect a model. A
double click on a model should open it large, the way a double click opens a
folder.

## Behaviour

- **Open:** double click on an `.stl` / `.3mf` card in the grid, or on a model
  result in search, replaces the middle panel's grid with a large interactive
  viewer (the same three.js page, orbit / zoom / pan). The tree stays on the
  left and the details pane stays on the right, showing that model's
  properties (without its own small 3D view, to avoid two WebViews).
- **Header bar** over the viewer: Back button, the model's name, position
  ("3 of 12"), previous / next buttons, and the action toolbar (Open, Show in
  Finder, Copy) acting on the shown model.
- **Leave:** Back button or Esc returns to the grid (or search results) with
  the shown model selected and scrolled into view. Opening a folder in the
  tree also leaves the viewer.
- **Step:** ← / → (and the buttons) go to the previous / next model in the
  list the viewer was opened from (the grid's current entries, respecting
  Include subfolders and filters, or the search results), skipping non-models.
  The selection follows.
- **Viewer unavailable** (server failed): show the existing
  ViewerUnavailable message with Retry in the large area.
- Double click on other file types keeps doing nothing new (folders still
  open; Open stays in the toolbar).
- The small "3D" toggle in the details pane stays for quick looks when the
  large viewer isn't open.

## Approaches

- **Viewer as a middle-panel mode — chosen.** Fits the three-pane layout, keeps
  properties visible, and one WebView at a time.
- **Separate window.** Needs multi-window support in Flutter macOS (still
  awkward) and would hide the properties context. Rejected.
- **Full-screen overlay over all panes.** Hides properties, which the user
  wanted to keep. Rejected.

## Left to the builder

- Where the "viewer open" state lives (AppState field is natural) and how
  keyboard focus is handled so ← / → / Esc work while the WebView is shown
  (the WebView may swallow keys; header buttons must work regardless).
- Header layout details and icons.
- Whether to reuse the WebView instance when stepping or rebuild it per model.

## Non-goals

Measuring, slicing, colours, multiple models side by side.
