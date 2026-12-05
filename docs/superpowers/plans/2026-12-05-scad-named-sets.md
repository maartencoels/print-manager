# Named OpenSCAD Parameter Sets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the fixed Default / Last used sets with OpenSCAD-style named sets: pick, explicit save, save as new, rename, delete, a remembered set per file that drives the thumbnail, and "Export STL" named `<stem>-<setName>.stl`.

**Architecture:**
- `param_sets.dart` gains set-list operations and the "effective set" rule.
- The index DB remembers the last selected set per `.scad`.
- `ScadRenderService.renderDefault` / `sidecarStamp` take the remembered name and resolve the effective set themselves. Every default-render caller passes `db.scadSet(path)`.
- `ScadCustomizer` holds a saved **baseline** separate from the form values, and never writes on Generate.
- The form gets a set picker and dialogs.

**Tech Stack:** Flutter (macOS), Dart, sqlite3, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-05-scad-named-sets-design.md` (read it; its "Builder's call" paragraphs are binding).

## Global Constraints

- **Sidecar format** is unchanged: `{"fileFormatVersion":"1","parameterSets":{…}}`.
  - Values are bare strings.
  - Writes are atomic (temp file plus rename).
  - Unknown content survives a write.
  - Set order is file order.
- **No sidecar write** happens unless the user presses Save, Save as new, Rename, Delete or Save & Export STL. Generate never writes.
- **Effective set:** the remembered set if the sidecar has it, else the first set in the sidecar, else none (the file's own values).
  - Only names that exist are passed to `-P`, because OpenSCAD silently ignores an unknown set.
- **Set names** are non-empty after trimming and unique in the file (case-sensitive). They are stored trimmed.
- **Export name:**
  - With a set: `<stem>-<setName>.stl`.
  - With an unparsable sidecar: `<stem>.stl`.
  - `/` and `:` become `-` and control characters are dropped.
  - At most 200 UTF-8 bytes; the set-name part is trimmed first.
- **Remembered set** lives only in the index DB, table `scad_sets(path TEXT PRIMARY KEY, set_name TEXT NOT NULL)`.
- **Removed:** `defaultSetName`, `lastUsedSetName`, `effectiveValues`, `saveAsDefault`, `saveToProject`, `outputFileName`, and the "Save as default" button. Rewrite their tests for the new behaviour rather than dropping them.

## Review Focus

1. **The remembered set was renamed or deleted in desktop OpenSCAD:** the thumbnail, form and `-P` fall back to the first set and never pass the stale name (Task 1, Task 3 tests).
2. **Save & Export STL when the last Generate is stale or missing:** the file holds the saved values, not an old preview (Task 4 test).
3. **The sidecar changes on disk while the form has unsaved edits:** the edits stay, the baseline and set list refresh, and the selected set falling away keeps the edits on the effective set (Task 4 tests).
4. **A set name with `/`, `:` or 300 characters:** the export name is a valid file name of at most 200 bytes with the stem intact (Task 1 test).
5. **Unparsable sidecar:** Export STL writes `<stem>.stl`, and the set actions are disabled (Task 4, Task 5 tests).

---

### Task 1: Set operations, effective set, names (`param_sets.dart`)

**Files:**
- Modify: `lib/scad/param_sets.dart`
- Test: `test/scad/param_sets_test.dart`

**Interfaces:**
- Produces, in `lib/scad/param_sets.dart`:
  - `ParamSets.names → List<String>`, in file order.
  - `ParamSets.remove(String name)`.
  - `ParamSets.rename(String from, String to)`, which keeps the set's position in the order.
  - `ParamSets.put` keeps an existing set's position; a new set is appended.
  - `String? effectiveSetName(ParamSets? sets, String? remembered)`.
  - `int sidecarStamp(String scadPath, {String? remembered})`:
    - SHA-1 (48 bits, as today) of the JSON `[effectiveName, [[k,v] sorted by k]]`.
    - 0 when there is no sidecar or no effective set.
    - The sidecar's mtime in ms when it is unparsable.
  - `Map<String, Object> valuesFor(List<ScadParam> params, Map<String, String>? set)`: a param missing from the set gets its declared default. This replaces `effectiveValues`.
  - `String? setNameError(String name, Iterable<String> existing)`:
    - Returns `'Enter a name'` for an empty or blank name.
    - Returns `'A set named "<trimmed>" already exists'` for a duplicate.
    - Returns null when the name is OK.
  - `String exportFileName(String scadName, String? setName)`. It replaces `outputFileName` in `scad_customizer.dart`; move `_clean`, `_bytes` and `_trimBytes` here.
- Removes: `defaultSetName`, `lastUsedSetName`, `effectiveValues`.

- [ ] **Step 1: Write failing tests** in `test/scad/param_sets_test.dart`. Replace the `effectiveValues precedence` test and the Default/Last used `sidecarStamp` tests with these:
  - `names in file order; rename keeps position; remove drops; put on existing keeps position`: write `{A,B,C}`, rename `B→Z`, and expect `names == ['A','Z','C']` after a write and re-read. Then `remove('A')` gives `['Z','C']`, and `put('Z', …)` still gives `['Z','C']`.
  - `effectiveSetName`:
    - `(sets{A,B}, 'B') == 'B'`
    - `(sets{A,B}, 'gone') == 'A'`
    - `(sets{A,B}, null) == 'A'`
    - `(empty sets, 'x') == null`
    - `(null, 'x') == null`
  - `valuesFor`: params `a=1, b=2, s="x"` with set `{a:'5', zzz:'1'}` gives `{a:5, b:2, s:'x'}`. A null set gives the defaults.
  - `sidecarStamp`:
    - With no sidecar it is 0.
    - Changing set B while A is effective (no remembered set) leaves the stamp the same.
    - Changing A changes it.
    - `remembered:'B'` gives a different value from no remembered set, because the name is part of the hash.
    - Renaming the effective set changes it.
    - It is the mtime when the sidecar is unparsable.
  - `setNameError`:
    - `''` and `'  '` both give `'Enter a name'`.
    - `(' A ', ['A'])` gives `'A set named "A" already exists'`.
    - `('a', ['A'])` gives null.
  - `exportFileName`:
    - `('bracket.scad','Wide') == 'bracket-Wide.stl'`
    - `('bracket.scad', null) == 'bracket.stl'`
    - `('b.scad','x/y:z') == 'b-x-y-z.stl'`
    - With a 300-character set name and `'bracket.scad'`, the result starts with `'bracket-'`, ends with `'.stl'` and is at most 200 UTF-8 bytes.
    - A multi-byte set name is never cut inside a character.
- [ ] **Step 2: Run** `flutter test test/scad/param_sets_test.dart`. Expected: FAIL (undefined names).
- [ ] **Step 3: Implement** the interfaces above.
  - `rename` and `remove` rebuild `parameterSets` as a new insertion-ordered map so the written JSON keeps the order.
  - Callers of the removed names stop compiling. Leave them for Tasks 3 and 4, but keep `flutter analyze lib/scad/param_sets.dart` clean.
- [ ] **Step 4: Run** `flutter test test/scad/param_sets_test.dart`. Expected: PASS.
- [ ] **Step 5: Commit** with `git commit -m "feat(scad): named set operations, effective set, export file name"`.

### Task 2: Remembered set in the index DB

**Files:**
- Modify: `lib/index/index_db.dart`, `lib/app/app_state.dart`
- Test: `test/index/index_db_test.dart`, `test/app/scad_save_test.dart` (or a new `test/app/scad_sets_state_test.dart`)

**Interfaces:**
- Produces:
  - `IndexDb.scadSet(String path) → String?`.
  - `IndexDb.setScadSet(String path, String? name)`: null deletes the row.
  - `IndexDb.deleteTree(path)` also deletes `scad_sets` rows for `path` and everything under it.
  - `AppState.rememberedScadSet(String path) → String?`: `db?.scadSet(path)`.
  - `AppState.rememberScadSet(String path, String? name)`: writes the DB, then calls `requeueScad(path)`.

- [ ] **Step 1: Write failing tests.**
  - In `index_db_test.dart`: `scad_sets round trip, null clears, deleteTree removes subtree`. Set `/r/a.scad→'Wide'`, read it back, set it to null and expect null. Then set `/r/d/x.scad→'A'` and call `deleteTree('/r/d')`; the lookup gives null.
  - In the app test: `rememberScadSet stores and requeues`. Use `AppState` with a `FakeScadRenderer` and an indexed `.scad`. After `rememberScadSet(path,'B')`, `rememberedScadSet(path) == 'B'` and the fake renderer receives a new `renderDefault` call for `path` once the indexer's `scadIdle()` completes.
- [ ] **Step 2: Run** `flutter test test/index/index_db_test.dart test/app/`. Expected: FAIL.
- [ ] **Step 3: Implement.** Add `CREATE TABLE IF NOT EXISTS scad_sets(path TEXT PRIMARY KEY, set_name TEXT NOT NULL)` to the schema block. `deleteTree` deletes from `scad_sets` with the same `where` (`path = ?1 OR ($_subtree)`) it already uses for `entries` and `folder_info`.
- [ ] **Step 4: Run** the same command. Expected: PASS.
- [ ] **Step 5: Commit** with `git commit -m "feat(index): remember the selected scad parameter set"`.

### Task 3: Default renders use the effective set

**Files:**
- Modify:
  - `lib/scad/openscad_renderer.dart`
  - `lib/index/indexer.dart`
  - `lib/ui/details_pane.dart` (`_ScadBodyState.initState`)
  - `lib/main.dart` (`scadMesh`)
  - `test/fixtures/fakes.dart`
- Test: `test/scad/openscad_renderer_test.dart`, `test/index/indexer_test.dart`, `test/scad/openscad_integration_test.dart`

**Interfaces:**
- Consumes: from Task 1, `effectiveSetName` and `sidecarStamp(path, remembered:)`; from Task 2, `IndexDb.scadSet` and `AppState.rememberedScadSet`.
- Produces:
  - `ScadRenderService.renderDefault(String scadPath, {String? remembered, Duration timeout})`.
  - `ScadRenderService.sidecarStamp(String scadPath, {String? remembered})`.
  - `FakeScadRenderer.calls` records `(path: String, remembered: String?)`. Update the existing tests that read `calls` to `.map((c) => c.path)`.

- [ ] **Step 1: Write failing tests.**
  - In `openscad_renderer_test.dart` (fake-exe harness), replace the Default-set tests:
    - `renderDefault passes -P with the effective set`: the sidecar has `{A,B}`. `remembered:'B'` puts `-P B` in the recorded args. `remembered:'gone'` gives `-P A`.
    - `renderDefault with no sets passes no -p`.
    - `cache key follows the effective set`: render with `remembered:'A'`, then `'B'`, and expect two processes. Repeating `'A'` is a cache hit.
    - `saving a non-effective set is a cache hit`.
  - In `indexer_test.dart`, add `scad thumbnail uses the remembered set and re-renders when it changes`:
    - Index a `.scad` whose sidecar has `{A,B}`, using `FakeScadRenderer`.
    - `db.setScadSet(path,'B')`, then `requeueScad(path)` and `await scadIdle()`.
    - Expect the last fake call to be `(path: path, remembered: 'B')`, and the thumbnail path to differ from the one rendered for A.
  - In `openscad_integration_test.dart`, replace the `honours the Default set` test with `renderDefault honours the remembered set`: write `{A:{w:'10'}, B:{w:'33'}}`, render with `remembered:'B'`, and expect the STL bounding box width 33.
- [ ] **Step 2: Run** `flutter test test/scad/openscad_renderer_test.dart test/index/indexer_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - **Renderer:**
    - `renderDefault` keys its cache on `sidecarStamp(scadPath, remembered: remembered)`, which already includes the effective set's name. With an effective name `n`, it runs with `paramFile: sidecar, setName: n`; with no effective name it runs without `-p`.
  - **Indexer:**
    - `_thumbFile` uses `scad!.sidecarStamp(f.path, remembered: db.scadSet(f.path))`.
    - `_queueScad` and `_runScad` look up `db.scadSet(f.path)` once per job and store it on `_ScadJob`.
    - The commit check compares the stamp computed with the same `remembered`.
  - **Details pane:** `initState` calls `renderDefault(path, remembered: state.rememberedScadSet(path))`.
  - **main.dart:** `scadMesh` calls `widget.scad.renderDefault(p, remembered: widget.state.rememberedScadSet(p))`.
