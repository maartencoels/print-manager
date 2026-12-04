# Print Manager

A macOS app for browsing and organizing a collection of 3D-print files
(STL, 3MF, plus the PDFs, images and notes that come with them).

- Folder tree and a thumbnail grid. Folders that hold a model set are shown
  as projects.
- Previews for STL and 3MF files, with a large 3D viewer, and for images,
  PDFs, text and Markdown.
- Search across names and PDF text.
- Organize files on disk: move, copy, paste, rename, trash, new folder,
  and drag & drop inside the app.
- Sort the grid by name or modified time.

There is no file watcher. The library is scanned at startup; use **Refresh**
after changing files outside the app.

## Requirements

- macOS with Xcode (`xcode-select` pointing at Xcode.app)
- Flutter (Dart SDK ^3.14)
- No OpenSCAD install needed: `scripts/fetch-deps.sh` downloads a snapshot
  into `vendor/openscad/` (gitignored) and the build embeds it in the app

## Develop

```sh
scripts/fetch-deps.sh  # once: fetch the OpenSCAD snapshot (release.sh refreshes it)
flutter run -d macos   # debug build with hot reload
flutter test           # run the tests
flutter analyze        # lint
```

## Release

```sh
scripts/release.sh          # build release and install in /Applications
scripts/release.sh --open   # ...and launch it
```

The script quits a running copy before replacing it.

## Data

Settings and the cache (`index.db` and thumbnails) are stored in
`~/Library/Application Support/be.icomat.printBrowser/`. Debug builds use
the `dev/` subfolder there, so they never touch the release data.
The cache is disposable; delete it to force a full rescan.

## Layout

| Path            | Contents                                         |
|-----------------|--------------------------------------------------|
| `lib/app`       | App state, settings, cache handling              |
| `lib/index`     | SQLite index and the indexer                     |
| `lib/library`   | Project detection                                |
| `lib/organize`  | File operations (move, copy, trash, rename)      |
| `lib/formats`   | STL and 3MF parsing                              |
| `lib/thumbnails`| Thumbnail rendering                              |
| `lib/server`    | Loopback server for the preview WebView          |
| `lib/platform`  | Native bridge (PDF text, pasteboard, Finder)     |
| `lib/ui`        | Widgets                                          |
| `macos/`        | Xcode project and native Swift code              |
| `docs/superpowers` | Design specs and implementation plans         |
