# OpenSCAD preview, customizer and build number — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `.scad` files get thumbnails, 3D preview and a MakerWorld-style customizer (generate, save STL to the project, "Last used"/"Default" parameter sets), rendered by an OpenSCAD snapshot bundled in the app; release builds carry an auto-incremented build number shown in the UI.

**Architecture:** A gitignored `vendor/openscad/OpenSCAD.app` (fetched by `scripts/fetch-deps.sh`) is copied into the app bundle by an Xcode build phase. A Dart `OpenScadRenderer` runs it as a child process and caches results; the indexer uses it for thumbnails, the loopback server for the viewer, and a per-file `ScadCustomizer` controller for the details-pane form. Parameters are parsed in Dart; parameter sets live in OpenSCAD's own sidecar `<name>.json`.

**Tech Stack:** Flutter macOS, Dart, sqlite3, three.js viewer (WebView), bash, OpenSCAD development snapshot (Manifold backend), `package_info_plus` (new).

**Spec:** `docs/superpowers/specs/2026-12-04-openscad-and-build-number-design.md`

## Global Constraints

- The app never writes to a `.scad` file.
- Sidecar `<name>.json` writes are read-modify-write: every set and key other than `"Default"` / `"Last used"` survives unchanged. A sidecar that fails to parse is never written.
- Set names are exactly `Default` and `Last used`. Sidecar shape: `{"fileFormatVersion": "1", "parameterSets": {<set>: {<param>: <string value>}}}`.
- Missing or broken bundled OpenSCAD must never crash the app; `.scad` files then show as plain "OpenSCAD source" cards and the details pane says the renderer is unavailable.
- A `.scad` counts as a model (cards, viewer, stepping, project detection, mosaics) only when it rendered to geometry, i.e. its index record has a thumbnail.
- Thumbnail render timeout: 120 s. At most 2 `.scad` thumbnail renders run at once.
- Rendering runs with the `.scad`'s folder as working directory; no system library folders.
- The build number increments only in `scripts/release.sh`; the script never commits. Debug builds show `dev`.
- OpenSCAD source: `https://files.openscad.org/snapshots/`, files `OpenSCAD-YYYY.MM.DD.dmg` with `.sha256` next to them; local cache `vendor/openscad/` (gitignored).
- Package import prefix is `package:print_browser/`.

## Review Focus

