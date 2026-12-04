# OpenSCAD preview, customizer, and build number — Design

Date: 2026-12-04
Status: approved 2026-12-04

## Intent

Part of the collection is OpenSCAD source (`.scad`). Today these show as
"other" files: no thumbnail, no 3D view. The user wants:

1. **Preview** `.scad` files like STL/3MF: grid thumbnail and 3D viewer.
2. **Customize** parametric `.scad` files from the UI, MakerWorld-style:
   change parameters in a form, generate a new model, and optionally save it
   into the project folder. Parameter changes are remembered ("last used"),
   and the user can store their own defaults without touching the `.scad`.
3. **A build number** that goes up with every production build, shown
   subtly in the UI.

The app must not depend on whatever OpenSCAD (if any) is installed on the
machine: OpenSCAD is embedded in the app.

## Goals

- `.scad` files get a thumbnail during scanning and open in the existing
  small and large 3D viewers.
- A Customize form in the details pane for any `.scad` file with customizer
  parameters; Generate renders and shows the result in 3D.
- Save the generated model as an STL next to the `.scad`.
- "Last used" and user "Default" parameter sets persist on disk next to the
  model, in OpenSCAD's own format.
- Release builds carry an incrementing build number visible in the app.

## Non-goals

- Editing `.scad` source in the app.
- Live re-render on every slider move.
- 3MF or other output formats for generated models (STL only).
- Managing arbitrary named parameter sets beyond "Last used" and "Default"
  (other sets already in the JSON are preserved, not shown or edited).
- Using an OpenSCAD installed on the machine.

## Anti-goals (would be a failure even if it works)

- Modifying the user's `.scad` files. They are often downloads; the app
  never writes to them.
- Destroying parameter sets the user created in desktop OpenSCAD.
- Freezing the UI while OpenSCAD renders.
- A build number that changes on `flutter run` / debug builds.

## Constraints

- macOS Flutter app, not sandboxed (no `com.apple.security.app-sandbox`
  entitlement), so it may spawn a bundled executable.
- The 3D viewer is a WebView (three.js) fed by the loopback server
  (`lib/server/local_server.dart`), which only serves paths inside the root.
  3MF is already converted to STL by the server's `/mesh` route.
- Thumbnails are rendered in Dart from a mesh (`lib/thumbnails/renderer.dart`)
  by the indexer's worker pool (`lib/index/indexer.dart`, `_extractOne`).
- The index/thumbnail cache is disposable; anything the user must keep lives
  on disk next to their files or in settings.
- `scripts/release.sh` is the only production build path.

## Approaches

**A. Bundle the native OpenSCAD CLI inside the app — chosen.**
`release.sh` (and a manual `fetch-deps.sh` for dev) fetches the newest
OpenSCAD development snapshot into a local uncommitted cache and places it
in the app bundle; the app runs it as a background process.
Fast (Manifold backend, seconds instead of minutes), and the indexer can use
it, so `.scad` files get real grid thumbnails. Cost: app grows by roughly
50–100 MB.

**B. openscad-wasm inside the viewer WebView — rejected.** ~10 MB, reuses
the viewer, but only runs while the viewer is open, so the indexer cannot
make thumbnails during scans; slower, and heavy models stall the viewer.

**C. Use the installed OpenSCAD — rejected by the user.** The machine has
2021.01 (slow CGAL renderer), and the user wants no dependency on what is
installed.

Parameter storage, decided with the user:

- **Defaults as a "Default" set in the sidecar JSON — chosen.** The `.scad`
  is never touched; "Reset to original" returns to the file's own values.
- **Rewrite the values in the `.scad` — rejected.** Edits downloaded source
  and loses the original defaults.

## Behaviour

### File kind and browsing

- `.scad` becomes a new file kind (`FileKind.scad`). Decided with the
  user: a `.scad` **counts as a model only once it renders to geometry**.
  Until then, and when it renders empty (helper/library files that only
  define modules, e.g. a copied-in BOSL2 folder), it is a plain
  "OpenSCAD source" card: no failure icon, no Customize form, and it does
  not count toward project detection or folder mosaics. A folder's role
  may therefore change once its `.scad` files have rendered after the first
  scan. Rendering `.scad` files is part of the scan, so this settles during
  scanning. *(builder: how the "renders to geometry" result is stored, e.g.
  a flag on the entry record, and how detection reads it)*
- A `.scad` that renders to geometry is treated as a model wherever
  STL/3MF are (cards, double click opens the large viewer, previous/next
  stepping, project detection).
