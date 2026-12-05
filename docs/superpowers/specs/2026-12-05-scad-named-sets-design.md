# Named parameter sets for the OpenSCAD customizer — design

Follows `2026-12-04-openscad-and-build-number-design.md` (branch `feat/openscad`).

## Intent

The Customize form in the details pane currently works with two fixed sets in
the `<name>.json` sidecar: **Default** (drives the thumbnail, written by "Save
as default") and **Last used** (written on every Generate). The user wants
OpenSCAD-style **named sets**: several versions of a model's parameters, each
with a name, which they pick between, save explicitly, and export as STL files
named after the set.

The main concern behind the save model: *generating a preview must never
overwrite a saved set.* Saving is always an explicit act.

## Goals

- List every parameter set in the sidecar, as OpenSCAD's customizer does, and
  let the user switch between them, create one (named), rename and delete one.
- Explicit save: editing values and pressing **Generate** only previews;
  nothing is written until **Save** / **Save as new…** / **Save & Export STL**.
- A `.scad` reopens on the set it last had open; the thumbnail shows that set.
- **Export STL** writes `<originalFileName>-<setName>.stl` next to the `.scad`.

## Non-goals

- No extra fields in the sidecar; it stays exactly OpenSCAD's format
  (`{"fileFormatVersion":"1","parameterSets":{…}}`).
- No syncing of "last opened set" across machines.
- No undo of set deletes beyond the confirm dialog.

## Anti-goals

- Generate (or switching files, or any automatic action) writing to a set.
- An exported file whose name says one set while its geometry is other values.
- Sidecars that desktop OpenSCAD can no longer read or that lose sets it wrote.

## Decided behaviour

### The form

```
Set: [ Wide •        ▾ ]  Save   Save as new…   ⋯ (Rename…, Delete…)
… parameters …
[Generate]  [Export STL | Save & Export STL]  Reset to original
```

- **Set picker** lists the sidecar's sets in file order. The selected set is
  marked **changed** (e.g. `Wide •`) when the form's values differ from what
  that set holds (compared encoded, per parameter the `.scad` declares).
- **Generate** renders the form's values into the 3D preview. It writes
  nothing to the sidecar. (The old "Last used" write on Generate goes away.)
- **Save** writes the form's values into the selected set (read-modify-write;
  keys the `.scad` no longer declares stay in the set; other sets untouched).
- **Save as new…** asks for a name, saves the form's values as a new set and
  selects it. The selected set it came from is left unchanged.
- **Rename…** / **Delete…** act on the selected set. Delete asks to confirm;
  afterwards the first remaining set is selected (or none).
- **Export STL** (nothing changed) writes `<stem>-<setName>.stl` into the
  `.scad`'s folder. With unsaved changes the button reads **Save & Export
  STL**: it saves the set first, then exports. Either way the exported
  geometry must be the set's saved values: if the last Generate does not match
  them (or there is none), it renders first, then exports.
- **No sets yet** (or none selected): the form shows the file's own values.
  Save, Save & Export ask for a set name first (same dialog as Save as new…).
- **Switching sets with unsaved changes** asks "Discard changes to <set>?".
- **Reset to original** loads the file's own values as unsaved edits on the
  selected set. Sets are untouched.
- **Save as default** is removed.

Unsaved edits live in the per-file customizer for the app session (switching
to another file and back keeps them); they are not persisted across restarts.

*Builder's call (from review):* the customizer keeps a **baseline**, the
selected set's saved values, separately from the form values. "Changed" is
form values ≠ baseline. A parameter missing from the set compares against the
file's declared default.

*Builder's call:* when the sidecar or `.scad` changes on disk (desktop
OpenSCAD, another set saved here, a rename or delete):
- The set list and baseline are always re-read.
- With **no unsaved edits**, the form values follow the re-read set, as
  today's reload does.
- With **unsaved edits**, the form values are kept and only the baseline
  and changed-marker update.