1. **Sidecar written by desktop OpenSCAD with extra sets, unknown top-level keys or odd formatting** — they must survive a Save as default. Test in Task 5 (`keeps foreign sets and keys`).
2. **`.scad` that `include`s a sibling file** — must render (working directory = file's folder). Test in Task 6 integration (`renders with relative include`).
3. **Generate pressed twice quickly / file deselected mid-render** — the first render is cancelled, its process killed, and only the latest result is shown. Test in Task 9 (`second generate cancels the first`).
4. **Parameter names and values that are hostile in file names** (`/`, `:`, very long strings) — the saved STL name stays valid and ≤ 200 bytes. Test in Task 9 (`sanitizes and truncates`).
5. **Sidecar edited outside the app** — the next scan re-renders the `.scad` thumbnail with the new Default. Test in Task 7 (`sidecar change re-renders sibling scad`).

---

### Task 1: Build number in release script and UI

**Files:**
- Modify: `scripts/release.sh`
- Modify: `pubspec.yaml` (add `package_info_plus`)
- Create: `lib/ui/version_label.dart`
- Modify: `lib/ui/browser_screen.dart:377-384` (tree slot becomes a `Column` with the tree `Expanded` and `VersionLabel` below)
- Test: `test/ui/version_label_test.dart`, `test/scripts/bump_build_test.sh`

**Interfaces:**
- Produces: `class VersionLabel extends StatelessWidget { const VersionLabel({super.key, this.text}); }`. `text` is injected in tests; when null it resolves via `versionLabelText()`.
- Produces: `Future<String> versionLabelText()` → `'dev'` when `!kReleaseMode`, else `'v${info.version} (${info.buildNumber})'` from `PackageInfo.fromPlatform()`.

- [ ] **Step 1: Write the failing widget test.** `VersionLabel(text: 'v1.0.0 (42)')` renders that text with `ValueKey('version-label')`, font size ≤ 11, color `colorScheme.outline`, right-aligned.
- [ ] **Step 2: Run** `flutter test test/ui/version_label_test.dart`. Expected: FAIL (file missing).
- [ ] **Step 3: Implement `VersionLabel`** with a `FutureBuilder` over `versionLabelText()` when `text` is null (shows nothing while loading). Add `package_info_plus` with `flutter pub add package_info_plus`. Place it under the tree in `browser_screen.dart` with 4 px padding.
- [ ] **Step 4: Write `test/scripts/bump_build_test.sh`.** It copies a pubspec containing `version: 1.0.0+41` to a temp dir, runs `scripts/release.sh --bump-only <tempdir>/pubspec.yaml`, and asserts the line is now `version: 1.0.0+42` and nothing else changed (`diff` against the expected file). Run it: FAIL.
- [ ] **Step 5: Implement the bump in `release.sh`** as a function `bump_build <pubspec>`. It rewrites `version: X.Y.Z+N` to `+N+1` with `sed -E -i ''` and prints `Build N+1`. `--bump-only <file>` runs only that and exits. A normal run bumps `pubspec.yaml` before `flutter build macos --release`.
- [ ] **Step 6: Run** both tests and `flutter analyze`. Expected: PASS, no issues.
- [ ] **Step 7: Commit** `feat: build number bumped by release.sh and shown under the folder tree`.

### Task 2: Fetch and embed the OpenSCAD snapshot

**Files:**
- Create: `scripts/fetch-deps.sh`
- Modify: `scripts/release.sh` (call fetch before building)
- Modify: `.gitignore` (add `/vendor/`)
- Modify: `macos/Runner.xcodeproj/project.pbxproj` (new Run Script phase "Embed OpenSCAD" in the Runner target, after "Copy Bundle Resources")
- Modify: `README.md` (Requirements/Develop: run `scripts/fetch-deps.sh` once; no OpenSCAD install needed; snapshots auto-update on release)

**Interfaces:**
- Produces: on disk, `vendor/openscad/OpenSCAD.app` plus `vendor/openscad/VERSION` containing e.g. `2026.12.04`.
- Produces: in the built app, `Print Manager.app/Contents/Resources/OpenSCAD.app` (only when the vendor copy exists).

- [ ] **Step 1: Write `fetch-deps.sh`.**
  - Parse the listing for `OpenSCAD-(\d{4}\.\d{2}\.\d{2})\.dmg` and take the highest date.
  - If `VERSION` equals it, print `OpenSCAD <v> (up to date)` and exit 0.
  - Otherwise download the dmg and its `.sha256` to a temp dir and verify with `shasum -a 256 -c` (filename-adjusted). Attach with `hdiutil attach -nobrowse -readonly -mountpoint <tmp>`, `ditto` `OpenSCAD.app` into `vendor/openscad/OpenSCAD.app.new`, detach, then swap `.new` in, replacing the old copy, and write `VERSION`.
  - Any failure (no network, listing parse, checksum): if a cached copy exists, print `warning: keeping OpenSCAD <cached>: <reason>` and exit 0; with no cached copy, exit 1.
  - Finally run `vendor/openscad/OpenSCAD.app/Contents/MacOS/OpenSCAD --version` and print it.
- [ ] **Step 2: Run** `scripts/fetch-deps.sh` twice. Expected: the first run downloads and prints a version; the second prints `(up to date)`. Then run it with networking pointed at a bad URL (an env override `OPENSCAD_SNAPSHOTS_URL=http://127.0.0.1:9/`). Expected: a warning, exit 0.
- [ ] **Step 3: Confirm the CLI flags** against this snapshot: `OpenSCAD --help` lists `--backend` (expect `manifold`) and `--export-format` (expect `binstl`). Record the exact working flags in a comment at the top of `lib/scad/openscad_renderer.dart` (Task 6). If the flag is spelled differently (e.g. `--enable=manifold`), Task 6 uses that spelling.
- [ ] **Step 4: Add the Xcode Run Script phase.**
  - With `SRC="$PROJECT_DIR/../vendor/openscad/OpenSCAD.app"` and `DEST="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Resources/OpenSCAD.app"`: if `SRC` exists, `rsync -a --delete "$SRC/" "$DEST/"`; else `rm -rf "$DEST"`.
  - Declare no input/output files and set `alwaysOutOfDate = 1`.
- [ ] **Step 5: `release.sh`** runs `scripts/fetch-deps.sh` before the build. Its non-zero exit aborts the release.
- [ ] **Step 6: Verify.** Run `scripts/release.sh`, then run `"/Applications/Print Manager.app/Contents/Resources/OpenSCAD.app/Contents/MacOS/OpenSCAD" --version` and `codesign --verify --deep --strict "/Applications/Print Manager.app"`. Expected: a version is printed, and verify reports no error. If verify fails, add `codesign --force --deep -s - "$DEST"` to the build phase and re-run. Also run `flutter run -d macos` and check that the debug bundle contains `Contents/Resources/OpenSCAD.app`. Check the embedded OpenSCAD.app carries its GPL license text (`find … -iname 'COPYING*' -o -iname 'LICENSE*'`); if it does not, `fetch-deps.sh` also downloads `https://raw.githubusercontent.com/openscad/openscad/master/COPYING` into `OpenSCAD.app/Contents/Resources/COPYING`.
- [ ] **Step 7: Commit** `build: fetch OpenSCAD snapshot into vendor/ and embed it in the app`. `vendor/` stays uncommitted.

### Task 3: `scad` file kind and "model entry" rule

**Files:**
- Modify: `lib/core/file_kind.dart` (add `FileKind.scad`, `'scad' => FileKind.scad`)
- Modify: `lib/index/records.dart` (add `isModelEntry`)
- Modify: `lib/index/index_db.dart:10-19` (`FileKind.scad: 8`)
- Modify: `lib/index/folder_info.dart:7-12` (`FileKind.scad => 3`)
- Modify: `lib/index/indexer.dart:410` (`_finish` counts `isModelEntry(e)`)
- Modify: `lib/app/app_state.dart:31` (Models filter includes `FileKind.scad`), `:312` (`isModelEntry`)
- Modify: `lib/ui/double_click.dart:49` (`isModelEntry`)
- Modify: `lib/ui/entry_thumbnail.dart:9-16` (`FileKind.scad => Icons.code`)
- Modify: `lib/ui/details_pane.dart:370` (project model list also includes `.scad` entries where `isModelEntry`)
- Test: `test/core/file_kind_test.dart`, `test/index/indexer_test.dart`, `test/ui/entry_cards_test.dart`

**Interfaces:**
- Produces: `FileKind.scad`; `bool isModelEntry(EntryRecord e)` = `isModelKind(e.kind) || (e.kind == FileKind.scad && e.thumbPath != null)`. `isModelKind` stays STL/3MF only.

- [ ] **Step 1: Write failing tests.**
  - `kindForPath('/a/B.SCAD') == FileKind.scad`.
  - `isModelEntry` is true for a scad record with `thumbPath: 't.png'` and false without.
  - In `indexer_test`: a tree `{'lib/helpers.scad': 'module m(){}'}` keeps `lib` non-project (no renderer is injected yet, so no thumbnail).
  - The card for a scad entry without a thumbnail shows `Icons.code`.
- [ ] **Step 2: Run** `flutter test test/core test/index test/ui/entry_cards_test.dart`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the edits listed under Files. The Dart switches over `FileKind` are exhaustive, so `flutter analyze` lists every switch still missing `scad`. For the details-pane preview switch, temporarily group `scad` with `other` (Task 10 replaces this).
- [ ] **Step 4: Run** `flutter test && flutter analyze`. Expected: all PASS, no issues.
- [ ] **Step 5: Commit** `feat: scad file kind; scad counts as a model only once rendered`.

### Task 4: Customizer parameter parser

**Files:**
- Create: `lib/scad/scad_params.dart`
- Test: `test/scad/scad_params_test.dart`

**Interfaces:**
- Produces:
  ```dart
  enum ParamWidget { number, slider, dropdown, checkbox, text, vector }
  class ScadOption { const ScadOption(this.value, this.label); final Object value; final String label; }
  class ScadParam {
    final String name, group, description;   // group '' when none
    final Object defaultValue;               // num | bool | String | List<num>
    final ParamWidget widget;
    final num? min, max, step;               // slider only
    final List<ScadOption> options;          // dropdown only
    final int? maxLength;                    // text only
  }
  List<ScadParam> parseScadParams(String source);
  ```

- [ ] **Step 1: Write failing tests.** Each case is one `test(...)` over a small source string:
  - `width = 120; // [50:200]` → slider, min 50, max 200, step null, default 120.
  - `h = 5; // [1:0.5:10]` → slider, min 1, step 0.5, max 10.
  - `shape = "round"; // [round, square]` → dropdown, options with label = value.
  - `size = 20; // [10:Small, 20:Large]` → dropdown, options `(10,'Small')`, `(20,'Large')`, default 20.
  - `lid = true;` → checkbox. `label = "Hi"; // 8` → text, maxLength 8. `v = [1, 2, 3];` → vector. `t = 2.5;` → number.
  - `// Wall thickness` on the line above → description `'Wall thickness'`.
  - `/* [Size] */` before → group `'Size'`. Parameters after `/* [Hidden] */` are excluded.
  - Assignments after the first top-level `module` or `function` are excluded.
  - Non-literal values (`w = a * 2;`) are excluded.
  - Strings with `//` or `;` inside quotes parse correctly. A `/* ... */` block comment that is not a group header is ignored.
- [ ] **Step 2: Run** `flutter test test/scad/scad_params_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement `parseScadParams`.** It is a line-oriented scanner that tracks `{}` depth and block comments. Only depth-0 assignments before the first depth-0 `module`/`function` keyword count. Values are parsed by a small literal parser (number, quoted string with escapes, `true`/`false`, `[num, …]`); anything else is skipped.
- [ ] **Step 4: Run** the tests. Expected: PASS.
- [ ] **Step 5: Commit** `feat: parse OpenSCAD customizer parameters`.

### Task 5: Parameter sets sidecar

**Files:**
- Create: `lib/scad/param_sets.dart`
- Test: `test/scad/param_sets_test.dart`

**Interfaces:**
- Consumes: `ScadParam` (Task 4).
- Produces:
  ```dart
  const defaultSetName = 'Default', lastUsedSetName = 'Last used';
  String sidecarPathFor(String scadPath);                  // same dir, .json
  class ParamSets {
    static ParamSets? read(String sidecarPath);            // null if file missing; throws FormatException if unparsable
    Map<String, String>? set(String name);
    void put(String name, Map<String, String> values);     // in-memory
    void write(String sidecarPath);                        // atomic tmp+rename, preserves all other content
  }
  String encodeScadValue(Object v);                        // 120 -> "120", 2.5 -> "2.5", true -> "true", "abc" -> "abc", [1,2] -> "[1, 2]"
  Object decodeScadValue(String s, ScadParam p);           // by p.defaultValue's type; falls back to default on bad input
  Map<String, Object> effectiveValues(List<ScadParam> params, ParamSets? sets, {required bool preferLastUsed});
  ```
  `effectiveValues` applies, in order: the file defaults, then `Default`, then (if `preferLastUsed`) `Last used`. Names not in `params` are ignored.

- [ ] **Step 1: Write failing tests.**
  - `keeps foreign sets and keys`: the input JSON has the sets `"Mine"` and `"Default"` and a top-level `"extra": 1`. After `put('Default', …)` and `write`, the parsed output still has `Mine` with identical values and `extra: 1`.
  - `creates file when missing`: the output is `{"fileFormatVersion":"1","parameterSets":{"Default":{...}}}`.
  - `unparsable throws`: `read` throws `FormatException`, and the file bytes are unchanged afterwards.
  - Encode/decode round-trip for each type.
  - `effectiveValues` precedence: Last used > Default > file, with unknown names ignored.
- [ ] **Step 2: Run** `flutter test test/scad/param_sets_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement.** Keep the whole decoded JSON map and replace only `parameterSets[name]`. Write with `JsonEncoder.withIndent('    ')`.
- [ ] **Step 4: Run** the tests. Expected: PASS.
- [ ] **Step 5: Commit** `feat: read and write OpenSCAD parameter-set sidecars`.

### Task 6: OpenSCAD renderer service

**Files:**
- Create: `lib/scad/openscad_renderer.dart`
- Test: `test/scad/openscad_renderer_test.dart` (unit tests with a fake executable script), `test/scad/openscad_integration_test.dart` (real binary; skipped when absent)

**Interfaces:**
- Consumes: `ParamSets`, `sidecarPathFor`, `encodeScadValue` (Task 5).
- Produces:
  ```dart
  sealed class ScadResult {}
  class ScadOk extends ScadResult { final String stlPath; }
  class ScadEmpty extends ScadResult { final String log; }
  class ScadError extends ScadResult { final String log; }      // includes timeout ("Timed out after Ns")
  class ScadCancelled extends ScadResult {}
  class ScadUnavailable extends ScadResult {}

  class RenderCancel { void cancel(); bool get isCancelled; Future<void> get whenCancelled; }

  abstract interface class ScadRenderService {
    bool get available;
    /// Renders with the sidecar's "Default" set if present, else file values. Cached.
    Future<ScadResult> renderDefault(String scadPath, {Duration timeout = const Duration(seconds: 120)});
    /// Renders [values] (all as encoded strings) to a fresh file under the generated dir.
    Future<ScadResult> renderValues(String scadPath, Map<String, String> values, {RenderCancel? cancel});
    /// Cache key part for a scad's sidecar: its mtime in ms, or 0 when missing.
    int sidecarStamp(String scadPath);
  }

  class OpenScadRenderer implements ScadRenderService {
    OpenScadRenderer({required String? executable, required String cacheDir, int maxDefaultJobs = 2});
    static Future<OpenScadRenderer> create({required String cacheDir});   // locates + probes `--version` (15 s timeout)
  }
  String? locateBundledOpenScad();   // env PRINT_MANAGER_OPENSCAD, else <exe dir>/../Resources/OpenSCAD.app/Contents/MacOS/OpenSCAD; null if not a file
  ```
- Command: `[exe, '-o', out, '--export-format', 'binstl', <manifold flag from Task 2 Step 3>, ('-p', json, '-P', set)?, scadPath]`, with `workingDirectory: dirname(scadPath)`.
  - `renderDefault` passes the real sidecar and `-P Default` only when that set exists.
  - `renderValues` writes a temp JSON with one set `PrintManager`.
- Cache:
  - `renderDefault` uses `<cacheDir>/default/<sha1(path|size|mtime|sidecarStamp)>.stl`; a hit returns `ScadOk` without spawning anything.
  - `renderValues` writes to `<cacheDir>/generated/<timestamp>-<n>.stl`.
  - Directories are created lazily, because the cache dir can be wiped on a root change.
- Classification:
  - Exit 0 and output file larger than 84 bytes → `ScadOk`.
  - Otherwise, combined stdout and stderr matching `/top.level object is empty|no top.level geometry/i` → `ScadEmpty`.
  - Otherwise → `ScadError(log)`, where `log` is the last 4000 chars.
- Timeout or cancel kills the process (`Process.kill`) and deletes partial output.
- `maxDefaultJobs` limits concurrent `renderDefault` calls. `renderValues` is not limited.

- [ ] **Step 1: Write failing unit tests** using a fake executable (a temp shell script whose behaviour is chosen by an env var):
  - exit 0 + writes 200 bytes → `ScadOk`.
  - prints `WARNING: Current top level object is empty.` and exits 1 → `ScadEmpty`.
  - prints `ERROR: Parser error` and exits 1 → `ScadError` containing that text.
  - sleeps 5 s with a timeout of 200 ms → `ScadError` containing `Timed out`, and no leftover output file.
  - cancel during sleep → `ScadCancelled`.
  - a second `renderDefault` with unchanged inputs does not spawn: the fake appends to a log file, which has 1 line.
  - with 3 concurrent `renderDefault` calls and `maxDefaultJobs: 2`, at most 2 run at once (the fake records start/end timestamps).
  - `executable: null` → `available == false`, and every call returns `ScadUnavailable`.
  - `renderDefault` passes `-P Default` iff the sidecar has that set (the fake echoes its args to the log).
- [ ] **Step 2: Run** `flutter test test/scad/openscad_renderer_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement `OpenScadRenderer`** using `Process.start`, then run the unit tests. Expected: PASS.
- [ ] **Step 4: Write the integration test**, skipped unless `vendor/openscad/OpenSCAD.app/Contents/MacOS/OpenSCAD` exists:
  - `cube([10,20,30]);` → `ScadOk`, and `parseStl` gives a bounding box of 10×20×30.
  - `module m(){cube(1);}` → `ScadEmpty`.
  - `renders with relative include`: `include <part.scad>` where a sibling `part.scad` holds `cube(5);` → `ScadOk`.
  - `renderValues` with `{'w': '42'}` on `w = 10; // [1:100]\ncube([w,1,1]);` → x size 42.
  - The `Default` set in a sidecar is honoured by `renderDefault`.
- [ ] **Step 5: Run** `flutter test test/scad/openscad_integration_test.dart`. Expected: PASS, or skipped when there is no vendor copy. Run it at least once with the vendor copy present.
- [ ] **Step 6: Commit** `feat: OpenSCAD renderer service with cache, timeout and cancel`.

### Task 7: Indexer renders `.scad` thumbnails

**Files:**
- Modify: `lib/index/indexer.dart` (constructor, `_thumbFile`, `_extractOne`, `_sync` sibling rule)
- Modify: `lib/main.dart` (`openIndex` passes the renderer)
- Modify: `test/fixtures/fakes.dart` (add `FakeScadRenderer implements ScadRenderService`)
- Test: `test/index/indexer_test.dart`

**Interfaces:**
- Consumes: `ScadRenderService`, `ScadResult` (Task 6); `isModelEntry` (Task 3).
- Produces:
  - `Indexer({…, ScadRenderService? scad})`.
  - `FakeScadRenderer` with a `Map<String, ScadResult> results` keyed by scad path, `List<String> calls`, `available` settable, and `sidecarStamp` reading the real file's mtime.

- [ ] **Step 1: Write failing tests** (the `FakeScadRenderer` returns `ScadOk` pointing at a fixture `binaryStl(unitTetra)` file):
  - A rendered scad gets a `thumbPath`, and its folder becomes a project.
  - A `ScadEmpty` scad has no thumb, is not counted as failed, and its folder stays non-project.
  - A `ScadError` scad has no thumb and `ScanStats.failed == 1`.
  - `scad: null` or `available == false` → no thumb, no failure, no render call.
  - `sidecar change re-renders sibling scad`: scan, then rewrite `x.json` with a new mtime, then scan again. The renderer is called a second time for `x.scad`, and the record's `thumbPath` differs (the key includes `sidecarStamp`).
  - Deleting `x.json` also re-renders `x.scad`.
  - An unchanged second scan makes no render call.
- [ ] **Step 2: Run** `flutter test test/index/indexer_test.dart`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement.**
  - `_thumbFile` appends `|${scad.sidecarStamp(path)}` to the key for scad files.
  - The `FileKind.scad` case in `_extractOne`: on a thumb hit, return it. Otherwise call `renderDefault`. On `ScadOk`, call `Isolate.run(() => _extractFile(stlPath, FileKind.stl, thumb))`; on `ScadError`, return `_Extracted(failed: true)`; on anything else, return `_Extracted()`.
  - In `_sync`, after `changedFiles` and `gone` are known: for each changed or gone path ending in `.json` whose same-stem `.scad` is in `found` and not already changed, add `(thatScad, false)` to `changedFiles`.
- [ ] **Step 4: Wire it up.** In `main.dart`, create `final scad = await OpenScadRenderer.create(cacheDir: p.join(support, 'cache', 'scad'))` before `openIndex` and pass `scad: scad` to `Indexer`.
- [ ] **Step 5: Run** `flutter test && flutter analyze`. Expected: PASS.
- [ ] **Step 6: Commit** `feat: index scad files with OpenSCAD-rendered thumbnails`.

### Task 8: Server and viewer serve scad renders

**Files:**
- Modify: `lib/server/local_server.dart`
- Modify: `assets/viewer/viewer.js:38-39` (accept `.scad`: it arrives as STL)
- Modify: `lib/main.dart` (`LocalServer.start(..., scadMesh: …)`)
- Modify: `test/fixtures/fakes.dart` (`FakeServer.generatedViewerUri`)
- Test: `test/server/local_server_test.dart`

**Interfaces:**
- Consumes: `ScadRenderService.renderDefault` (Task 6).
- Produces:
  - `LocalServer.start({…, Future<String?> Function(String scadPath)? scadMesh})`.
  - `viewerUri(path)` points `.scad` at `/<token>/scad?path=`.
  - `Uri generatedViewerUri(String stlFile)` registers `stlFile` in an allow-set and returns a viewer URI whose `file` is `/<token>/generated?path=<stlFile>`.
  - Only registered paths are served there; any other path gets 403.

- [ ] **Step 1: Write failing tests.**
  - `/scad` for a scad inside the root calls `scadMesh` and serves its STL bytes with `model/stl`.
  - `scadMesh` returning null → 422.
  - A scad outside the root → 403 without calling `scadMesh`.
  - A `/generated` path that was never registered → 403. A registered one → 200 with its bytes.
  - `viewerUri('/r/a.scad')`'s `file` parameter contains `/scad`.
- [ ] **Step 2: Run** `flutter test test/server/local_server_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the routes, reusing `_checkedFile` for `/scad`. Update `viewer.js` to `name.endsWith('.stl') || name.endsWith('.3mf') || name.endsWith('.scad')`. In `main.dart`, pass `scadMesh: (p) async => switch (await scad.renderDefault(p)) { ScadOk(:final stlPath) => stlPath, _ => null }`. `scad` becomes a field the server code can reach: pass it into `PrintBrowserApp`.
- [ ] **Step 4: Run** `flutter test && flutter analyze`. Expected: PASS.
- [ ] **Step 5: Commit** `feat: viewer shows rendered scad files and generated models`.

### Task 9: Customizer controller

**Files:**
- Create: `lib/scad/scad_customizer.dart`
- Modify: `lib/app/app_state.dart` (holds the controllers; new public `refreshFolderIndex`)
- Test: `test/scad/scad_customizer_test.dart`

**Interfaces:**
- Consumes: Tasks 4–6. `AppState.moveOrCopy(sources, destDir, copy: true)` (existing, `lib/app/organize_actions.dart:57`) for saving, which gives the clash dialog and refresh.
- Produces:
  ```dart
  enum CustomizeStatus { idle, rendering, done, failed }
  class ScadCustomizer extends ChangeNotifier {
    ScadCustomizer({
      required String scadPath,
      required ScadRenderService renderer,
      required Future<void> Function(String file, String destDir) copyInto,
      required void Function(String folder) refreshFolder,
    });
    Future<void> load();                    // reads source + sidecar
    List<ScadParam> get params;
    Map<String, Object> get values;
    String? get sidecarError;               // non-null => sets are read-only
    CustomizeStatus get status;
    String? get error;                      // OpenSCAD log on failure
    String? get generatedStl;
    void setValue(String name, Object value);
    Future<void> generate();                // cancels a running render first; on ScadOk writes "Last used"
    void cancel();
    Future<void> saveToProject();           // needs generatedStl
    Future<void> saveAsDefault();           // writes "Default", then refreshFolder(dirname)
    void resetToOriginal();                 // values := file defaults; sets untouched
  }
  String outputFileName(String scadName, List<ScadParam> params, Map<String, Object> values);
  // AppState:
  ScadCustomizer customizerFor(String scadPath);   // cached per path; all disposed on root change
  void refreshFolderIndex(String folder);          // unawaited indexer.refreshFolder
  ScadRenderService? get scad;                     // new optional ctor param `scad`
  ```
- `load` uses `effectiveValues(..., preferLastUsed: true)`. An unparsable sidecar sets `sidecarError = 'Could not read <name>.json; parameter sets are not saved'` and falls back to file values.
- `outputFileName`:
  - Format: `'<stem> (<p>=<v>, …).stl'` over the parameters whose value differs from `defaultValue`, in declaration order. Bools print as `true`/`false`, vectors as `[1,2]`.
  - Replace `/` and `:` with `-`, and strip control characters.
  - If the name would exceed 200 UTF-8 bytes, drop trailing `p=v` items and end with `, …)`.
  - No differences → `'<stem>.stl'`.
- `saveToProject` copies `generatedStl` to `<cache>/scad/out/<n>/<outputFileName>` and then calls `copyInto(thatFile, dirname(scadPath))`.

- [ ] **Step 1: Write failing tests** (with `FakeScadRenderer` and a temp dir):
  - `load` picks Last used over Default over file values.
  - `generate` → `rendering`, then `done`, with `generatedStl` set and the sidecar `Last used` containing the encoded values.
  - A failing render → `failed`, `error` set, sidecar not written.
  - `second generate cancels the first`: the fake's first render waits on a completer. Call `generate()` twice; the first call's `RenderCancel.isCancelled` is true, and the final `generatedStl` comes from the second.
  - `saveAsDefault` writes `Default`, keeps foreign sets, and calls `refreshFolder` with the scad's folder.
  - `resetToOriginal` sets the values to file defaults and leaves the sidecar unchanged.
  - With an unparsable sidecar, `generate` succeeds and the file bytes are unchanged.
  - `outputFileName`: the spec example `box (width=120, lid=false).stl`; no-change → `box.stl`; `sanitizes and truncates` (a 500-char string value gives ≤ 200 bytes, ends with `, …).stl`, and has no `/`).
  - `saveToProject` calls `copyInto` with a file named by `outputFileName` and the scad's folder.
- [ ] **Step 2: Run** `flutter test test/scad/scad_customizer_test.dart`. Expected: FAIL.
- [ ] **Step 3: Implement** the controller and the AppState additions. In `main.dart`, `copyInto` is wired to `(f, d) => state.moveOrCopy([f], d, copy: true)`.
- [ ] **Step 4: Run** `flutter test && flutter analyze`. Expected: PASS.
- [ ] **Step 5: Commit** `feat: scad customizer controller with parameter sets and save to project`.

### Task 10: Customize UI and scad previews

**Files:**
- Create: `lib/ui/previews/scad_customize_section.dart`
- Modify: `lib/ui/details_pane.dart` (`_preview` and `_body` for `FileKind.scad`)
- Modify: `lib/ui/previews/model_preview.dart` (optional `generatedStl`)
- Modify: `lib/ui/large_model_viewer.dart:95` (use the generated URI when the customizer has one)
- Test: `test/ui/scad_customize_section_test.dart`, `test/ui/details_pane_test.dart`, `test/ui/large_model_viewer_test.dart`

**Interfaces:**
- Consumes: `ScadCustomizer` and `AppState.customizerFor` (Task 9); `LocalServer.generatedViewerUri` (Task 8); `isModelEntry` (Task 3).
- Produces: `class ScadCustomizeSection extends StatelessWidget { const ScadCustomizeSection({super.key, required this.customizer}); }`. `ModelPreview(..., String? generatedStl)`: when non-null, it shows 3D at once using `server.generatedViewerUri(generatedStl)`.

Behaviour:
- **Preview for a scad entry.**
  - `isModelEntry` → `ModelPreview`, passing `generatedStl` from its customizer.
  - Otherwise, a generic `Icons.code` box with `ValueKey('scad-source')` and the caption "OpenSCAD source".
  - When `scad.available` is false, the caption is "OpenSCAD renderer unavailable".
  - When the last index render failed, the section shows the `error` from a `renderDefault` result fetched on selection.
- **Body.** `ScadCustomizeSection` is shown only when `available` and `params.isNotEmpty`.
  - Parameters are grouped in `ExpansionTile`s by group (no group → no tile header).
  - Widgets: slider + numeric field (`ValueKey('param-<name>')`), `DropdownButton`, `Checkbox`, `TextField` (maxLength), one numeric field per vector element.
  - Buttons, keys `customize-generate`, `customize-cancel` (only while rendering), `customize-save`, `customize-default`, `customize-reset`:
    - **Generate**; **Cancel** while rendering.
    - **Save to project** (enabled when `generatedStl != null`).
    - **Save as default** (disabled when `sidecarError != null`).
    - **Reset to original**.
  - `error` appears in a monospace selectable box below the buttons; `sidecarError` is a small warning line.
- **Large viewer.** If the viewer path is a scad and `customizerFor(path).generatedStl` is non-null, use `generatedViewerUri`.

- [ ] **Step 1: Write failing widget tests** (`FakeScadRenderer`, `FakeServer`):
  - One field of the right widget type per parameter.
  - Editing a slider then tapping Generate calls `renderValues` with the encoded value.
  - Save is disabled before Generate and enabled after.
  - The Cancel button is visible only while rendering.
  - A sidecar error disables Save as default.
  - A scad without a thumb shows `scad-source`; one with a thumb shows `ModelPreview`.
  - Renderer unavailable → "OpenSCAD renderer unavailable", with no customize section.
  - The large viewer uses the generated URI after a generate.
- [ ] **Step 2: Run** `flutter test test/ui`. Expected: the new tests FAIL.
- [ ] **Step 3: Implement** the section and the edits.
- [ ] **Step 4: Run** `flutter test && flutter analyze`. Expected: PASS.
- [ ] **Step 5: Manual check** with `flutter run -d macos` (vendor copy present) on a folder containing a parametric `.scad`, a library-only `.scad`, and one with a syntax error:
  - The thumbnails appear, and the library folder is not a project.
  - Generate updates the 3D view, and Save to project adds `name (…).stl` to the grid.
  - Save as default re-renders the thumbnail, and Reset restores the file values.
  - Opening the `.json` in desktop OpenSCAD lists `Default` and `Last used`.
  - Temporarily rename `vendor/openscad`, rebuild, and check the app runs with "renderer unavailable".
- [ ] **Step 6: Commit** `feat: customize scad parameters from the details pane`.
