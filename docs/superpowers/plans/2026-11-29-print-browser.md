# Print Browser Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Flutter macOS app that browses, previews and searches the 3D-print collection in a user-chosen folder without modifying it.

**Architecture:** Pure-Dart core (format parsers, thumbnail rasterizer, project detection, SQLite/FTS5 index, incremental indexer) with no Flutter imports, so it is unit-testable with `flutter test`. A small loopback HTTP server serves the bundled three.js viewer and the collection's files to an embedded WKWebView (3D and PDF preview). A Swift method channel provides PDF text (PDFKit) and Finder-style clipboard copy. The Flutter UI sits on one `ChangeNotifier` app state.

**Tech Stack:** Flutter (stable, macOS desktop), Dart 3; packages `sqlite3`, `archive`, `image`, `path`, `path_provider`, `file_selector`, `webview_flutter`, `flutter_markdown`; three.js 0.160.0 (vendored); Swift (PDFKit, AppKit).

**Spec:** `docs/superpowers/specs/2026-11-29-print-browser-design.md`

## Global Constraints

- The app never writes, moves or renames anything inside the root folder in phase 1. All writes go to the app support directory (`path_provider` `getApplicationSupportDirectory()`).
- Cache (`<support>/cache/index.db`, `<support>/cache/thumbs/`) is disposable; deleting it triggers a full rebuild. Settings (`<support>/settings.json`: root path, project overrides) are not in the cache.
- macOS only, run locally, **unsandboxed**: remove `com.apple.security.app-sandbox` from both `macos/Runner/DebugProfile.entitlements` and `Release.entitlements` (network entitlements are then unnecessary for the loopback server).
- Phase 1 formats: thumbnails + 3D for `.stl`, `.3mf`; previews for images (jpg, jpeg, png, webp, gif), pdf, txt, md. Everything else is shown with a generic icon by type. `.zip` is never opened.
- Hide `.DS_Store` and every name starting with `.`.
- Generic subfolder names (case-insensitive): `files`, `images`, `img`, `stl`, `stls`, `models`, `print`, `prints`, `photos`.
- Search covers file/folder names, path segments, text of `.txt`/`.md`/`.pdf`, 3MF `<metadata>` values and object names. FTS5 tokenizer `unicode61 remove_diacritics 2`.
- Representative project thumbnail order: image whose name contains `preview_featured`, then any other image in the project (incl. generic subfolders), then first 3MF embedded thumbnail, then first STL render.
- Thumbnails are 256×256 PNG.
- Vendored JS lives in `assets/viewer/`; the app needs no network at runtime.
- Core code (`lib/core`, `lib/formats`, `lib/thumbnails`, `lib/library`, `lib/index`) must not import Flutter.

## Review Focus

1. **Binary STL whose 80-byte header starts with `solid`** (common from SolidWorks and others) must parse as binary: decide by `fileLength == 84 + 50 * triangleCount`, not by the header text. → test in Task 2.
2. **Very large models** (100 MB+ STL, several million triangles) must not freeze the UI or blow memory: parsing and rendering run in `Isolate.run`, and the renderer draws at most 400,000 triangles (evenly strided). → test in Task 4.
3. **Corrupt or unreadable files** (truncated STL, a `.3mf` that is not a ZIP, an encrypted PDF, a permission-denied file) must yield an entry with no thumbnail/text while the scan keeps going. → test in Task 7.
4. **Odd characters in names** from the real collection (`°`, `+`, `&`, `,`, spaces, a trailing space as in `custom gcode `) must survive indexing, search, the HTTP file server URLs, Open/Reveal and Zip. → tests in Tasks 6, 7, 8.
5. **Reorganizing on disk** (file moved, folder renamed or deleted, then the folder opened or Refresh pressed): the index must converge with no stale entries under the old path, and moved models must not be re-rendered. → test in Task 7.

---

## File Structure

