# File Organizing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn Print Browser into an organizer: multi-select, copy / paste through the macOS pasteboard, move to Trash, rename, new folder, and in-app drag and drop, with every change applied on disk and the index kept in step.

**Architecture:** A pure-`dart:io` `FileOperations` service does the disk work (tested against temp directories) and reports which folders it touched and which paths moved. An `OperationQueue` runs one operation at a time off the UI isolate's critical path, exposes progress and cancel, and afterwards asks `AppState` to refresh touched folders through the existing `Indexer.refreshFolder`, re-key project overrides and fix navigation / selection. UI pieces (shortcuts, toolbar, context menus, drag and drop, dialogs) all call the same `AppState` entry points.

**Tech Stack:** Flutter (macOS), Dart `dart:io`, Flutter `Draggable` / `DragTarget`, method channel `print_browser/native` (Swift `FileManager.trashItem`, `NSPasteboard`).

**Spec:** `docs/superpowers/specs/2026-11-29-file-organizing-design.md` (builds on `2026-11-29-ui-fixes-design.md`, which must be implemented first: `ActionToolbar`, `AppState.detailsPath`, tree follows open folder, Zip removed).

## Global Constraints

- No operation writes outside `AppState.root`; destinations must be the root or inside it. Sources outside the root are only read (copied in, never moved or deleted).
- ⌥⌘V "Move here" moves only sources inside the root; sources outside the root are copied instead.
- Delete = macOS Trash only (`FileManager.trashItem`). No permanent delete. "Replace" trashes the existing item first.
- Clash naming: Keep Both → `name 2.ext`, `name 3.ext`, …; paste into the item's own folder → `name copy.ext`, then `name copy 2.ext`, … (Finder style; folder names have no extension).
- New folder name: `untitled folder`, then `untitled folder 2`, …
- Rename rejects: empty / whitespace-only, containing `/`, starting with `.` *(call: would hide the item)*, or an existing sibling name (case-only change of the same item is allowed).
- Blocked (no-op with a message, never an error dialog): operating on the root; moving / copying a folder into itself or a descendant; moving onto the item's current parent.
- Hidden names (`isHiddenName`) travel with folder copies / moves, are never shown, never offered as clashes; hidden top-level pasteboard items are skipped.
- One operation at a time (FIFO). Copies show progress and can be cancelled; cancel removes the partially copied current item and keeps finished ones.
- Drag and drop is inside the app only. Drop = move; ⌥ held at drop = copy.
- No undo, no file watcher.
- Full suite green after every task (`flutter test`, with the `DEVELOPER_DIR` / `xcrun` workaround from project memory).

## Review Focus

1. **Moving the open folder (or one of its ancestors)** → `currentFolder` follows to the new path; trashing it → navigate to the nearest existing ancestor. Test in Task 4.
2. **Same-name clash between a file and a folder** (dropping file `Proj` onto a folder already holding folder `Proj`) → treated as a clash like any other; Replace trashes the folder. Test in Task 2.
3. **Case-only rename on the case-insensitive APFS volume** (`foo.stl` → `Foo.stl`) → succeeds, and `exists` checks don't mistake the item for a clash with itself. Test in Task 2.
4. **Folder copy hitting an unreadable file midway** → that copy's partial target is removed, the other items continue, the error lists the failed item, index refreshed. Test in Task 2.
5. **Pasteboard holding non-file content** (text copied in another app) → Paste is disabled / does nothing, no error. Test in Task 3.

---

### Task 1: Multi-selection in AppState and the grid

**Files:**
- Modify: `lib/app/app_state.dart`
- Modify: `lib/ui/entry_grid.dart`, `lib/ui/search_results.dart`, `lib/ui/details_pane.dart`, `lib/ui/action_toolbar.dart`
- Test: create `test/app/selection_test.dart`; extend `test/ui/browser_screen_test.dart`