- [ ] **Step 4: Run** `flutter test test/scad test/index test/server test/ui`. Expected: PASS. Also run `flutter test test/scad/openscad_integration_test.dart`; it is skipped if `vendor/openscad` is absent, and expected to PASS if present.
- [ ] **Step 5: Commit** with `git commit -m "feat(scad): default renders and thumbnails use the remembered set"`.

### Task 4: `ScadCustomizer` with named sets and explicit save

**Files:**
- Modify: `lib/scad/scad_customizer.dart`, `lib/app/app_state.dart` (`customizerFor`)
- Test: `test/scad/scad_customizer_test.dart`, `test/app/scad_save_test.dart`

**Interfaces:**
- Consumes:
  - Task 1: `ParamSets`, `effectiveSetName`, `valuesFor`, `setNameError`, `exportFileName`.
  - Task 2: `AppState.rememberedScadSet` / `rememberScadSet`.
- Produces:
  - **Constructor:** `ScadCustomizer({required String scadPath, required ScadRenderService renderer, required Future<void> Function(String file, String destDir) copyInto, required String? Function() rememberedSet, required void Function(String? name) remember})`. The `refreshFolder` parameter is removed. `AppState.customizerFor` passes `() => rememberedScadSet(scadPath)` and `(n) => rememberScadSet(scadPath, n)`.
  - **Getters:**
    - `setNames → List<String>`
    - `selectedSet → String?`
    - `isDirty → bool`: the form values differ from the baseline, compared with `encodeScadValue` per declared param.
    - `sidecarError → String?` (kept)
    - `params`, `values`, `status`, `error`, `generatedStl` (kept)
  - **Methods:**
    - `selectSet(String name)`: loads the set as values and baseline, then calls `remember(name)`. It does not confirm; the UI does.
    - `save()`: writes the form values into `selectedSet`, merging so keys the `.scad` doesn't declare stay. The baseline becomes the form values, then it calls `remember(selectedSet)`. With no set selected it throws `StateError`.
    - `saveAsNew(String name)`: trims the name, validates it with `setNameError` and throws `ArgumentError(message)` if invalid. It puts a new set, selects it and calls `remember`.
    - `renameSet(String to)`: validates against the other names, renames, keeps the selection and calls `remember(to)`.
    - `deleteSet()`: removes the selected set, selects `effectiveSetName(sets, null)` with its values loaded, and calls `remember(thatName)`.
    - `exportStl() → Future<void>`, with these steps:
      1. If `sidecarError == null && isDirty`, call `save()`.
      2. If the last Generate's encoded values differ from the form's, or there is no Generate, run `generate()` and return if it does not end `done`.
      3. Copy the STL to a unique temp dir under `p.dirname(generatedStl)/out/`, named `exportFileName(basename(scadPath), sidecarError == null ? selectedSet : null)`.
      4. Call `copyInto(named, p.dirname(scadPath))`.
      - With no set selected and a parsable sidecar, it throws `StateError`; the UI asks for a name first and calls `saveAsNew`.
    - `resetToOriginal()`: values become the file defaults. The baseline is unchanged, so the form becomes dirty when it differs.
    - `generate()` and `cancel()` keep their behaviour minus the "Last used" write.
  - **Loading** (`load` / `ensureLoaded`):
    - Staleness is the `.scad` fingerprint plus the sidecar's size and mtime (any change counts, not just one set).
    - The set list and baseline are always re-read. The selection becomes the effective set of `(sets, selectedSet ?? rememberedSet())`.
    - With no unsaved edits, the values follow the baseline. With unsaved edits they are kept, restricted to params still declared, with new params taking the baseline value.
    - Our own writes update the stored sidecar fingerprint.