```
pubspec.yaml
assets/viewer/index.html          viewer page (import map → vendor/)
assets/viewer/viewer.js           loads ?file=… with STLLoader/3MFLoader, OrbitControls
assets/viewer/vendor/…            three.module.js, STLLoader.js, 3MFLoader.js, OrbitControls.js, fflate.module.js
lib/main.dart
lib/core/file_kind.dart           FileKind, classification, hidden names
lib/core/mesh.dart                Mesh, Bounds
lib/formats/stl.dart              parseStl
lib/formats/three_mf.dart         readThreeMf, readThreeMfMesh
lib/thumbnails/renderer.dart      renderMeshThumbnail, downscaleImage
lib/library/project_detection.dart FolderNode, FolderRole, detectRoles, projectOf
lib/index/records.dart            EntryRecord, SearchHit
lib/index/index_db.dart           IndexDb (SQLite + FTS5)
lib/index/indexer.dart            Indexer (scan, folder refresh, diff, extract)
lib/platform/native_bridge.dart   NativeBridge (method channel)
lib/platform/file_actions.dart    FileActions (open, reveal, zip)
lib/server/local_server.dart      LocalServer (loopback HTTP)
lib/app/settings.dart             Settings load/save
lib/app/app_state.dart            AppState (ChangeNotifier)
lib/ui/browser_screen.dart        layout: search bar / sidebar / grid / details
lib/ui/folder_tree.dart
lib/ui/entry_grid.dart
lib/ui/details_pane.dart
lib/ui/previews/{model_preview,pdf_preview,image_preview,text_preview}.dart
macos/Runner/NativeBridge.swift   pdfText, copyToPasteboard
macos/Runner/MainFlutterWindow.swift (register channel)
test/…                            mirrors lib/
test/fixtures/fixtures.dart       builders for STL/3MF bytes and temp trees
```

---

### Task 1: Toolchain, project scaffold, file classification

**Files:**
- Create: Flutter project in repo root, `lib/core/file_kind.dart`, `test/core/file_kind_test.dart`, `.gitignore`

**Interfaces:**
- Produces:
  - `enum FileKind { folder, stl, threeMf, image, pdf, text, markdown, other }`
  - `FileKind kindForPath(String path)`: by lowercase extension; `.txt`→text, `.md`/`.markdown`→markdown, jpg/jpeg/png/webp/gif→image
  - `bool isHiddenName(String name)`: true for names starting with `.`
  - `bool isModelKind(FileKind k)`: stl, threeMf
  - `const genericFolderNames = {'files','images','img','stl','stls','models','print','prints','photos'}`

- [ ] **Step 1: Install toolchain.** `brew install --cask flutter`; `flutter doctor` must show Flutter and Xcode OK (install Xcode / `sudo xcodebuild -license accept` / CocoaPods via `brew install cocoapods` if reported missing). `flutter config --enable-macos-desktop`.
- [ ] **Step 2: Scaffold.** In repo root: `git init`, `flutter create --platforms=macos --project-name print_browser --org be.icomat .`. Remove the app-sandbox key from both entitlements files. `flutter pub add sqlite3 archive image path path_provider file_selector webview_flutter flutter_markdown`. If the resolved `sqlite3` is < 3.0 also add `sqlite3_flutter_libs`. Delete the counter-app test.
- [ ] **Step 3: Write failing tests** in `test/core/file_kind_test.dart`:

```dart
expect(kindForPath('/a/Benchy.STL'), FileKind.stl);
expect(kindForPath('/a/mc - Articulated Tree.3mf'), FileKind.threeMf);
expect(kindForPath('/a/x_preview_featured.JPG'), FileKind.image);
expect(kindForPath('/a/README.txt'), FileKind.text);
expect(kindForPath('/a/README.md'), FileKind.markdown);
expect(kindForPath('/a/manual.pdf'), FileKind.pdf);
expect(kindForPath('/a/part.f3d'), FileKind.other);
expect(kindForPath('/a/noext'), FileKind.other);
expect(isHiddenName('.DS_Store'), isTrue);
expect(isHiddenName('custom gcode '), isFalse);
expect(isModelKind(FileKind.threeMf), isTrue);
```

