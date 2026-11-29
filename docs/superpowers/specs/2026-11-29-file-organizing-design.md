# File organizing — Design

Date: 2026-11-29
Status: approved 2026-11-29
Part 2 of 3. Builds on the UI fixes batch (action toolbar above the grid,
tree follows the open folder, Zip removed).

## Intent

The first version was read-only on purpose: an MVP to browse and search. The
user now wants Print Browser to be their **3D model organizer**: a friendlier
way to look at and arrange the same folder they'd otherwise manage in Finder.
Every change made in the app happens on disk immediately; the folder stays the
source of truth and stays usable outside the app.

## Goals

- Select several items: ⌘-click toggles, ⇧-click selects a range, ⌘A selects
  all in the grid; clicking empty space clears.
- **Copy / paste** with ⌘C / ⌘V through the real macOS pasteboard (file URLs),
  so copying in Finder and pasting in the app works, and the reverse.
  Pasting into the open folder copies the files there. *(⌘X cut is not
  offered; Finder doesn't either. Moving is by drag, or ⌥⌘V "Move here" after
  ⌘C, like Finder.)*
- **Delete:** ⌘⌫ moves the selection to the macOS Trash (recoverable; Finder's
  Put Back works). No permanent delete.
- **Rename:** Enter on a single selected item, or the context menu; inline
  edit or a small dialog *(builder's call)*. Rejects empty names, `/`, and a
  name that already exists (a case-only change, foo → Foo, is allowed).
- **New Folder:** ⇧⌘N and in the context menu; creates "untitled folder"
  (`untitled folder 2`, …) in the open folder and starts rename on it.
- **Drag and drop inside the app only:** drag one or more items from the grid
  onto a folder card in the grid, onto a folder row in the tree, or tree row
  onto tree row. Drop = move; holding ⌥ while dropping = copy. Hovered drop
  targets highlight. Hovering a collapsed tree folder for ~1 s expands it.
- **Context menus** (right-click) on grid cards, tree rows and empty grid
  space with the relevant actions: Open, Show in Finder, Copy, Paste, Rename,
  New Folder, Move to Trash.
- The action toolbar gets the same actions (Paste, New Folder, Move to Trash,
  Rename) next to Open / Show in Finder / Copy.
- Items can also be dragged out of search results and out of the flattened
  "Include subfolders" grid onto tree rows (and grid folder cards where
  shown) *(call)*. A project card counts as a folder drop target; items land
  at the project's top level *(call)*.
- Everything also works in "Include subfolders" mode (items keep their real
  locations; paste and New Folder target the open folder) and in search
  results for actions on the selection (no paste / new folder / drop there).

## Non-goals

- Drag and drop between the app and Finder or other apps (user decision:
  inside the app only).
- Undo (⌘Z). Trash covers deletes; a move can be dragged back. May come later.
- Editing models, README editing (still the later project-info phase).
- A file watcher (still no watcher; see the original spec).

## Anti-goals

- Losing or silently overwriting a file. Every replace is an explicit user
  choice; a failed operation leaves the source intact.
- Leaving the index out of step with disk after an operation the app did
  itself (stale thumbnails, ghost entries, missing files).
- Hidden files (`.DS_Store` etc.) getting in the way: they travel with folder
  moves/copies but are never shown or offered as clashes; hidden top-level
  items on the pasteboard are skipped *(call)*.

## Constraints

- Root stays the boundary: no operation may write outside the chosen root,
  and paste/drop targets must be inside it. Because copy/paste uses the
  system pasteboard, Finder → app paste works for free; sources outside the
  root are only *read* (user: in-app only is fine, Finder interop is welcome
  if it comes cheaply). ⌥⌘V "Move here" moves only sources inside the root;
  for sources outside the root it copies instead, so nothing outside the
  root is ever deleted *(call)*. Cross-volume moves therefore never occur.
- Moving within the same volume is a rename (fast, atomic). Copies of large
  folders can take a while: run off the UI isolate, show progress in the
  existing progress bar, keep the UI responsive.
- Blocked: moving or copying a folder into itself or its own descendant;
  dropping onto the item's current parent (no-op); operating on the root.

## Long operations *(calls)*

- One operation runs at a time; further pastes / drops / trashes / renames
  wait in a FIFO queue in the `FileOperations` service.
- A running copy shows its own progress (item count / bytes) with a
  **Cancel** button; cancel removes the partially copied current item, keeps
  items already completed, and refreshes the index like a failure would.
- Browsing stays available while operations run; the destination folder
  shows the result once its refresh completes.

## Name clashes

When a pasted / dropped item has the same name as something in the target
folder, ask like Finder: **Keep Both** (new name `name 2.ext`, `name 3.ext`,
…), **Replace**, **Skip**, with an "Apply to all" checkbox when more items
are involved. Replace moves the existing item to the Trash first, so even a
replace is recoverable. Copying an item onto itself in the same folder
(paste where it already is) always keeps both, named `name copy.ext` like
Finder, without asking.

## Keeping the index in step

After an operation completes (or partially fails), the app refreshes the
folders it touched with the existing `Indexer.refreshFolder`: the source
parent(s) and the destination. `refreshFolder` already deletes removed
subfolders with their tree and scans new subfolders completely, so a moved
folder's contents get re-indexed; thumbnails are cached by name + size +
mtime, so moved models reuse theirs. Multiple refreshes are queued through the
indexer's existing serialization.

The selection, current folder and details pane follow the moved items: after
a drop the moved items stay selected only if they're still visible; if the
open folder itself was moved or trashed, navigate to its new location (move)
or its parent (trash).

**Project overrides** in `Settings.projectOverrides` are keyed by path. On
move / rename of a folder, every override at or below the old path is re-keyed
to the new path and saved; on trash they are removed. Copies don't carry
overrides.

## Approaches

**Index sync**
- **Refresh touched folders with the existing indexer — chosen.** Reuses
  tested code; correctness comes for free from "disk is the truth"; cost is
  small because thumbnails are cached by content key.
- **Rewrite paths in the DB directly.** Faster for huge moves, but duplicates
  indexer logic (roles, folder thumbnails, FTS rows) and is easy to get
  subtly wrong. Rejected.

**Drag and drop**
- **Flutter `Draggable` / `DragTarget` — chosen.** Enough for in-app only.
- **Native drag package (`super_drag_and_drop`).** Only needed for dragging
  to/from Finder, which the user doesn't want. Rejected.

**Trash and pasteboard**
- Native bridge (`NativeBridge.swift`), extended with `trash(paths)`
  (`FileManager.trashItem`) and `readPasteboardFiles()` (file URLs from
  `NSPasteboard.general`). Copying already uses `copyToPasteboard`. Moves,
  copies, renames and folder creation are plain `dart:io`.

## Errors

Each operation reports failures per item (permissions, disk full, item
vanished) in the existing error bar or a snackbar, continues with the
remaining items, and still refreshes the index. A copy that fails halfway
removes its partial target.

## Spec updates

Update `2026-11-29-print-browser-design.md`: the "never writes into the
user's folder" anti-goal is replaced by this design's anti-goals; the
`Indexer` doc comment "never writes below root" stays true (the indexer still
doesn't — file operations live in a separate service).

## Left to the builder

- Structure (a `FileOperations` service beside `FileActions`, tested with a
  temp directory), state for multi-selection in `AppState`
  (`selectedPath` becomes a set plus an anchor for ⇧-click; details pane shows
  the single item, or "N items selected" with combined size).
- Exact drag feedback visuals, context-menu widget, rename UI.
- Progress granularity for long copies.