- **Thumbnail:** the indexer renders the `.scad` to a temporary STL with the
  effective defaults (see Parameter sets) and renders the thumbnail from
  that mesh like an STL. The thumbnail must be invalidated when either the
  `.scad` or its sidecar `.json` changes (mtime of both feeds the cache
  key). *(builder: exact key scheme)*
- Rendering a `.scad` can fail (syntax error, `include`d file missing,
  timeout). Then the card is the plain "OpenSCAD source" card (a library
  file that errors on its own looks the same as one that renders empty),
  and the details pane shows OpenSCAD's error output. *(my call)*
- Rendering uses a timeout (my call: 120 s for thumbnails) and limited
  concurrency so a scan of many `.scad` files does not saturate the
  machine. *(builder: exact numbers; scad jobs may need a smaller worker
  pool than the parse workers)*
- **3D view:** the existing viewer shows the rendered STL. For the
  unmodified file this is the same render used for the thumbnail (the
  builder may cache it, e.g. in the cache dir, to avoid rendering twice).
- The `.json` sidecar remains an ordinary file in the grid (kind "other");
  no hiding. *(my call; it is a real file the user may want to see/move)*
- Moving/copying/renaming a `.scad` inside the app does **not** have to
  carry the sidecar along in this version. *(my call; noted as a
  possible follow-up)*

### Customize section (details pane)

Shown when a single `.scad` file is selected and it has customizer
parameters. A `.scad` without parameters shows only the preview.

- Parameters are read the way OpenSCAD's customizer reads them:
  top-level assignments before the first module/function, grouped by
  `/* [Group] */` comments, `[Hidden]` group excluded, descriptions from the
  comment line above, and widget types from the trailing comment:
  - `// [min:max]` or `// [min:step:max]` → slider with numeric field
  - `// [a, b, c]` or `// [10:Small, 20:Large]` → dropdown
  - boolean value → checkbox
  - string value → text field (`// 8` max length)
  - vector value → several number fields
  - plain number → number field
  *(builder: use the bundled OpenSCAD's own parameter export if it has one,
  otherwise a Dart parser; either way, behaviour must match OpenSCAD's
  customizer for these cases)*
- Groups are collapsible sections in the form.
- The form opens with "Last used" values if present, else "Default", else
  the file's own values.
- **Generate** renders with the current form values. While it runs: a
  spinner and a Cancel button; the form stays editable; the rest of the app
  stays responsive. Pressing Generate again cancels the running render and
  starts a new one. On success the 3D view (small preview, or large viewer
  if open) shows the result. On failure the OpenSCAD error text is shown
  under the form.
- Generate with no timeout cap shorter than the thumbnail's; Cancel is
  always available. *(my call)*
- After each successful Generate, the values are written as the
  "Last used" set.
- **Save to project** (enabled after a successful Generate): writes the
  generated STL next to the `.scad`, named
  `<scad name> (<p1>=<v1>, <p2>=<v2>).stl` listing only parameters that
  differ from the file's own values, e.g. `box (width=120, lid=false).stl`.
  If nothing differs: `<scad name>.stl`. Characters invalid in file names
  are replaced; if the name gets too long, it is truncated and the
  rest dropped. If a file with that name exists, the existing clash dialog
  (`lib/ui/organize/clash_dialog.dart`) asks. The new file is indexed and
  appears in the grid. *(naming scheme: my call)*
- **Save as default**: writes the current form values as the "Default" set.
  The thumbnail is re-rendered with the new defaults.
- **Reset to original**: sets the form to the `.scad` file's own values.
  It does not delete the "Default" set by itself; Save as default after
  Reset stores the original values. *(my call)*

### Parameter sets (sidecar file)

OpenSCAD's customizer stores parameter sets in `<name>.json` next to
`<name>.scad`:

```json
{
  "fileFormatVersion": "1",
  "parameterSets": {
    "Default": { "width": "120", "lid": "false" },
    "Last used": { "width": "140", "lid": "true" }
  }
}
```

- Print Manager reads and writes the sets named **"Default"** and
  **"Last used"**. All other sets and keys in the file are preserved
  byte-for-byte in meaning (read-modify-write, never regenerate from
  scratch).
- Values are stored the way OpenSCAD itself stores them (strings, as in its
  own sidecar files) so the sets work in desktop OpenSCAD's dropdown.
  *(builder: confirm the exact value encoding against the bundled version)*
