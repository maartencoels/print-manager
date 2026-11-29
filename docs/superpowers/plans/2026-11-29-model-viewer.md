# Large 3D Viewer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Double-clicking a model opens a large interactive 3D viewer in the middle panel, with properties staying on the right, Back / Esc to return and ← / → to step through models.

**Architecture:** `AppState` gets a "viewer" mode holding the shown model and the ordered list it was opened from. `BrowserScreen` swaps the middle panel's grid / search for a `LargeModelViewer` (header + the existing WebView preview via `server.viewerUri`). `DetailsPane` hides its own small 3D preview while the large viewer shows that model.

**Tech Stack:** Flutter (macOS), existing `WebPreviewBuilder` / `LocalServer.viewerUri`, `ViewerUnavailable`.

**Spec:** `docs/superpowers/specs/2026-11-29-model-viewer-design.md` (requires `2026-11-29-ui-fixes` — 3MF through the `mesh` route, `ActionToolbar` — and works with the file-organizing multi-selection if present).

## Global Constraints

- Only model kinds open the viewer: `FileKind.stl`, `FileKind.threeMf`.
- At most one WebView 3D viewer on screen: while the large viewer is open, the details pane shows the model's thumbnail, not its 3D toggle.
- Esc and ← / → must work even when the WebView has keyboard focus; header buttons always work.
- Position text exactly `'$i of $n'` (1-based).
- Full suite green after each task (`flutter test`, with the `DEVELOPER_DIR` / `xcrun` workaround).

## Review Focus

1. **The shown model disappears** (trashed / moved via the organizer, or removed by a refresh) → viewer closes back to the grid with no selection, no crash. Test in Task 1.
2. **Opened from search, then the query changes** → viewer stays on its stored list (it doesn't re-read live results); Back returns to the current search results. Test in Task 1.
3. **Single model in the list** → ← / → are no-ops and buttons disabled; position `'1 of 1'`. Test in Task 2.
4. **Server not ready / failed when opening** → large area shows "starting" text, or `ViewerUnavailable` with Retry. Test in Task 2.
5. **Esc while the search field has text** → existing Esc (clear search) must not fire while the viewer is open; Esc closes the viewer first. Test in Task 3.

---

### Task 1: Viewer mode in AppState

**Files:**
- Modify: `lib/app/app_state.dart`
- Test: create `test/app/viewer_state_test.dart`

**Interfaces:**
- Produces in `AppState`:
  - `String? get viewerPath`, `List<String> get viewerList`, `int get viewerIndex`, `bool get viewerOpen`.
  - `void openViewer(String path, List<String> fromOrdered)` — keeps only model paths of `fromOrdered` (looked up in `db`), sets selection to `path`.
  - `void viewerStep(int delta)` — clamps (no wrap), selection follows.
  - `void closeViewer()` — selection stays on the shown model.
  - `openFolder` closes the viewer. On index changes (`_invalidate`), if `viewerPath` is no longer in `db`, close and clear selection; drop vanished entries from `viewerList`.
- [ ] **Step 1: Failing tests:** open filters non-models and sets selection; step forward / back clamps at ends; close keeps selection; `openFolder` closes; vanished model closes (Review Focus 1); list is a snapshot — changing `query` afterwards doesn't change `viewerList` (Review Focus 2).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: viewer mode state`

---

### Task 2: LargeModelViewer widget and screen wiring

**Files:**
- Create: `lib/ui/large_model_viewer.dart`
- Modify: `lib/ui/browser_screen.dart`, `lib/ui/entry_grid.dart`, `lib/ui/search_results.dart`, `lib/ui/details_pane.dart`, `lib/ui/previews/model_preview.dart`
- Test: create `test/ui/large_model_viewer_test.dart`; extend `test/ui/details_pane_test.dart`

**Interfaces:**
- Consumes: Task 1 state; `ValueListenable<ServerStatus>`, `WebPreviewBuilder`, `ViewerUnavailable`, `ActionToolbar`.
- Produces: `LargeModelViewer({required AppState state, required ValueListenable<ServerStatus> server, VoidCallback? onRetry, required WebPreviewBuilder webPreview, required Widget actions})`. Header (key `viewer-header`): Back button (key `viewer-back`, tooltip "Back"), model name, position `'$i of $n'` (key `viewer-position`), previous / next buttons (keys `viewer-prev`, `viewer-next`, disabled at the ends), then `actions` (the `ActionToolbar`). Body: `webPreview(server.viewerUri(path))` keyed by path when ready; `'Starting viewer…'` while starting; `ViewerUnavailable` with Retry when failed.
- Grid cards and search rows: double-click on a model → `state.openViewer(path, <visible ordered paths>)`. `BrowserScreen` shows `LargeModelViewer` in place of grid / search while `viewerOpen`.
- `ModelPreview` gets `bool allow3d = true`; `DetailsPane` passes `allow3d: !(state.viewerOpen && state.viewerPath == entry.path)` (thumbnail only, no toggle).
- [ ] **Step 1: Failing tests:** double-click a model card shows `viewer-header` and the fake web preview text `'WEB <viewerUri>'`; double-click a folder still opens the folder; position text `'2 of 3'`; next / prev buttons step and update the details pane name; single model → `'1 of 1'` and both buttons disabled (Review Focus 3); server starting → `'Starting viewer…'`, failed → Retry calls `onRetry` (Review Focus 4); details pane has no `toggle-3d` while the large viewer shows that model.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: large 3D viewer in the middle panel`

---

### Task 3: Keyboard: Esc, ←, → (also from inside the WebView)

**Files:**
- Modify: `lib/ui/browser_screen.dart`, `assets/viewer/viewer.js`, `lib/ui/previews/web_preview.dart`, `lib/ui/large_model_viewer.dart`
- Test: extend `test/ui/large_model_viewer_test.dart`

**Interfaces:**
- Produces: screen shortcuts while `viewerOpen`: Esc → `closeViewer` (takes precedence over clear-search), ← / → → `viewerStep(∓1)`; when not open, existing Esc behaviour unchanged. WebView key bridge: `viewer.js` listens for `keydown` of `Escape`, `ArrowLeft`, `ArrowRight` and posts the key name to a JavaScript channel `PrintBrowserKeys` *(call: OrbitControls doesn't use these keys by default; set `controls.listenToKeyEvents` off)*; `typedef WebPreviewBuilder = Widget Function(Uri uri, {void Function(String key)? onKey});` (update every builder and test fake), and `defaultWebPreview` registers the channel with `addJavaScriptChannel('PrintBrowserKeys', …)` and forwards `message.message` to `onKey`. After closing, the closed model's card is scrolled into view in the grid (`Scrollable.ensureVisible` on its key).
- [ ] **Step 1: Failing tests:** Esc closes the viewer and leaves the search text untouched (Review Focus 5); Esc with viewer closed still clears search; ← / → step; a fake `webPreview` that exposes `onKey` — calling it with `'ArrowRight'` steps, `'Escape'` closes.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: viewer keyboard navigation`

---

### Task 4: Manual check in the real app

- [ ] Run the app. Check by hand: double-click an STL and a Bambu 3MF; orbit / zoom / pan; ← / → and Esc after clicking into the 3D view; opening from search; Back scrolls the model's card into view; properties on the right follow the shown model; Open in the header opens the slicer.
- [ ] Report anything that didn't work; don't claim done without it.