**Interfaces:**
- Produces in `AppState`:
  - `Set<String> get selection` (unmodifiable, insertion order), `String? get selectedPath` (the single selected path when `selection.length == 1`, else null — keeps existing callers working).
  - `void select(String? path)` (replace; null clears), `void toggleSelect(String path)`, `void selectRange(String path, List<String> ordered)` (from the anchor to `path` in `ordered`; no anchor → like `select`), `void selectAll(List<String> ordered)`, `void clearSelection()`.
  - `List<String> get actionTargets` → `selection` if non-empty, else `[currentFolder]` (empty if null).
  - `openFolder` and `setQuery` clear the selection.
- Grid / search gestures: tap → `select`; ⌘-tap → `toggleSelect`; ⇧-tap → `selectRange(path, visiblePaths)`; tap on empty grid space → `clearSelection`; ⌘A (screen shortcut, ignored while a text field has focus) → `selectAll(visible)`.
- Details pane: when `selection.length > 1` shows `"N items selected"` and the combined size of the file entries (`'$n items selected'`, key `multi-summary`). Toolbar actions use `actionTargets` (Open opens each; Copy copies all; Show in Finder reveals each).

- [ ] **Step 1: Failing tests** — `selection_test.dart`: toggle adds/removes; range from anchor forward and backward; range without anchor = single; `selectedPath` null for 2+; `openFolder` clears; `actionTargets` falls back to current folder. Widget tests: ⌘-click two cards → both bordered + `find.text('2 items selected')`; ⇧-click selects the run between; click empty space clears; ⌘A selects all visible.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Read modifier keys with `HardwareKeyboard.instance.isMetaPressed / isShiftPressed` in the tap handlers.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: multi-selection`

---

### Task 2: FileOperations service

**Files:**
- Create: `lib/organize/file_operations.dart`, `lib/organize/names.dart`
- Test: create `test/organize/file_operations_test.dart`, `test/organize/names_test.dart`

**Interfaces:**
- Produces (`names.dart`):
  - `String numberedName(String name, int n)` → `"name n.ext"` (`n ≥ 2`; folders / dotless: `"name n"`).
  - `String copyName(String name, int n)` → `n == 1 ? "name copy.ext" : "name copy n.ext"`.
  - `String? validateNewName(String name)` → null when ok, else the message: `'Name can’t be empty'`, `'Name can’t contain “/”'`, `'Name can’t start with “.”'`.
- Produces (`file_operations.dart`):
  - `enum ClashAction { keepBoth, replace, skip }`
  - `typedef ClashResolver = Future<({ClashAction action, bool applyToAll})> Function(String name, {required bool isFolder, required bool more});` (`more` = further items remain → show "Apply to all").
  - `typedef Trasher = Future<void> Function(List<String> paths);`
  - `class CancelToken { bool get cancelled; void cancel(); }`
  - `class OpProgress { final int done, total; final String? current; }`
  - `class OpResult { final Set<String> touched; final Map<String, String> moved; final List<String> created; final List<String> trashed; final List<({String path, String message})> errors; bool get ok; }` — `touched` = parent folders whose direct children changed (sources' parents and destination); `moved` old → new path for moves / renames; `created` = new top-level paths (copies, new folder).
  - `class FileOperations({required String root, required Trasher trash})` with:
    - `Future<OpResult> copy(List<String> sources, String destDir, {required ClashResolver onClash, CancelToken? cancel, void Function(OpProgress)? onProgress})`
    - `Future<OpResult> move(List<String> sources, String destDir, {required ClashResolver onClash})` — sources outside root are copied instead (per Global Constraints); inside root uses `rename` (same volume).
    - `Future<OpResult> rename(String path, String newName)`
    - `Future<OpResult> newFolder(String parent)` → `created` holds the new path.
    - `Future<OpResult> trashItems(List<String> paths)`
  - Throws nothing for per-item problems (they go to `errors`); throws `ArgumentError` only for a `destDir` outside root.

- [ ] **Step 1: Failing tests** (temp-dir tree via `makeTree` from fixtures; fake `Trasher` that moves into a temp `trash/` dir and records calls)
  - names: `numberedName('a.stl',2) == 'a 2.stl'`, `numberedName('Proj',3) == 'Proj 3'`, `numberedName('a.tar.gz',2) == 'a.tar 2.gz'` *(Finder-like last extension)*, `copyName('a.stl',1) == 'a copy.stl'`, `copyName('a.stl',2) == 'a copy 2.stl'`; validation messages above.
  - copy: file and folder (with hidden `.DS_Store` inside, which is copied); clash keepBoth → `a 2.stl`; replace → old item passed to trasher, new in place; skip; `applyToAll` asks once for three clashes; paste into own folder → `a copy.stl` without asking; into own descendant → error entry, nothing written; progress reported per file with correct `total`; cancel after first file → second item absent, first kept, partial folder removed; unreadable file inside a folder (chmod 000) → that folder's target removed, `errors` names it, next item copied (Review Focus 4).
  - move: inside root renames (inode unchanged); outside-root source is copied and the original still exists; onto current parent → no-op, no error, empty `touched`; folder into itself → error; file-vs-folder same name clash goes through `onClash` (Review Focus 2); `moved` maps every top-level item.
  - rename: ok; existing sibling → error `'“b.stl” already exists'`; case-only `foo.stl` → `Foo.stl` succeeds and the listing shows `Foo.stl` (Review Focus 3); root → error.
  - newFolder: `untitled folder`, then `untitled folder 2`.
  - trashItems: calls trasher once with all paths; root is refused; `touched` holds the parents.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Copy recursively with `dart:io` streaming (`File.copy` per file, directories recreated, links copied as links, not followed); compute `total` file count up front. Clash check uses a case-insensitive comparison against the destination's listing (APFS default), excluding the item itself for rename. Partial-copy cleanup deletes only what this copy created.
- [ ] **Step 4:** `flutter test test/organize`. Expected: PASS. Then `flutter test`.
- [ ] **Step 5:** Commit: `feat: file operations service`

---

### Task 3: Native trash and pasteboard read

**Files:**
- Modify: `macos/Runner/NativeBridge.swift`, `lib/platform/native_bridge.dart`
- Test: create `test/platform/native_bridge_test.dart` (mock `MethodChannel` via `TestDefaultBinaryMessengerBinding`)

**Interfaces:**
- Produces: `Future<void> NativeBridge.trash(List<String> paths)` (method `trash`, args `{paths}`; Swift loops `FileManager.default.trashItem(at:resultingItemURL:)`, returns `FlutterError(code: "trash", message: <first failure>, details: [failed paths])` on failure after trying all); `Future<List<String>> NativeBridge.readPasteboardFiles()` (method `readPasteboardFiles`; Swift `readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])` → paths; non-file content → `[]`).

- [ ] **Step 1: Failing tests:** Dart side sends the right method / args; `readPasteboardFiles` maps a `null` reply to `[]` (Review Focus 5); a `PlatformException` from `trash` propagates.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement both sides. `Trasher` for `FileOperations` in production = `bridge.trash`.
- [ ] **Step 4:** `flutter test`; then build the macOS app once (`flutter build macos --debug`) to compile the Swift. Expected: success.
- [ ] **Step 5:** Commit: `feat: native trash and pasteboard read`

---

### Task 4: Operation queue and AppState integration

**Files:**
- Create: `lib/organize/operation_queue.dart`
- Modify: `lib/app/app_state.dart`, `lib/app/settings.dart` (helper for re-keying), `lib/main.dart` (wire `FileOperations` + bridge)
- Test: create `test/organize/operation_queue_test.dart`, `test/app/organize_state_test.dart`

**Interfaces:**
- Consumes: `FileOperations`, `OpResult`, `CancelToken`, `OpProgress` (Task 2); `Indexer.refreshFolder`; `AppState.selection` (Task 1).
- Produces:
  - `class OperationQueue extends ChangeNotifier` — `Future<OpResult> run(String label, Future<OpResult> Function(CancelToken, void Function(OpProgress)) job)`; FIFO, one at a time; `String? get currentLabel`, `OpProgress? get progress`, `int get pending`, `void cancelCurrent()`.
  - `Map<String, bool> rekeyOverrides(Map<String, bool> o, Map<String, String> moved, Iterable<String> trashed)` (top-level function in `settings.dart`): keys equal to or under a moved old path get the new prefix; keys under trashed paths are dropped.
  - `AppState` gains `AppState({..., FileOperations? fileOps, OperationQueue? queue, Future<List<String>> Function()? readPasteboard, Future<void> Function(List<String>)? writePasteboard})` and:
    - `ClashResolver? clashResolver` (set by the UI; tests set a fake)
    - `Future<void> paste({bool move = false})` → reads pasteboard, skips hidden names, copies (or moves) into `currentFolder`.
    - `Future<void> copySelection()` → `writePasteboard(actionTargets)`.
    - `Future<void> moveOrCopy(List<String> sources, String destDir, {required bool copy})` (drag and drop).
    - `Future<void> trashSelection()`, `Future<String?> renameItem(String path, String newName)` (returns error message or null), `Future<String?> newFolder()` (returns the new path for inline rename).
    - After each: for every `touched` folder inside root, `indexer.refreshFolder(f)` (via `_track`); re-key and save overrides then `indexer.setOverrides`; if `currentFolder` is at or under a moved path → rewrite it; if trashed → nearest ancestor that still exists; selection = `created` + moved new paths that are in the current folder; errors → `lastError` as one message `'Couldn’t <verb> N items: <first message>'`.
- [ ] **Step 1: Failing tests:** queue runs jobs strictly in order (second starts after first completes, using completers); `cancelCurrent` sets the token; progress notifies. `rekeyOverrides` cases: exact key, nested key, unrelated key, trashed subtree. AppState with fake `FileOperations`-backed temp root and `FakeIndexer`: paste copies into current folder and refreshes it; moving the open folder rewrites `currentFolder` (Review Focus 1); trashing the open folder goes to its parent; overrides follow a renamed project and are saved to the settings file; errors land in `lastError`; refresh never called for folders outside root.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement; wire production instances in `main.dart` (`FileOperations(root: …, trash: bridge.trash)` recreated when root changes; `readPasteboard: bridge.readPasteboardFiles`, `writePasteboard: bridge.copyToPasteboard`).
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: operation queue and organizer state`