- [ ] **Step 4: Run** `flutter test test/core/file_kind_test.dart` → FAIL (undefined).
- [ ] **Step 5: Implement** `lib/core/file_kind.dart`.
- [ ] **Step 6: Run** tests → PASS; `flutter build macos --debug` succeeds.
- [ ] **Step 7: Commit** `chore: scaffold flutter macos app; feat: file kind classification` (include the docs/ folder).

### Task 2: Mesh type and STL parser

**Files:**
- Create: `lib/core/mesh.dart`, `lib/formats/stl.dart`, `test/fixtures/fixtures.dart`, `test/formats/stl_test.dart`

**Interfaces:**
- Produces:
  - `class Bounds { final double minX, minY, minZ, maxX, maxY, maxZ; }`
  - `class Mesh { Mesh(this.vertices); final Float32List vertices; /* 9 floats per triangle */ int get triangleCount; Bounds get bounds; }` (bounds computed lazily)
  - `Mesh parseStl(Uint8List bytes)`; throws `FormatException` on unparsable input
  - Fixtures: `Uint8List binaryStl(List<List<double>> triangles, {String header = ''})`, `String asciiStl(List<List<double>> triangles)`, `const unitTetra` (4 triangles, 9 doubles each)

- [ ] **Step 1: Write failing tests:**
  - `binary stl`: `parseStl(binaryStl(unitTetra)).triangleCount == 4`, bounds 0..1 on all axes.
  - `ascii stl`: same assertions for `utf8.encode(asciiStl(unitTetra))`.
  - `binary stl with solid header` (Review Focus 1): `binaryStl(unitTetra, header: 'solid part exported')` → 4 triangles.
  - `truncated binary throws`: bytes from `binaryStl(unitTetra)` cut to 100 bytes → `throwsFormatException`.
  - `empty input throws`.
