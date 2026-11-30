# Print Browser — Design

Date: 2026-11-29
Status: approved 2026-11-29

> **Update 2026-11-29:** the read-only rule was the MVP. The app is now the
> user's 3D model organizer (see `2026-11-29-file-organizing-design.md`), and
> Zip is removed (see `2026-11-29-ui-fixes-design.md`). Sections below that
> say otherwise are superseded by those designs.

## Intent

A local macOS app that puts a visual, searchable layer over an existing folder
of 3D-printing files (~2,300 files, ~2 GB, on the Mac's local drive). The folder
stays the source of truth: the app does not move, rename or reorganize files.

The main job: **find something printed before, then print it again or send it to
someone.** Browsing by picture matters because a model is often recognized by
sight; search matters because names, READMEs and PDFs carry most of the meaning.

It is also an experiment in building a desktop app in Dart.

## Goals (phase 1)

- Browse the folder tree as it exists on disk: folders and all files, including
  non-model files (PDF, TXT, MD, images, anything else).
- Thumbnails for `.stl` and `.3mf` files in a grid view.
- Interactive 3D preview (orbit/zoom/pan) of a selected `.stl` / `.3mf`.
- Previews for images, PDFs and text/markdown files.
- Search across:
  - file and folder names,
  - text content of `.txt`, `.md` and `.pdf` files,
  - 3MF metadata (Title, Designer, Description and other `<metadata>` entries,
    object/plate names).
- Results that match inside a project folder (e.g. its README or PDF) surface the
  folder as the result, not only the individual file.
- Actions: **Open** (default macOS app, i.e. the slicer for models), **Show in
  Finder**, **Copy** (to the clipboard). Details are
  under Design → Actions.
- Keep the index up to date without a file watcher: a quick full check on
  startup, a refresh of the opened folder (its direct contents, not existing
  subfolders) every time a folder is opened, and a **Refresh** button that
  checks everything on demand. Changes made outside the app may be stale in
  search until one of those runs; that is accepted.
- Moving or reorganizing files must stay cheap: thumbnails are cached by file
  name + size + modification time, not by path, so a moved file reuses its
  thumbnail.

## Later phases (not now, but don't block them)

- `.scad` support (render via OpenSCAD CLI if installed).
- `.f3d` support (likely embedded preview image only; Fusion 360's format is
  closed).
- Project info and tags stored in a **predefined README.md format** inside the
  project folder, so the information stays useful outside the app. The app will
  read this format and later edit it. Proposed shape (to be finalized in that
  phase): a front-matter block at the top (title, tags, source URL, notes)
  followed by free markdown.

## Non-goals

- Sending prints to a printer or slicing inside the app.
- Editing models.
- Cloud sync, multi-user, or non-macOS platforms (Flutter keeps the door open,
  but nothing is built or tested for them).

## Anti-goals (would make it a failure even if it works)

- Writes into the user's folder are governed by the file-organizing design's
  anti-goals and constraints
  ([2026-11-29-file-organizing-design.md](2026-11-29-file-organizing-design.md)):
  only on explicit user action (copy, paste, move, rename, new folder, Move to
  Trash), never outside the root, never a silent overwrite. The scanner /
  indexer itself still never writes below the root; file operations live in a
  separate service.
- Locking information into the app: anything the user adds must live in plain
  files in the folder (README.md), never only in the app's database.
- A slow, laggy browse experience on a 2,300-file collection.

## Constraints

- macOS, local drive. Dart and Flutter are not installed yet; setup is part of
  the work.
- The cache (index database, rendered thumbnails) lives in the app's own support
  directory and is disposable: deleting it just triggers a rebuild.
- The user's root folder is chosen in the app (folder picker) and remembered.

## Approaches considered

**A. Flutter macOS app + embedded web view for the 3D viewer — chosen.**
Native-feeling Mac app in Dart for everything except the interactive viewer,
which runs three.js (with its STL and 3MF loaders) in an embedded web view. STL
thumbnails rendered by a small Dart software renderer; 3MF thumbnails taken from
the embedded slicer image. Chosen because it keeps the Dart experiment real
(UI, indexing, thumbnails) while reusing a proven 3D viewer.

**B. Dart local server + browser UI.** Fastest to working, viewer fits
naturally, but most of the visible app would be HTML/JS, making it a weak Dart
experiment and a web page rather than a Mac app.

**Dropped: native 3D in Flutter (Flutter GPU / flutter_scene).** Still
experimental; would turn the project into 3D-engine work.

## Design (approach A)

### Parts

1. **Scanner / indexer (Dart, background isolate).** Walks the root folder,
   records every file and folder (path, size, mtime, type) in SQLite. Extracts
   searchable text and metadata per file type. Incremental: only re-processes
   entries whose mtime/size changed. No file watcher (user decision): full
   check on startup and on Refresh, single-folder refresh when a folder is
   opened.
2. **Extractors.**
   - STL: ASCII and binary. Parse triangles for thumbnail rendering; record
     triangle count and bounding box.
   - 3MF: it is a ZIP. Read `3D/3dmodel.model` metadata and object names; take
     the embedded thumbnail (`Metadata/thumbnail.png`, `Metadata/plate_1.png`
     or whatever the `_rels` thumbnail relationship points to). If none exists,
     fall back to rendering the mesh like an STL.
   - PDF: text extraction via macOS PDFKit (small platform channel) — pure Dart
     PDF text extraction is weak.
   - TXT/MD: read as text.
   - Images: shown as-is; thumbnails downscaled.
3. **Thumbnail renderer (Dart).** Software rasterizer: fixed isometric-ish
   camera, auto-fit to bounding box, flat/simple shading, z-buffer, output PNG
   into the cache. Runs in isolates. Large meshes may be decimated or sampled
   for speed.
4. **Search (SQLite FTS5).** One FTS table over names, path segments, extracted
   text and 3MF metadata. Results are grouped: a hit in a file inside a project
   folder ranks/shows the folder.
5. **UI (Flutter).** Sidebar folder tree, main thumbnail grid (folders show a
   representative thumbnail and file count), search bar on top, details pane for
   the selection with preview and actions.
6. **3D viewer.** Embedded web view loading a bundled local HTML page with
   three.js. STL loads directly (STLLoader); 3MF reaches the viewer as STL
   converted in Dart via the local server's `mesh` route. The Dart side passes
   the file URL to the page; orbit controls; neutral lighting.
7. **Actions.** Open in default app (`open`), reveal in Finder (`open -R`).

### The real collection (surveyed 2026-11-29)

`~/Documents/3d printing/`, about 2,300 files, up to 6 levels deep. The largest
groups of file types: 710 stl, ~820 images (jpg/png/jpeg/webp), 178 txt, 91 3mf,
35 f3d, 28 html, 26 pdf, 23 scad, 22 gcode, 18 zip, plus a few step/stp/ipt/sldprt
files and 92 `.DS_Store` files. The folders come in three shapes:

- **Category folders** (`decoratie/`, `zwembad/`, `Ender 3 mods/`, `corona/`) that
  hold project folders, and sometimes loose models next to them (`corona/*.3mf`).
- **Flat project folders**: models and images directly inside
  (`decoratie/Articulated Tree/`: one 3mf and several stl files).
- **Thingiverse-style downloads**: `<Project>/files/*.stl`,
  `<Project>/images/*_preview_featured.jpg`, `README.txt`, `LICENSE.txt`,
  `attribution_card.html`. Some are named only by an ID (`Ender 3 mods/43371439`).

Also present: folders holding a single file (`voor anderen/Karl/douche_scharnier.stl`).

### What counts as a "project"

The app **suggests** projects automatically, and the user can override any
suggestion. A project is a folder treated as one unit: one card in the grid, a
representative thumbnail, its README shown in the details pane, search hits
inside it grouped under it.

Default detection (builder may refine; it must handle the three shapes above):

1. Subfolders with generic names (`files`, `images`, `img`, `stl`, `stls`,
   `models`, `print`, `prints`, `photos`, case-insensitive) belong to their
   parent; they never form a project on their own.
2. A folder that contains model files, directly or only inside generic
   subfolders, and no subfolders that are projects themselves, is a project.
3. A folder whose subfolders are projects is a category. Model files lying
   loose in a category are shown as single items, not as a project.

User override: in the details pane, "Treat as project" / "Not a project" on any
folder. *(Builder-check call: in phase 1 the overrides are stored in the app's
settings, not in the disposable cache. When the README phase arrives they move
into the README front matter, so nothing stays locked in the app.)*

Representative thumbnail, in this order: a `*_preview_featured*` or other image
in the project (including `images/`), then the embedded image of the first 3MF,
then the rendered image of the first STL. *(Call.)*

The project's README is the first `README.md` or `README.txt` found in the
project folder itself. If there is none, the details pane shows the folder's
other text files.

### Browsing and "Include subfolders"

The grid shows the selected folder: its subfolders and projects as cards, and
its loose files. An **Include subfolders** checkbox flattens everything under
the selected folder into one grid, with a type filter (Models / Images /
Documents / All; default Models) *(call)*. Ticking it at the root gives the
"see everything by sight" view, so no separate "all projects" view is needed.

Hidden from view: `.DS_Store` and other dotfiles. All other files are shown,
including types the app can't preview (gcode, step, f3d, zip, html…), which
get a generic icon by type. `.zip` files are not opened (the user unzips them
when needed).

### Actions (builder-check calls)

- **Open**: opens a file in its default macOS app (the slicer for stl/3mf).
  Works for any file. When a project folder is selected, the details pane lists
  its model files, each with its own Open button; there is no "open everything"
  button.
- **Show in Finder**: `open -R`.
- **Copy**: puts the file or folder on the macOS clipboard the way Finder does,
  so it can be pasted into Mail or Messages (needs a small native bridge).

### Distribution (call)

Built and run locally on the user's Mac, unsandboxed and not for the App Store.
This keeps the remembered root folder, `open`, local file access in the web
view and the later OpenSCAD CLI simple.

## Left to the builder

- Exact package choices (SQLite binding, web view plugin, zip library), state
  management, and project structure.
- Thumbnail size, camera angle, shading details, and the decimation strategy.
- Ranking details for search and how grouped results are presented.
- How the PDF text extraction bridge is implemented (platform channel vs.
  bundled tool).