---

### Task 5: Shortcuts, toolbar actions, clash dialog, rename, new folder, progress

**Files:**
- Create: `lib/ui/organize/clash_dialog.dart`, `lib/ui/organize/rename_field.dart`, `lib/ui/organize/operation_bar.dart`
- Modify: `lib/ui/browser_screen.dart` (shortcuts, install `clashResolver`, show `OperationBar`), `lib/ui/action_toolbar.dart`, `lib/ui/entry_grid.dart` (inline rename on a card)
- Test: create `test/ui/organize_ui_test.dart`

**Interfaces:**
- Consumes: Task 4 `AppState` entry points and `OperationQueue`.
- Produces:
  - Shortcuts (ignored while a text field has focus): ⌘C `copySelection`, ⌘V `paste()`, ⌥⌘V `paste(move: true)`, ⌘⌫ `trashSelection`, ⇧⌘N `newFolder` then inline rename, Enter → inline rename of the single selection.
  - `ActionToolbar` adds Paste (disabled in search view and when the pasteboard has no files — check on toolbar build via `readPasteboard`, cached per focus change *(call)*), New Folder, Rename (single selection only), Move to Trash. Keys `action-paste`, `action-new-folder`, `action-rename`, `action-trash`. None of these on the root as target.
  - `showClashDialog(BuildContext, String name, {required bool isFolder, required bool more})` → buttons "Keep Both", "Replace", "Skip" (keys `clash-keep`, `clash-replace`, `clash-skip`), checkbox "Apply to all" (key `clash-all`) only when `more`. Title: `'An item named “$name” already exists in this location.'`
  - `RenameField` inside the card's name line: preselects the name without extension; Enter commits via `renameItem`, Esc cancels; error message shown under the field, field stays open.
  - `OperationBar` under the existing progress bar while the queue is busy: `'Copying 3 of 12 — name.stl'`, Cancel button (key `op-cancel`) for copies, `'+N waiting'` when `pending > 0`.