- [ ] **Step 2: Run** `flutter test test/formats/stl_test.dart` → FAIL.
- [ ] **Step 3: Implement.** Binary when `bytes.length >= 84 && bytes.length == 84 + 50 * uint32LE(80)`; otherwise try ASCII (scan `vertex x y z` tokens, triangles = vertices / 3, zero triangles → FormatException).
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: STL parser`.

### Task 3: 3MF reader

**Files:**
- Create: `lib/formats/three_mf.dart`, `test/formats/three_mf_test.dart`; extend `test/fixtures/fixtures.dart`

**Interfaces:**
- Consumes: `Mesh` (Task 2)
- Produces:
  - `class ThreeMfInfo { final Map<String, String> metadata; final List<String> objectNames; final Uint8List? thumbnail; }`
  - `ThreeMfInfo readThreeMf(Uint8List bytes)`: throws `FormatException` if not a ZIP or no `3D/3dmodel.model`
  - `Mesh readThreeMfMesh(Uint8List bytes)`: all `<object><mesh>` triangles of the main model and any `3D/Objects/*.model` (Bambu/Orca split files), with `<build><item transform>` applied; components may be flattened without transforms if it saves complexity, as the result is only for thumbnails
  - Fixture: `Uint8List threeMf({Map<String,String> metadata, List<String> objectNames, Uint8List? thumbnail, String thumbnailPath = 'Metadata/thumbnail.png', bool viaRels = false})`

- [ ] **Step 1: Write failing tests:**
  - metadata: `metadata: {'Title': 'Articulated Tree', 'Designer': 'X'}` → `info.metadata['Title'] == 'Articulated Tree'`.
  - object names: `['Star', 'Trunk']` → `info.objectNames` equals that list.
  - thumbnail at `Metadata/thumbnail.png` → bytes equal.
  - thumbnail at `Metadata/plate_1.png` referenced only from `_rels/.rels` (`viaRels: true`, relationship type `http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail`) → found.
  - no thumbnail → `info.thumbnail == null`.
  - not a zip (`utf8.encode('hello')`) → `throwsFormatException`.
  - mesh: fixture with one tetra object → `readThreeMfMesh(...).triangleCount == 4`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** with `archive` `ZipDecoder` and a light XML scan (`RegExp` for `<metadata name="…">…</metadata>`, `<object … name="…">`, `<vertex x= y= z=/>`, `<triangle v1= v2= v3=/>`; no XML package needed). Thumbnail lookup: rels target first, then `Metadata/thumbnail.png`, then first `Metadata/plate_*.png`. Decode XML entities in metadata values.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: 3MF metadata, thumbnail and mesh reader`.

### Task 4: Thumbnail renderer

**Files:**
- Create: `lib/thumbnails/renderer.dart`, `test/thumbnails/renderer_test.dart`

**Interfaces:**
- Consumes: `Mesh`
- Produces:
  - `Uint8List renderMeshThumbnail(Mesh mesh, {int size = 256, int maxTriangles = 400000})` → PNG
  - `Uint8List downscaleImage(Uint8List encoded, {int size = 256})` → PNG fitting inside size×size; throws `FormatException` if not decodable

- [ ] **Step 1: Write failing tests:**
  - tetra render: decode with `image.decodePng`; is 256×256; background corners equal to each other; centre pixel differs from the corner; at least 2 distinct non-background shades (shading works).
  - fits frame: a long thin box (20×1×1) renders with no non-background pixel in the outer 4-pixel border.
  - large mesh (Review Focus 2): a synthetic 1,000,000-triangle mesh renders in < 3 s (`Stopwatch`) and returns a valid PNG.
  - degenerate mesh (all vertices identical) → valid PNG, no exception.
  - `downscaleImage` of a 1000×500 PNG → 256×128.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Camera: rotate Z-up mesh to an isometric view (yaw 45°, pitch ~35°), orthographic, fit bounds with 8% margin. Z-buffer rasterize (stride over triangles when above `maxTriangles`); Lambert shade with face normal against a fixed light direction, single neutral model colour on a light grey background; encode via `image` `encodePng`.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: software thumbnail renderer`.

### Task 5: Project detection

**Files:**
- Create: `lib/library/project_detection.dart`, `test/library/project_detection_test.dart`

**Interfaces:**
- Produces:
  - `class FolderNode { FolderNode(this.path, {this.children = const [], this.directModelCount = 0}); final String path; final List<FolderNode> children; final int directModelCount; }`
  - `enum FolderRole { project, category, part, plain }` (`part` = generic subfolder inside a project; `plain` = no models anywhere below)
  - `Map<String, FolderRole> detectRoles(FolderNode root, {Map<String, bool> overrides = const {}})` (override `true` = force project, `false` = force not-project, i.e. category if it has model-bearing children, else plain)
  - `String? projectOf(String entryPath, Map<String, FolderRole> roles)`: nearest ancestor (or itself, for a folder) with role `project`

- [ ] **Step 1: Write failing tests** using trees modelled on the surveyed collection:
  - Thingiverse: `Ender 3 mods/43371439` with children `files` (1 model) and `images` (0) → `43371439` project, `files` and `images` part, `Ender 3 mods` category.
  - Flat: `decoratie/Articulated Tree` (5 models, no children) → project; `decoratie` category.
  - Category with loose models: `corona` (8 direct models) plus children `face shield opitmized` (2 models) → `corona` category, child project; `projectOf('…/corona/Mask Strap PETG.3mf', roles) == null`.
  - Single-file folder: `voor anderen/Karl` (1 model) → project.
  - Generic name directly under a category (`root/files` holding models, next to other project folders) → `files` is a project (a generic folder is `part` only when its parent is a project).
  - No models: `piano/docs` (0) → plain.
  - Overrides: `{'…/corona': true}` → corona project and its children part; `{'…/decoratie/Articulated Tree': false}` → not project, its files' `projectOf` null.
  - `projectOf` of a file in `43371439/files/x.stl` → `…/43371439`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** a post-order pass: a node "carries models" if it has direct models or a child carries models; a node is a project if it carries models and none of its non-generic children carry models; all descendants of a project are `part`; a node with model-carrying non-generic children is a category. Apply overrides top-down.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: project detection with overrides`.

### Task 6: Index database

**Files:**
- Create: `lib/index/records.dart`, `lib/index/index_db.dart`, `test/index/index_db_test.dart`

**Interfaces:**
- Consumes: `FileKind`, `FolderRole`, `projectOf`
- Produces:
  - `class EntryRecord { final String path, parent, name; final FileKind kind; final int size, mtimeMs; final String text; final String? thumbPath; }` (`text` = searchable extracted text, empty for most files)
  - `class SearchHit { final String path; /* project path, or the file/folder itself */ final List<String> matchedPaths; final double rank; }`
  - `class IndexDb { IndexDb.open(String file); IndexDb.memory(); void upsert(EntryRecord e); void deleteTree(String path); EntryRecord? get(String path); Map<String, (int size, int mtimeMs)> fingerprints(); List<EntryRecord> children(String folder); List<EntryRecord> descendants(String folder, {Set<FileKind>? kinds}); void setRoles(Map<String, FolderRole> roles); FolderRole roleOf(String folder); List<SearchHit> search(String query, {int limit = 200}); void close(); }`

- [ ] **Step 1: Write failing tests:**
  - upsert/get round-trip with a path containing `°`, `+`, `&` and a trailing-space folder (Review Focus 4).
  - `children` returns direct children only; `descendants(kinds: {FileKind.stl})` returns only STLs at any depth.
  - `deleteTree('/r/a')` removes `/r/a` and `/r/a/b/c.stl` but not `/r/ab.stl`.
  - search by name: `search('benchy')` finds `/r/Benchy & Bed Leveling/3DBenchy.stl`.
  - search by text: a README.txt with text `filament holder` under project `/r/Ender 3 mods/43371439` → one hit whose `path` is the project, `matchedPaths` contains the README.
  - search by folder name: `search('zwembad')` matches files under `/r/zwembad`.
  - diacritics: text `kerstboom décoration` found by `search('decoration')`.
  - prefix: `search('artic')` finds `Articulated Tree`.
  - user input with FTS syntax characters (`"`, `*`, `-`, `(`) does not throw.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Tables: `entries(path TEXT PRIMARY KEY, parent, name, kind INT, size, mtime, thumb, project)`, `roles(path PRIMARY KEY, role INT)`, `entries_fts USING fts5(name, segments, body, tokenize='unicode61 remove_diacritics 2')` keyed by rowid. `segments` = path relative to the top-most ancestor seen, with separators replaced by spaces. Query: split user input into words, quote each, append `*`, AND them. `setRoles` stores roles and recomputes `entries.project` via `projectOf`. Group hits by `project ?? path`, order by best bm25.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: sqlite index with FTS5 search`.

