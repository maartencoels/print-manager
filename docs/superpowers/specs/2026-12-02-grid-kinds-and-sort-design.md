# Grid: distinct folder / project / file cards, and sorting

Date: 2026-12-02. Follows the model-viewer work merged to `main` (54ad21c).

## Intent

In the folder tree a project (blue cube) and a folder (grey folder) are easy
to tell apart. In the main grid they are not: every entry uses the same card,
and a category folder borrows a thumbnail from a model deep inside, so it
looks like a single model. The user wants to look at the grid and see at a
glance what is a **folder**, what is a **project**, and what is a **file**.

While touching the grid, the user also wants to **sort** it by name or by
last modified, ascending or descending.

## Goals

1. Three visually different card kinds in the grid (direction "B", picked from
   mockups):
   - **Folder** (roles `category`, `plain`, `part`): folder-shaped card, a tab
     on top, a warm folder tint, and a 2×2 mosaic of what is inside.
   - **Project** (role `project`): a card with a primary-coloured edge and
     two offset layers behind it ("a stack / bundle of files"), with its
     single big thumbnail as today.
   - **File**: a plain flat card with smaller corner radius and a type tag
     (`STL`, `3MF`, `PDF`, `PNG`, …, the upper-cased extension) in the corner of
     the thumbnail.
2. A fixed order in the (non-recursive) grid: **folders and projects
   together, then files** (same order as Finder and the tree; changed by the
   user 2026-12-02 after trying folders → projects → files). No toggle, no
   section headings — the card shapes carry the distinction.
3. A sort control in the grid toolbar with four choices:
   Name A→Z (default), Name Z→A, Modified newest first, Modified oldest first.
   Sorting applies within each of the two groups (folders incl. projects, then files).

## Non-goals

- No "Group by type" option (the fixed order replaces it).
- No sort by created date (dropped by the user).
- No changes to the tree, the details pane, or search results.
- No per-folder sort setting.

## Anti-goals

- Opening or re-sorting a folder must not get noticeably slower (the user's
  folders can be large; that is why the work is done at index time).
- Don't reintroduce a file watcher (standing decision).

## Constraints

- Flutter macOS app; cards live in `lib/ui/entry_grid.dart` (`_Card`,
  `EntryThumbnail`); ordering in `AppState.gridEntries` /
  `_sorted` (`lib/app/app_state.dart`); folder roles from
  `lib/library/project_detection.dart`; folder thumbnails picked in the
  indexer's roles + folder-thumbs pass (`lib/index/indexer.dart`,
  `_pickThumb`).
- The index (`IndexDb`, SQLite) is a disposable cache with no migrations.
- Use theme colours (`ColorScheme`) so it works in light and dark.

## Approaches considered

1. **Compute at index time and store (picked).** The indexer's existing
   folder-thumbnail pass also stores, per folder, up to four mosaic
   thumbnails and the newest modified time of anything below it. The grid
   just reads them. Cost: one full index rebuild the first time the new
   version runs.
2. Compute in the grid when a folder opens, by walking each subfolder's
   descendants. No rebuild, but large folders get slower to open and re-sort.
3. Keep one thumbnail per folder (no mosaic). Cheapest, but loses part of
   what made option B clear.

The user picked 1.

## Design

### Index

- Two new values per folder entry:
  - **mosaic thumbs**: up to 4 thumbnail paths.
  - **newest mtime**: the largest `mtime` of any non-hidden file below the
    folder (any depth); falls back to the folder's own `mtime` when it has no
    files.
- Both are computed in the same pass that picks folder thumbnails today, and
  refreshed whenever that pass runs (after scans, refreshes, and organize
  operations), so they stay correct after moves.
- **project count**: the number of `project` folders below it, at any depth.
- Mosaic selection: walk the folder's **direct child folders** in name order
  and take one thumbnail per child, until 4 are found. A child's thumbnail is
  its own single thumbnail if it has one (projects, categories); otherwise
  (`plain`/`part` children) the first entry of the child's own mosaic, so the
  pass runs bottom-up. If fewer than 4 come from child folders, fill the
  remaining slots from the folder's own direct files' thumbnails (same
  ranking as `_pickThumb`). A category's mosaic must show its projects, not
  four renders from one project.