- If the selected set disappeared, the form selects the effective set. Edits
  are kept as unsaved edits on that set.
- If the `.scad` itself changed, parameters are re-parsed. Edits are kept
  only for parameters still declared.

*Builder's call:* **unparsable sidecar**:
- The picker shows the existing "could not read" error in place of the list.
- Save, Save as new, Rename and Delete are disabled.
- **Export STL** stays enabled and writes the form's values as `<stem>.stl`,
  since no set name exists to put in the file name.

### Set names

- Non-empty after trimming, unique within the file (case-sensitive, as
  OpenSCAD). The dialog refuses empty/duplicate names inline.
- Existing "Default" and "Last used" sets written by the earlier version are
  ordinary sets now; no migration.

### Export file name

`<stem>-<setName>.stl`, where stem is the `.scad` name without extension.
`/` and `:` become `-`, control characters are dropped, total at most 200
UTF-8 bytes (trim the set name part first). A name clash in the folder goes
through the app's existing copy-clash handling (the same prompt a drag-copy
shows). The old `<stem> (p=v, …).stl` naming (`outputFileName`) is replaced.

### Remembered set and thumbnail

- The app remembers, per `.scad` path, the set last selected in the picker.
  Selecting a set (not saving) updates it.
- Stored in the app's index database (new table, e.g.
  `scad_sets(path TEXT PRIMARY KEY, set_name TEXT NOT NULL)`), not in the
  sidecar. Lost when the index is rebuilt or the file moves; then the fallback
  applies.
- **Effective set** for a `.scad`: the remembered set if it still exists in
  the sidecar, else the first set in the sidecar, else none (file values).
  Rename follows the remembered name; delete falls back.
- Every "default render" uses the effective set: the index thumbnail, the
  details pane's on-select render, and the server's `/scad` mesh for the large
  viewer. The render cache key and the thumbnail key include the effective
  set's name and a hash of its content (replacing today's hash of "Default"),
  so selecting another set or saving the selected one re-renders the
  thumbnail, and saving any other set does not.
- The form opens on the effective set.
- *Builder's call:* selecting a set in the picker stores it and immediately
  asks the index to re-render that file's thumbnail (today's `requeueScad`).
  So do Save, Rename and Delete of the selected set. The render cache makes
  switching back to a set already rendered cheap.

## Constraints

- Sidecar format and write rules as in the first design: bare-string values,
  atomic temp-file-and-rename writes, unknown content preserved, unparsable
  sidecar → form works but set actions are disabled with the existing error.
- The OpenSCAD CLI selects a set with `-p <json> -P <name>`; an unknown name is
  silently ignored by OpenSCAD, so the app must only pass names that exist.
- Existing tests that cover Default/Last used/saveAsDefault/outputFileName are
  rewritten for the new behaviour, not deleted without replacement.

## Approaches considered

How changes reach a set:
- **Saved on Generate** — simplest, export always matches, but a quick
  experiment overwrites a tuned set. Rejected by the user for that reason.
- **Explicit save (OpenSCAD-style)** — chosen, with the user's variation:
  export saves first and says so ("Save & Export STL").

Where the last-opened set is remembered:
- **App index database** — chosen. Sidecar stays pure OpenSCAD format; costs
  only that the memory is per machine and lost on index rebuild.
- **Extra field in the sidecar** — travels with the file, but desktop
  OpenSCAD may drop unknown fields when it saves. Rejected.
- **Hidden per-folder file** — clutter, no gain over the database. Rejected.

## Left to the builder

- Widget choice for the picker and the name dialog (Material dropdown +
  `AlertDialog` fit the existing pane).
- How callers obtain the effective set name for default renders (e.g. a
  parameter on `renderDefault` plus a lookup on `AppState`/`Indexer`), as long
  as all three default-render callers agree.
- Whether the remembered-set table is cleaned up when entries disappear.