### Task 7: Indexer (startup scan, folder refresh, no watcher)

**Files:**
- Create: `lib/index/indexer.dart`, `test/index/indexer_test.dart`

**Interfaces:**
- Consumes: Tasks 1–6
- Produces:
  - `typedef PdfTextExtractor = Future<String> Function(String path);`
  - `class ScanStats { final int added, updated, removed, failed; }`
  - `class Indexer { Indexer({required String root, required IndexDb db, required String thumbsDir, required PdfTextExtractor pdfText, Map<String, bool> overrides = const {}}); Future<ScanStats> scan(); Future<ScanStats> refreshFolder(String folder); void setOverrides(Map<String, bool> o); Stream<void> get changes; }`
  - `scan()`: whole tree. `refreshFolder(folder)`: diffs only the folder's direct children; removed subfolders are deleted with their tree, new subfolders are scanned completely, existing subfolders are not descended into.
  - Thumbnail files are named `sha1(basename + size + mtimeMs).png` in `thumbsDir`; if that file exists, rendering is skipped.
  - Concurrent calls are serialized (one scan at a time; a request while running queues at most one follow-up).

- [ ] **Step 1: Write failing tests** against a temp tree built by a fixture helper (`Future<Directory> makeTree(Map<String, Uint8List|String>)`), with a fake `pdfText` that returns `'pdf words'`:
  - first scan: tree with `p/files/a.stl`, `p/images/x_preview_featured.jpg`, `p/README.txt`, `p/m.3mf` (Title metadata), `p/doc.pdf`, `.DS_Store` → `added` counts everything except `.DS_Store`; `a.stl` has a thumb file that exists; `search('pdf words')` hits project `p`; 3MF Title is searchable.
  - rescan unchanged → `added == updated == removed == 0` and the parsers are not invoked again (count via an injectable `onExtract` hook).
  - modified file (rewrite + bump mtime) → `updated == 1`.
  - deleted folder → its entries gone, `removed` counts them.
  - corrupt files (Review Focus 3): `bad.stl` (10 random bytes), `bad.3mf` (`'not a zip'`), and `pdfText` throwing for one PDF → all indexed with no thumb/text, `failed == 3`, scan completes.
  - odd names (Review Focus 4): `custom gcode /Hot+End, Fix & 180°.stl` indexed and found by `search('hot end')`.
  - refreshFolder (Review Focus 5): after a scan, add `p/new.stl`, add a new subfolder `p/extra/b.stl`, and change `p/files/a.stl` → `refreshFolder('p')` indexes `new.stl` and `extra/b.stl` but leaves the change in `p/files/` unseen (stale `a.stl` fingerprint) until `scan()`.
  - move is cheap (Review Focus 5): move `p/files/a.stl` to `q/a.stl` (keeping mtime) → after `scan()` no entries under the old path, `q/a.stl` has a thumb, and the renderer was not invoked (`onExtract` hook sees a thumbnail cache hit).
  - renamed folder: rename `p` to `p2` → after `scan()`, no entries start with `…/p/`.
  - a large tree (2,500 empty-ish files) rescans unchanged in < 1 s.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Walk with `Directory.list(recursive: true, followLinks: false)` skipping hidden names and their subtrees; diff against `db.fingerprints()`; per changed file run extraction in `Isolate.run` (STL → render; 3MF → info + embedded thumb (downscaled) or mesh render; image → downscale; txt/md → text, cap 200 kB; pdf → `pdfText` on the calling isolate). Catch everything per file, count as failed. After the walk build the `FolderNode` tree, `detectRoles(overrides)`, `db.setRoles`. Folder thumbnails: pick per the Global Constraints order among the project's indexed entries and store as the folder entry's `thumbPath`. For `refreshFolder`, rebuild the `FolderNode` tree from the db's folder entries (no disk walk) before `detectRoles`. Emit on `changes` after each scan/refresh that changed something.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: incremental indexer with folder refresh`.