- [ ] **Step 1: Write failing tests** in `test/scad/scad_customizer_test.dart`. Replace the `saveAsDefault` and `saveToProject` tests; every test uses `FakeScadRenderer`, a temp dir, and records `remember` calls and `copyInto` args.
  - `opens on the remembered set, else the first`: sidecar `{A:{w:'1'},B:{w:'2'}}`. With `rememberedSet: () => 'B'`, values `w == 2`. With `() => null`, `w == 1`.
  - `generate never writes the sidecar`: setValue, generate. The sidecar bytes are unchanged, `isDirty` is true, and there is no "Last used" set.
  - `save writes the selected set only and keeps foreign keys`: a set `A` with `{w:'1', old:'x'}` and another set `B`. After setValue `w=5` and save, the file has `A == {w:'5', old:'x'}`, `B` is unchanged, `isDirty` is false, and `remember` was called with `'A'`.
  - `saveAsNew validates and selects`: `saveAsNew('A')` throws `ArgumentError`, and so does `saveAsNew('  ')`. `saveAsNew(' Wide ')` gives `setNames.last == 'Wide'` and `selectedSet == 'Wide'`, and leaves set `A` unchanged.
  - `rename keeps order and remembers; delete falls back to first`.
  - `selectSet loads values and remembers`.
  - `exportStl names <stem>-<set>.stl and saves first when dirty`: with set `Wide` selected, setValue then exportStl. The sidecar has the new value, and `copyInto`'s file basename is `bracket-Wide.stl`.
  - `exportStl renders again when the last generate is stale`: generate with `w=1`, setValue `w=2`, exportStl. The fake's last `renderValues` has `w:'2'`.
  - `exportStl with an unparsable sidecar exports <stem>.stl and writes nothing`: the sidecar text is `{bad`. Expect `copyInto` basename `bracket.stl`, the file text still `{bad`, and `sidecarError` non-null.
  - `exportStl with no set throws StateError`.
  - `external change while dirty keeps edits, refreshes baseline`:
    - setValue `w=9`, then rewrite the sidecar externally, `A:{w:'3'}`, and bump its mtime. After `ensureLoaded`: `values['w'] == 9`, `isDirty` is true, and after `resetToOriginal`/`selectSet('A')` the baseline shows `w == 3`.
    - With no edits, the same external change gives `values['w'] == 3`.
  - `external delete of the selected set while dirty keeps edits on the effective set`.
  - `missing param in a set compares against the declared default`: set `A` has no `h` and the file's `h = 4`. After load `isDirty` is false; after setValue `h=5` it is true.
  - Update `test/app/scad_save_test.dart`: `exportStl copies <stem>-<set>.stl into the root and the index shows it`.