- [ ] **Step 1: Failing tests:** each shortcut calls the right entry point (fake AppState collaborators); clash dialog returns the tapped choice and applyToAll; rename: Enter commits, Esc reverts, invalid name shows `validateNewName` message; ⇧⌘N creates and opens rename on `untitled folder`; operation bar shows label, progress, and Cancel calls `cancelCurrent`; Paste disabled in search view.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: organizer shortcuts, toolbar, dialogs and progress`

---

### Task 6: Context menus

**Files:**
- Create: `lib/ui/organize/context_menu.dart`
- Modify: `lib/ui/entry_grid.dart`, `lib/ui/folder_tree.dart`, `lib/ui/search_results.dart`
- Test: extend `test/ui/organize_ui_test.dart`

**Interfaces:**
- Produces: `Future<void> showEntryMenu(BuildContext, Offset, AppState, {required String? target, required bool allowPaste})` using `showMenu`. Right-click on an unselected item selects it first; on a selected one keeps the multi-selection. Items in order: Open, Show in Finder, Copy, Paste (folder targets / empty space only, `allowPaste`), Rename (single), New Folder (empty space and tree rows → inside that folder), Move to Trash. Empty grid space: Paste, New Folder. Search results: no Paste / New Folder. Root row in tree: Open, Show in Finder, Paste, New Folder only.
- [ ] **Step 1: Failing tests:** right-click (`t.tap(..., buttons: kSecondaryButton)`) on card shows the listed items in order; on empty grid space only Paste / New Folder; on search result no Paste; right-click an unselected card replaces a multi-selection, on a selected card keeps it; choosing Move to Trash calls `trashSelection`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement (paste into a tree row's folder = `moveOrCopy(pasteboard files, folder, copy: true)` path; add `AppState.pasteInto(String folder, {bool move = false})` and make `paste` call it with `currentFolder`).
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: context menus`