### Task 8: Platform: native bridge, file actions, local server

**Files:**
- Create: `macos/Runner/NativeBridge.swift`, `lib/platform/native_bridge.dart`, `lib/platform/file_actions.dart`, `lib/server/local_server.dart`, `assets/viewer/*`, `test/platform/file_actions_test.dart`, `test/server/local_server_test.dart`
- Modify: `macos/Runner/MainFlutterWindow.swift` (register channel), `pubspec.yaml` (assets)

**Interfaces:**
- Produces:
  - Channel `print_browser/native`: `pdfText {path} → String` (PDFKit `PDFDocument(url:).string ?? ""`; error for unreadable/locked), `copyToPasteboard {paths: [String]}` (`NSPasteboard.general.clearContents(); writeObjects(urls as [NSURL])`)
  - `class NativeBridge { Future<String> pdfText(String path); Future<void> copyToPasteboard(List<String> paths); }`
  - `typedef ProcessRunner = Future<ProcessResult> Function(String exe, List<String> args);`
  - `class FileActions { FileActions({ProcessRunner? run}); Future<void> open(String path); Future<void> reveal(String path); Future<String> zipFolder(String folder, String destDir); }`: `open` → `/usr/bin/open <path>`, `reveal` → `/usr/bin/open -R <path>`; zip writes `<destDir>/<folderName>.zip` (suffix ` 2`, ` 3`… if it exists), entries relative to the folder's parent, hidden files skipped; returns the zip path
  - `class LocalServer { static Future<LocalServer> start({required String root, required Future<Uint8List> Function(String assetPath) loadAsset}); Uri viewerUri(String filePath); Uri fileUri(String filePath); Future<void> close(); }`: binds `127.0.0.1:0`; random 32-hex token as first path segment; `/<token>/viewer/<asset>` serves `assets/viewer/<asset>`; `/<token>/file?path=<urlencoded>` serves the file only if it is inside `root` (after `p.canonicalize`), with `Content-Type` by extension; anything else 404/403