- `thumbPath` for `plain`/`part` folders keeps its current meaning (null);
  search results and the details pane read it and must not change.
- Projects keep their single thumbnail exactly as today. Mosaics are only
  needed for non-project folders; `plain` folders with nothing thumbnailable
  get an empty mosaic.
- Schema change: since the index is a cache, discard the old one on first
  run of the new version (e.g. a schema version check or a new file name)
  and rebuild. How is the builder's call.

### Grid order

- Non-recursive view: folders of any role (`category`, `plain`, `part`,
  `project`) together, then files; each group sorted by the current sort.
- "Include subfolders" view shows files only (unchanged); the sort applies.
- Sort keys: name is case-insensitive (as today). Modified: files use their
  `mtime`; folders and projects use **newest mtime** from the index. Ties
  fall back to name A→Z.

### Sort control and persistence

- A compact dropdown (or menu button) in the grid toolbar, next to the
  folder name / "Include subfolders" controls, with the four choices.
- One app-wide setting, saved in `Settings` (like the pane widths), restored
  on launch. Default Name A→Z.

### Cards

Same grid cell size as today (max 180 wide, 200 tall).

- **Folder card**: folder silhouette — small tab top-left, body in a warm
  folder tint derived for both themes. Inside: the mosaic (1 thumb fills the
  area; 2–4 use a 2×2 grid with empty slots left as a slightly darker tint;
  0 thumbs shows a folder icon). Below: name, then a count line:
  "N projects" (count of projects at any depth, from the index) when it is
  non-zero, else "N files" (as today).
- **Project card**: `scheme.primary` coloured border and two offset layers
  behind the card suggesting a stack; name strip tinted lightly with the
  primary colour. Count line "N files".
- **File card**: flat card, smaller radius, neutral outline; type tag in
  the bottom-right of the thumbnail; below the name, the file size (e.g.
  "2.1 MB").
- **Selection** must stay obvious on all three, including the project card
  whose resting border is already primary. My call: selection draws a
  thicker (3 px) primary ring plus a `primaryContainer` fill of the name
  strip; the project's resting edge uses a softer primary tint so the two
  differ. Builder may tune.
- Drop-target highlight (folders and projects while dragging) keeps today's
  `primaryContainer` behaviour.
- Drag feedback: a small version of the same card kind.

## Decided by the user

- Direction B (distinct shapes per kind).
- Always folders (incl. projects) → files; no group-by toggle.
- Sort: Name and Modified, ascending and descending; no Created.
- Folder/project "modified" = newest file anywhere inside.
- Work done at index time.

## Card colours (decided by the user, 2026-12-02)

After trying the scheme-derived colours, the user picked option E "sand and
teal" from a set of mockups: folders in muted sand, projects in teal, files
white with a slate edge. These are fixed light and dark values in a
`CardColors` theme extension (`lib/ui/card_colors.dart`); selection and drop
highlight still use the app's `ColorScheme`.

## Calls made by Claude (user may correct)

- Sort is one app-wide setting, persisted; default Name A→Z.
- `part` folders (generic subfolders inside a project) render as folders.
- No section headings.
- Mosaic picks child folders' thumbnails first, then the folder's own files.
- Folder count line shows projects at any depth when there are any (so a
  category of categories still says how many projects it holds), stored at
  index time.
- Mosaic falls back through `plain`/`part` children to their own mosaic, so
  a folder of year- or collection-folders still shows what is inside.
- File card shows size under the name.
- Selection styling as described above.

## Left to the builder

- Exact colours, offsets, and radii (within the theme).
- How the stale index is detected and discarded.
- How mosaic thumbs are stored (extra columns, JSON text, a side table).
- Widget structure; whether the toolbar control is a dropdown or a menu.
- Splitting into plans: the user prefers one plan per feature — suggested
  (1) index values + card kinds + fixed order, (2) sort control.