---

### Task 7: Drag and drop

**Files:**
- Create: `lib/ui/organize/drag_payload.dart`
- Modify: `lib/ui/entry_grid.dart`, `lib/ui/folder_tree.dart`, `lib/ui/search_results.dart`
- Test: create `test/ui/drag_drop_test.dart`

**Interfaces:**
- Consumes: `AppState.moveOrCopy` (Task 4), `AppState.selection`.
- Produces: `class DragPayload { final List<String> paths; }`. Drag sources: grid cards (normal and flattened "Include subfolders" grid), search result rows, tree rows (not the root). Dragging an unselected item drags just it; a selected one drags the whole selection. Feedback: the thumbnail / name with a count badge when > 1. Drop targets: folder and project cards in the grid, tree rows. A target highlights (`scheme.primaryContainer`) only when `onWillAcceptWithDetails` passes: target not in payload, not a descendant of any payload folder, not the current parent of all items. Dropping calls `moveOrCopy(paths, target, copy: HardwareKeyboard.instance.isAltPressed)`. Hovering a collapsed tree row for 1 s expands it (`Timer`, cancelled on leave).
- [ ] **Step 1: Failing tests** (`t.startGesture` / `moveTo` / `up` long-press drag): card onto folder card → `moveOrCopy([card], folder, copy:false)`; with ⌥ held (`simulateKeyDownEvent(LogicalKeyboardKey.altLeft)`) → `copy: true`; multi-selection drags all; folder onto itself / its child row → not accepted, no call; search row onto tree row works; hovering a collapsed tree row 1 s expands it (`t.pump(Duration(seconds: 1))`).
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement with `LongPressDraggable` *(call: plain `Draggable` would fight the tap / double-tap handlers; use `Draggable` with `dragAnchorStrategy: pointerDragAnchorStrategy` if long-press feels sluggish in the manual check)*.
- [ ] **Step 4:** `flutter test`. Expected: all pass.
- [ ] **Step 5:** Commit: `feat: drag and drop between grid and tree`

---

### Task 8: Manual check in the real app

- [ ] Run the app against a **copy** of the collection (`cp -R ~/Documents/"3d printing" /tmp/pb-copy`, choose it as root). Check by hand: ⌘C in Finder → ⌘V in the app; ⌘C in the app → ⌘V in Finder and into Mail; drag files and folders between grid and tree, with and without ⌥; Keep Both / Replace / Skip; rename incl. case-only; New Folder; Trash and Put Back from Finder; a large folder copy with Cancel; moving the open folder; a "Treat as project" override survives a rename. Switch back to the real root afterwards.
- [ ] Report anything that didn't work; don't claim done without it.
