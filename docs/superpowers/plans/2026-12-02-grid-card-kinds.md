# Grid Card Kinds Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Folders, projects and files get visibly different cards in the grid, which always lists folders, then projects, then files.

**Architecture:** The indexer's existing roles + folder-thumbnail pass (`Indexer._finish`) also computes, per folder, a mosaic of up to 4 thumbnails, the newest file mtime below it and the number of projects below it. These go in a new `folder_info` table; only changed rows are written. `AppState` exposes them and orders the grid. A new `entry_cards.dart` draws the three card faces; `_Card` in `entry_grid.dart` keeps gestures, drag and rename and delegates the look.

**Tech Stack:** Flutter (macOS), Dart, `sqlite3`, `material_ui`, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-02-grid-kinds-and-sort-design.md`

Second plan (sort control) follows this one: `docs/superpowers/plans/2026-12-02-grid-sort.md`.

## Global Constraints

- Run tests with plain `flutter test`; run the app with `flutter run -d macos`.
- Grid cell size unchanged: `maxCrossAxisExtent: 180`, `mainAxisExtent: 200`.
- Colours from `Theme.of(context).colorScheme` only (light and dark must both work); the folder tint is derived from the scheme (e.g. `tertiaryContainer`), not a hard-coded hex.
- No file watcher.
- Search results and the details pane must not change; `EntryRecord.thumbPath` keeps its current meaning (null for `plain`/`part` folders).
- Deviation from the spec, deliberate: the spec allows discarding the old index. Not needed: `folder_info` is a new table created with `CREATE TABLE IF NOT EXISTS`, and the first `_finish` after upgrade fills it because it diffs against what the table holds (empty).
- Folder card count line: `"N projects"` / `"1 project"` when the project count is > 0, else today's `fileCountLabel`. Project card: `fileCountLabel`. File card: size, formatted as the details pane does today.
- File type tag = upper-cased extension without the dot (`STL`, `3MF`, `PDF`, `PNG`); no tag when the name has no extension.

## Review Focus

1. A category whose children are only `plain` folders (year / collection folders) that hold projects deeper down: its mosaic must not be empty. (Task 1 test `mosaic falls through plain children`.)
2. Moving a project out of a category (organize op → `refreshFolder` → `_finish`): the category's mosaic, project count and newest mtime update without a full rescan. (Task 3 test `moving a project updates the category info`.)
3. An empty folder or a folder with only non-thumbnailable files: folder card shows the folder icon, not a broken image. (Task 5 test `empty mosaic shows folder icon`.)
4. A selected project card must look different from an unselected one even though its resting edge is already primary. (Task 5 test `project selection is distinct`.)
5. Inline rename still works on all three card kinds (the rename field replaces the name text inside the new faces). (Task 6 test `rename field shows on folder, project and file cards`.)

---

### Task 1: Folder info computation (pure)

**Files:**
- Create: `lib/index/folder_info.dart`
- Test: `test/index/folder_info_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class FolderInfo {
    const FolderInfo({this.mosaic = const [], required this.newestMs, this.projectCount = 0});
    final List<String> mosaic;   // 0..4 thumbnail paths
    final int newestMs;          // newest mtime of any file below; folder's own mtime if none
    final int projectCount;      // FolderRole.project folders below, any depth
    // == and hashCode by value (mosaic compared element-wise)
  }

  /// [all] = every entry under the root (folders and files, hidden already excluded),
  /// [roles] = role per folder path, [thumbs] = the single folder thumbnail each
  /// folder gets today (from `_pickThumb`; null for plain/part).
  Map<String, FolderInfo> computeFolderInfo(
    List<EntryRecord> all,
    Map<String, FolderRole> roles,
    Map<String, String?> thumbs,
  );
  ```

Rules (from the spec):
- `newestMs`: max `mtimeMs` of non-folder entries anywhere below; fallback the folder's own `mtimeMs`.
- `projectCount`: number of descendant folders whose role is `project` (not counting the folder itself).
- `mosaic` (empty for `project` folders): direct child folders in case-insensitive name order; per child take `thumbs[child]` if non-null, else `mosaic[child].first` if non-empty; stop at 4. Then fill remaining slots from the folder's own direct files that have a `thumbPath`, ranked like `_pickThumb` (image named `*preview_featured*` → other image → 3MF → STL), then name. No duplicates. Compute bottom-up (deepest paths first) so child mosaics exist.
- Must stay roughly linear: walk ancestors per file (depth is small), no per-folder subtree scans.

- [ ] **Step 1: Write the failing tests** — in `test/index/folder_info_test.dart`, using `rec` from `test/fixtures/fakes.dart` (build records with explicit `mtimeMs` where needed via `EntryRecord(...)`):
  - `newest mtime is the deepest newest file`: `/r/C/P/a.stl` mtime 5, `/r/C/Q/b.stl` mtime 9 → `info['/r/C']!.newestMs == 9`, `info['/r/C/P']!.newestMs == 5`.
  - `empty folder falls back to own mtime`: folder `/r/E` mtime 3 with no children → `newestMs == 3`, `mosaic` empty, `projectCount == 0`.
  - `project count is any depth`: `/r/C` category, `/r/C/Y` plain, `/r/C/Y/P1` and `/r/C/Y/P2` projects, `/r/C/P3` project → `info['/r/C']!.projectCount == 3`, `info['/r/C/Y']!.projectCount == 2`.
  - `category mosaic takes one thumb per child project`: children `B`, `a`, `C`, `D`, `E` projects with thumbs `tb`,`ta`,`tc`,`td`,`te` → mosaic `['ta','tb','tc','td']`.
  - `mosaic falls through plain children`: `/r/C/2023` plain (thumb null) containing project `/r/C/2023/P` with thumb `tp` → `info['/r/C/2023']!.mosaic == ['tp']` and `info['/r/C']!.mosaic == ['tp']`.
  - `mosaic fills from own files by rank`: folder with one child project (thumb `tp`) and direct files `x.stl` (thumb `ts`), `y.png` (thumb `ti`), `z_preview_featured.jpg` (thumb `tf`) → `['tp','tf','ti','ts']`.
  - `project folders have no mosaic`: project with thumb and files → `mosaic` empty.
- [ ] **Step 2: Run** `flutter test test/index/folder_info_test.dart` — Expected: FAIL (file/class missing).
- [ ] **Step 3: Implement** `FolderInfo` and `computeFolderInfo` in `lib/index/folder_info.dart`. Move the rank switch out of `Indexer._pickThumb` into a shared top-level `int thumbRank(EntryRecord e)` in this file and use it from both places.
- [ ] **Step 4: Run** `flutter test test/index/folder_info_test.dart test/index/indexer_test.dart` — Expected: PASS.
- [ ] **Step 5: Commit** — `git add lib/index test/index && git commit -m "feat: compute folder mosaic, newest mtime and project count"`

### Task 2: Store folder info in the index

**Files:**
- Modify: `lib/index/index_db.dart`
- Test: `test/index/index_db_test.dart`

**Interfaces:**
- Consumes: `FolderInfo` (Task 1).
- Produces on `IndexDb`:
  - `Map<String, FolderInfo> folderInfos()` — all rows.
  - `FolderInfo? folderInfo(String path)` — one row (served from an in-memory map loaded at open and kept in sync, like `_roles`).
  - `void putFolderInfos(Map<String, FolderInfo> changed, Iterable<String> removed)` — upserts `changed`, deletes `removed`, in one transaction.
- Table: `folder_info(path TEXT PRIMARY KEY, mosaic TEXT NOT NULL, newest INTEGER NOT NULL, projects INTEGER NOT NULL)`; `mosaic` is a JSON array. Created with `CREATE TABLE IF NOT EXISTS` in the existing schema block. `deleteTree(path)` also deletes `folder_info` rows for `path` and its subtree.

- [ ] **Step 1: Write the failing tests**:
  - `folder info round-trips`: `putFolderInfos({'/r/a': FolderInfo(mosaic: ['t1','t2'], newestMs: 7, projectCount: 2)}, [])` → `folderInfo('/r/a')` equals it; `folderInfos()` has 1 entry.
  - `putFolderInfos removes`: then `putFolderInfos({}, ['/r/a'])` → `folderInfo('/r/a') == null`.
  - `deleteTree drops folder info below`: info for `/r/a` and `/r/a/b`, `deleteTree('/r/a')` → both null.
  - `reopening keeps folder info`: write via `IndexDb.open(tmpFile)`, close, reopen → value equal.
- [ ] **Step 2: Run** `flutter test test/index/index_db_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** the table, the three methods and the `deleteTree` change.
- [ ] **Step 4: Run** `flutter test test/index` — Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "feat: folder_info table in the index"` (add new files if any).

### Task 3: Indexer keeps folder info current

**Files:**
- Modify: `lib/index/indexer.dart` (`_finish`, `_pickThumb`)
- Test: `test/index/indexer_test.dart`

**Interfaces:**
- Consumes: `computeFolderInfo`, `thumbRank` (Task 1); `IndexDb.folderInfos/putFolderInfos` (Task 2).
- Produces: after any `scan`, `refreshFolder` or override change, `db.folderInfo(folder)` is correct for every folder under the root, and the `changes` stream fires when any folder info changed (same as for thumbnails today).

In `_finish`: after the folder-thumbnail loop, build `thumbs` (the `want` per folder), call `computeFolderInfo(all, roles, thumbs)`, diff against a cached `Map<String, FolderInfo>? _lastInfo` (loaded from `db.folderInfos()` when null), write only changed and removed paths, set `changed = true` if any. Root itself gets no row (it is never shown as a card).

- [ ] **Step 1: Write the failing tests** (real temp trees via `setUpTree`/`makeTree`):
  - `scan fills folder info`: tree `C/P1/a.stl`, `C/P2/b.stl` → after `scan()`, `db.folderInfo('$root/C')!.projectCount == 2` and its `mosaic.length == 2`.
  - `moving a project updates the category info`: then move `C/P2` to `D/P2` on disk, `refreshFolder('$root/C')` and `refreshFolder('$root/D')` → `C` has `projectCount == 1`, `mosaic.length == 1`; `D` has `projectCount == 1`.
  - `existing index without folder info gets filled`: scan, then `db.putFolderInfos({}, db.folderInfos().keys)` and create a fresh `Indexer` on the same db, `scan()` → `folderInfo('$root/C')` non-null and a `changes` event fired.
  - Keep `unchanged rescan does nothing and parses nothing` and `2,500 files rescan unchanged in under a second` green.
- [ ] **Step 2: Run** `flutter test test/index/indexer_test.dart` — Expected: new tests FAIL.
- [ ] **Step 3: Implement** as described.
- [ ] **Step 4: Run** `flutter test test/index` — Expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "feat: indexer keeps folder info current"`