- [ ] **Step 2: Run** `flutter test test/scad/scad_customizer_test.dart test/app/scad_save_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** per the interfaces. Remove `saveAsDefault`, `saveToProject`, `outputFileName` and `_saveCounter`'s old use (keep a counter for unique temp dirs).
- [ ] **Step 4: Run** `flutter test test/scad test/app`. Expected: PASS.
- [ ] **Step 5: Commit** with `git commit -m "feat(scad): named sets with explicit save and Export STL in the customizer"`.

### Task 5: Customize form — set picker, dialogs, buttons

**Files:**
- Modify: `lib/ui/previews/scad_customize_section.dart`, `lib/ui/details_pane.dart` (the comment on `_loaded`)
- Test: `test/ui/scad_customize_section_test.dart`, `test/ui/details_pane_test.dart`

**Interfaces:**
- Consumes: Task 4's `ScadCustomizer` API.
- Produces these widget keys, which the tests use:
  - `customize-set-picker`, a `DropdownButton<String>`. Its items are labelled with the name, plus `' •'` on the selected one when `isDirty`.
  - `customize-save`, `customize-save-as-new`, `customize-set-menu` (a `PopupMenuButton` with items `customize-rename` and `customize-delete`), `customize-export`, `customize-generate`, `customize-cancel`, `customize-reset`.
  - `set-name-field` and `set-name-ok` for the name dialog.
  - `confirm-discard` and `confirm-delete` for the confirm dialogs' primary buttons.

**Layout and behaviour:**

```
Set: [ Wide •  ▾ ]  Save  Save as new…  ⋯
… parameters …
[Generate]  [Export STL | Save & Export STL]  Reset to original
```

- **Export button label:**
  - `Save & Export STL` when `isDirty && sidecarError == null`, or when no set is selected and the sidecar parses.
  - `Export STL` otherwise.
  - It is enabled unless `status == rendering`.
- **No set selected and a parsable sidecar:** Save and the export button open the name dialog (title `Save parameter set`). On OK they call `saveAsNew(name)`; export then calls `exportStl()`.
- **The name dialog** shows `setNameError` live under the field and disables OK while it is non-null.
- **Picker:**
  - Choosing another set while `isDirty` opens "Discard changes to <set>?" (`Discard` / `Cancel`). It calls `selectSet` only on Discard.
  - With no sets the picker shows the hint `No saved sets`.
- **Save** is enabled only when `isDirty` or no set is selected.
- **Delete** confirms "Delete set <name>?".
- **Unparsable sidecar:**
  - The picker is replaced by the existing `customize-sidecar-error` text.
  - Save, Save as new and the set menu are disabled.
  - Export reads `Export STL`.
- Errors thrown by actions go through the existing `_guard` snackbar.
- `customize-default` and "Save as default" are removed.

- [ ] **Step 1: Write failing widget tests** in `test/ui/scad_customize_section_test.dart`. Replace the tests for the old Save to project / Save as default buttons:
  - `picker lists sets and marks the dirty one`: with sets `A,B`, both items appear. After editing a param, the selected item reads `A •` and the export button reads `Save & Export STL`.
  - `switching with unsaved changes asks to discard`: Cancel keeps `A` and the edit; Discard selects `B` with B's values.
  - `save as new asks for a name and rejects a duplicate`: typing `A` shows `A set named "A" already exists` and OK is disabled; typing `Wide` then OK selects `Wide`.
  - `no sets: Save & Export asks for a name, then exports`: the fake `copyInto` receives `bracket-Wide.stl`.
  - `delete confirms and falls back`.
  - `unparsable sidecar disables set actions; export reads Export STL`.
  - In `details_pane_test.dart`: `no Save as default button`, i.e. `find.byKey(ValueKey('customize-default'))` finds nothing.
- [ ] **Step 2: Run** `flutter test test/ui/scad_customize_section_test.dart test/ui/details_pane_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the layout and behaviour above.
- [ ] **Step 4: Run** `flutter test` and `flutter analyze`. Expected: all pass, `No issues found!`.
- [ ] **Step 5: Commit** with `git commit -m "feat(ui): set picker, Save / Save as new / Rename / Delete, Export STL"`.