- Rendering passes the set to the CLI (`-p <json> -P <set>`) or the values
  as `-D` overrides. *(builder's choice)*
- A set may name parameters the `.scad` no longer has (ignored) or lack
  ones it has (file value used).
- A malformed sidecar is never overwritten: show a message, render with
  file values, and disable writing sets for that file.

### Bundled OpenSCAD

- Use OpenSCAD's **development snapshots** (the only builds with the
  Manifold backend; latest stable is 2021.01). They are published daily at
  `https://files.openscad.org/snapshots/` as `OpenSCAD-YYYY.MM.DD.dmg`
  (~75 MB download, Dec 2026) with `.sha256` files next to them. Render with
  the Manifold backend (`--backend=manifold` or equivalent for that build).
- **Local, uncommitted cache.** The snapshot is kept in a gitignored folder
  in the project (my call: `vendor/openscad/`), never committed and not
  mirrored anywhere. Decided by the user.
- **`scripts/fetch-deps.sh`** (new, run manually, also for dev builds):
  finds the newest macOS snapshot on the listing, and if it is newer than
  the cached one downloads it, verifies it against its `.sha256`, extracts
  the app into the cache and drops the older copy. Prints which version is
  in use.
- **`scripts/release.sh`** runs the same check before building (user's
  choice: check for a newer version on every release), then copies the
  cached OpenSCAD into `Print Manager.app`. If the check or download fails
  (offline, listing changed, checksum mismatch) it keeps using the cached
  copy with a warning; it fails only if there is no cached copy at all.
  Consequence the user accepted: each release may pick up a newer, untested
  snapshot.
- **Debug builds** (`flutter run`) use the copy in `vendor/openscad/` if it
  is there (builder: how the debug app finds it, e.g. an Xcode build phase
  that copies it if present, or a dev-only path lookup). If it is absent,
  the app runs normally without `.scad` rendering (see below).
- The bundled copy must be signed consistently with the rest of the app so
  macOS launches it (ad-hoc is fine, as the app is today).
- If the bundled OpenSCAD is missing or fails to start, the app must not
  crash: `.scad` files fall back to the plain "OpenSCAD source" card, no
  render is attempted per file (check once at startup), the details pane
  says the renderer is unavailable, and nothing else changes.
- OpenSCAD is GPL; it is shipped as a separate executable, run as a
  separate process. Its license file goes in the bundle with it.
- A `.scad` can `include`/`use` other files and libraries. Rendering runs
  with the `.scad`'s folder as working directory, so relative includes
  resolve. System-wide OpenSCAD library folders are not searched.
  *(my call)*

### Server / viewer

- The viewer currently only gets files inside the root. Generated (unsaved)
  STLs live in a temp/cache location. The server needs a way to serve them
  (e.g. a `/mesh` path for `.scad` that renders or returns the cached
  result, or a dedicated route for generated output) without opening up
  arbitrary paths. *(builder's design, within that constraint)*

### Build number

- `scripts/release.sh` increments the build number in `pubspec.yaml`
  (`version: 1.0.0+N` → `+N+1`) before `flutter build macos --release`.
  It does not commit; the change shows as a modified file.
- If the build fails, the incremented number stays (numbers may skip;
  they never repeat). *(my call)*
- The app shows the version in small grey text at the bottom of the folder
  tree pane: `v1.0.0 (42)` in release builds, `dev` in debug builds.
  Read at runtime from the bundle (e.g. `package_info_plus`) or compiled in;
  builder's call.

```
┌ Folders ─────────────┐
│ ▸ Benchy             │
│ ▸ Organizers         │
│                      │
│        v1.0.0 (42)   │  ← small, grey
└──────────────────────┘
```

## Left to the builder

- Exact thumbnail cache key for `.scad`, render cache for the viewer.
- Timeouts and concurrency numbers.
- Parameter parsing: OpenSCAD export vs Dart parser.
- How the binary reaches debug builds; signing details.
- Server route for generated meshes.
- Widget layout of the Customize form, within the details pane's existing
  style.

## Tests

- Parameter parsing: the comment/annotation cases listed above, groups,
  `[Hidden]`, parameters after the first module ignored.
- Sidecar read-modify-write keeps unknown sets and keys; malformed file is
  never written.
- Output file naming: only changed parameters, sanitizing, truncation,
  no-change case.
- Build number bump in `release.sh` (e.g. a small script test or a dry-run
  flag).
- Rendering via the bundled binary gets an integration test that is skipped
  when the binary is absent.