### Task 4: AppState exposes folder info and orders the grid

**Files:**
- Modify: `lib/app/app_state.dart` (`gridEntries`, near `fileCount`)
- Test: `test/app/grid_order_test.dart` (create; set up like `test/ui/browser_screen_test.dart`'s `setUp` with `IndexDb.memory`, `FakeIndexer`, `rec`)

**Interfaces:**
- Consumes: `IndexDb.folderInfo` (Task 2).
- Produces on `AppState`:
  - `FolderInfo? folderInfo(String path)` → `_db?.folderInfo(path)`.
  - `gridEntries` (non-recursive view) = folders whose role is not `project`, then `project` folders, then files; each group sorted with the existing `_sorted`. Recursive view unchanged.

- [ ] **Step 1: Write the failing test** `grid lists folders, then projects, then files`: under `/r` put `b.stl`, folder `Zed` (plain), project `Alpha`, folder `Mid` (category), project `Beta`, `a.png` → `state.gridEntries.map((e) => e.name)` equals `['Mid', 'Zed', 'Alpha', 'Beta', 'a.png', 'b.stl']`.
- [ ] **Step 2: Run** `flutter test test/app/grid_order_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test` — Expected: PASS (fix any existing test that assumed name-only order between folders and projects).
- [ ] **Step 5: Commit** — `git add lib/app test/app && git commit -m "feat: grid lists folders, projects, then files"`

### Task 5: Card faces

**Files:**
- Create: `lib/ui/entry_cards.dart`
- Create: `lib/ui/format.dart` (move `_formatSize` from `lib/ui/details_pane.dart` here as `String formatSize(int bytes)`; details pane uses it)
- Test: `test/ui/entry_cards_test.dart`

**Interfaces:**
- Consumes: `FolderInfo` (Task 1), `EntryThumbnail` and `iconForKind` (existing, `entry_grid.dart`), `fileCountLabel`.
- Produces:
  ```dart
  enum CardKind { folder, project, file }
  CardKind cardKindOf(EntryRecord e, FolderRole role); // folder kind + project role → project; other folders → folder; else file
  String projectCountLabel(int n); // '1 project' / 'N projects'
  String? typeTag(String name);    // 'STL', '3MF', ... or null

  class EntryCardFace extends StatelessWidget {
    const EntryCardFace({
      required this.kind, required this.entry,
      this.info,                 // folder info (folders only)
      required this.title,       // name Text or the RenameField, supplied by _Card
      this.subtitle,             // count / size line
      this.selected = false, this.highlighted = false,
      this.compact = false,      // drag feedback: smaller icons, no subtitle
    });
  }
  ```
- Looks (spec "Cards"): folder = tab top-left + body in folder tint, mosaic (1 thumb fills, 2–4 → 2×2 with empty slots a darker tint, 0 → folder icon); project = `primary`-tinted edge (softer, e.g. `primary` at reduced alpha) with two offset layers behind, name strip lightly primary-tinted, thumbnail via `EntryThumbnail` (cube icon fallback as today); file = flat card, smaller radius, `outlineVariant` edge, type tag bottom-right of the thumbnail. Selected (all kinds) = 3 px `primary` ring + `primaryContainer` name strip. `highlighted` (drop target) = `primaryContainer` fill as today. Give testable keys: `ValueKey('face:folder')`, `ValueKey('face:project')`, `ValueKey('face:file')`, `ValueKey('mosaic-slot')` per filled slot, `ValueKey('selection-ring')` on the selected ring.

- [ ] **Step 1: Write the failing widget tests:**
  - `cardKindOf classifies`: folder+project → project; folder+category/plain/part → folder; stl → file.
  - `labels`: `projectCountLabel(1) == '1 project'`, `projectCountLabel(12) == '12 projects'`; `typeTag('a.stl') == 'STL'`, `typeTag('b.3mf') == '3MF'`, `typeTag('README') == null`.
  - `mosaic shows one slot per thumb`: folder face with `info.mosaic` of 3 paths → 3 `mosaic-slot` widgets.
  - `empty mosaic shows folder icon`: `info` with empty mosaic → `find.byIcon(Icons.folder)` findsOneWidget, no `Image`.
  - `file face shows type tag`: entry `bracket.stl` → `find.text('STL')` findsOneWidget.
  - `project selection is distinct`: project face `selected: false` → no `selection-ring`; `selected: true` → one.
  - Pump each face in light and dark `ThemeData` without exceptions.
- [ ] **Step 2: Run** `flutter test test/ui/entry_cards_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** `entry_cards.dart` and `format.dart`; switch `details_pane.dart` to `formatSize`.
- [ ] **Step 4: Run** `flutter test test/ui` — Expected: PASS.
- [ ] **Step 5: Commit** — `git add lib/ui test/ui && git commit -m "feat: folder, project and file card faces"`

### Task 6: Use the faces in the grid

**Files:**
- Modify: `lib/ui/entry_grid.dart` (`_Card.build`, drag `feedback`)
- Test: `test/ui/browser_screen_test.dart`

**Interfaces:**
- Consumes: `EntryCardFace`, `cardKindOf`, `projectCountLabel`, `formatSize` (Task 5); `AppState.folderInfo` (Task 4).
- `_Card` keeps its `GestureDetector`, `DragSource`, `FolderDropTarget`, keys (`card:<path>`) and rename handling; it builds `title` (name `Text` or `RenameField`) and `subtitle` (folder: `projectCountLabel(info.projectCount)` when > 0 else `fileCountLabel(state.fileCount(path))`; project: `fileCountLabel(...)`; file: `formatSize(entry.size)`) and passes them to `EntryCardFace`. Drag feedback = `EntryCardFace(compact: true)` in the existing 120×90 box.

- [ ] **Step 1: Update / add tests** in `browser_screen_test.dart` (its `setUp` already has category `Cat`, project `Cat/Proj`, plain `Other`, files):
  - Keep `project card shows thumbnail and file count` (still `'5 files'` and an `Image`), and add: the card contains `face:project`.
  - `category card shows project count`: put `db.putFolderInfos({'/r/Cat': FolderInfo(mosaic: [], newestMs: 1, projectCount: 1)}, [])` before `chooseRoot`; at root the `card:/r/Cat` contains `face:folder` and text `'1 project'`.
  - `file card shows size and tag`: `card:/r/loose.stl` contains `face:file`, `'STL'` and `'1 B'`.
  - `rename field shows on folder, project and file cards`: for each of `/r/Other`, `/r/Cat/Proj` (open `/r/Cat` first), `/r/loose.stl`: `state.startRename(path)`, pump → `find.byKey(ValueKey('rename:$path'))` findsOneWidget.
- [ ] **Step 2: Run** `flutter test test/ui/browser_screen_test.dart` — Expected: new tests FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter test` and `flutter analyze` — Expected: all pass, no analyzer issues.
- [ ] **Step 5: Manual check** — `flutter run -d macos` on the real collection: first launch fills folder info (mosaics appear after the startup scan), categories show folder shape with project mosaics, projects show the stack, files the tag; check dark mode (System Settings → Appearance), selection, drag onto a folder, rename. Ask the user to confirm the look before merging.
- [ ] **Step 6: Commit** — `git commit -am "feat: grid uses folder, project and file cards"`