- [ ] **Step 1: Vendor three.js.** Download from `https://cdn.jsdelivr.net/npm/three@0.160.0/`: `build/three.module.js`, `examples/jsm/loaders/STLLoader.js`, `examples/jsm/loaders/3MFLoader.js`, `examples/jsm/controls/OrbitControls.js`, `examples/jsm/libs/fflate.module.js` into `assets/viewer/vendor/` (keep relative layout so the loaders' imports resolve via the import map: `"three": "./vendor/three.module.js"`, `"three/addons/": "./vendor/"`; place fflate at `vendor/libs/fflate.module.js`). Write `index.html` + `viewer.js`: read `?file=`, choose loader by extension, frame the model, OrbitControls, hemisphere + directional light, Z-up, resize-aware, show an error text on load failure.
- [ ] **Step 2: Write failing tests:**
  - `FileActions` with a recording runner: `open('/r/a b+°.stl')` records `('/usr/bin/open', ['/r/a b+°.stl'])`; `reveal` records `-R`.
  - `zipFolder` on a temp project (with `files/a.stl`, `.DS_Store`) → zip exists, decodes with `ZipDecoder`, contains `P/files/a.stl`, not `.DS_Store`; a second call yields `P 2.zip`.
  - `LocalServer`: GET of `fileUri` for `/root/sub/Hot+End & 180°.stl` returns the bytes (Review Focus 4); a path outside root (and a `..` traversal) → 403; wrong token → 404; viewer asset served with `text/javascript` for `.js`.
- [ ] **Step 3: Run** → FAIL.
- [ ] **Step 4: Implement** the Dart classes and the Swift channel.
- [ ] **Step 5: Run** tests → PASS. Manual check after Task 10 covers the Swift side.
- [ ] **Step 6: Commit** `feat: native bridge, file actions, local file server, vendored viewer`.

### Task 9: Settings, app state, browser UI

**Files:**
- Create: `lib/app/settings.dart`, `lib/app/app_state.dart`, `lib/ui/browser_screen.dart`, `lib/ui/folder_tree.dart`, `lib/ui/entry_grid.dart`, `test/app/settings_test.dart`, `test/ui/browser_screen_test.dart`
- Modify: `lib/main.dart`

**Interfaces:**
- Consumes: `IndexDb`, `Indexer`, `FileKind`, `FolderRole`
- Produces:
  - `class Settings { String? rootPath; Map<String, bool> projectOverrides; static Future<Settings> load(File f); Future<void> save(File f); }` (JSON; missing/corrupt file → defaults)
  - `enum GridFilter { models, images, documents, all }` (documents = pdf, text, markdown)
  - `class AppState extends ChangeNotifier { String? root; String? currentFolder; bool includeSubfolders; GridFilter filter; String? selectedPath; String query; List<EntryRecord> get gridEntries; List<SearchHit> get searchResults; bool get indexing; Future<void> chooseRoot(String path); void openFolder(String path); /* also calls indexer.refreshFolder(path) in the background */ Future<void> refreshAll(); /* indexer.scan() */ void select(String? path); void setIncludeSubfolders(bool v); void setFilter(GridFilter f); void setQuery(String q); Future<void> setProjectOverride(String folder, bool? isProject); }` (`null` clears the override)

- [ ] **Step 1: Write failing tests:**
  - Settings round-trip; corrupt JSON → defaults, no throw.
  - Widget test on `BrowserScreen` with an `AppState` over `IndexDb.memory()` seeded with records: grid shows subfolders and loose files of `currentFolder`, no `.DS_Store`; ticking "Include subfolders" shows the STLs from nested folders and the filter defaults to Models (an image is not shown until the filter is set to All); a project folder card shows its thumbnail and a file count label (`5 files`); tapping a card selects it, double-tapping a folder opens it and triggers `refreshFolder` for it (fake indexer records the call); the Refresh button triggers `scan()`; the tree shows the root's folders.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Without a root, show a "Choose your 3D printing folder" screen using `file_selector` `getDirectoryPath`. With a root: open `IndexDb` in the cache dir, start `Indexer` (with `NativeBridge.pdfText`) and run `scan()` once at startup, show a slim progress indicator while `indexing`, refresh the UI on `changes`. Refresh button (↻, tooltip "Refresh everything") next to the search field. Layout: search field on top; left `FolderTree` (expandable, categories and projects distinguished by icon); centre `EntryGrid` (cards: thumbnail `Image.file` or type icon, name, project file count), checkbox + filter chips above the grid; right details pane (Task 10).
- [ ] **Step 4: Run** → PASS; `flutter run -d macos` against `~/Documents/3d printing` shows the tree and thumbnails.
- [ ] **Step 5: Commit** `feat: browser UI with folder tree and grid`.

### Task 10: Details pane, previews and actions

**Files:**
- Create: `lib/ui/details_pane.dart`, `lib/ui/previews/model_preview.dart`, `lib/ui/previews/pdf_preview.dart`, `lib/ui/previews/image_preview.dart`, `lib/ui/previews/text_preview.dart`, `test/ui/details_pane_test.dart`

**Interfaces:**
- Consumes: `AppState`, `FileActions`, `NativeBridge`, `LocalServer`, `ThreeMfInfo`

- [ ] **Step 1: Write failing widget tests** (previews needing a WebView are replaced by a placeholder via an injectable builder):
  - selected STL: shows name, size, Open / Show in Finder / Copy buttons; tapping Open calls `FileActions.open` with the path (fake). No Zip button for files.
  - selected 3MF: shows its Title / Designer metadata.
  - selected project: shows README text (first `README.md`/`README.txt` directly in the project folder, case-insensitive; README.md rendered as markdown, README.txt as plain text; with no README, the project's other `.txt`/`.md` files are listed instead), a list of model files each with its own Open button, Zip button, and a "Treat as project / Not a project" control that calls `setProjectOverride`.
  - category folder: shows "Treat as project".
  - unsupported type (`.f3d`): generic icon plus Open / Show in Finder / Copy.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** Model preview: `WebViewWidget` loading `server.viewerUri(path)`, with a "3D" toggle so the thumbnail is shown first and the WebView only loads on demand. PDF: WebView on `server.fileUri(path)` (WKWebView renders PDF natively). Image: `Image.file`. Text: first 200 kB, monospace; markdown via `flutter_markdown`. Zip asks for a destination with `getDirectoryPath` (initial directory: Desktop) and shows a SnackBar with the result path. Copy calls `NativeBridge.copyToPasteboard`.
- [ ] **Step 4: Run** tests → PASS.
- [ ] **Step 5: Manual check** with `flutter run -d macos`: rotate an STL and a Bambu 3MF in 3D; a PDF renders; Copy then paste into a Mail draft attaches the file; Zip produces a working archive; Open launches the slicer.
- [ ] **Step 6: Commit** `feat: details pane, previews and file actions`.

### Task 11: Search UI

**Files:**
- Modify: `lib/ui/browser_screen.dart`, `lib/app/app_state.dart`
- Create: `lib/ui/search_results.dart`, `test/ui/search_results_test.dart`

**Interfaces:**
- Consumes: `AppState.setQuery`, `AppState.searchResults`, `SearchHit`

- [ ] **Step 1: Write failing widget tests:** typing `holder` (debounced 200 ms) replaces the grid with results; a project hit shows as a project card with "matched in README.txt" beneath; a loose-file hit shows the file with its folder path; tapping a result selects it and the details pane shows it; clearing the field (or Esc) returns to the folder grid unchanged; a query with no hits shows "No matches".
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.** ⌘F focuses the search field.
- [ ] **Step 4: Run** → PASS; full suite `flutter test` → all PASS; `flutter build macos --release` succeeds.
- [ ] **Step 5: Commit** `feat: search results view`.
