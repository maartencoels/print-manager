# Pinned Customize controls — design

## Why

A `.scad` with many parameters pushes Generate / Export STL below the fold
of the details pane, so you scroll down every time you want to render or
export. The controls should always be in view.

## Goals

- For a customizable `.scad` (a model entry with parameters), every control
  sits in a fixed bar at the bottom of the details pane, under the scrolling
  content: the Set row (picker, Save, Save as new…, rename/delete menu), the
  Generate / Cancel / Export STL / Reset row, and the render error box.
- The parameter fields stay in the scrolling list, under the preview and
  file info, as today.

## Non-goals / anti-goals

- No change to other file types: the pane looks exactly as it does now when
  no bar is shown.
- No change to what any control does, its keys, or its enabled rules.
- Anti-goal: the bar must never hide a parameter field (no overlay).

## Approaches

- **Split the pane (picked).** The details pane becomes `Column[Expanded(list),
  bar]`; the Customize section is split into a fields part (in the list) and
  a controls part (in the bar). Plain layout, no measuring.
- Float the bar over the list with bottom padding: rejected, the bar's height
  changes (wrap, error box) and the padding would have to track it.
- A sticky-at-end sliver: rejected, Flutter has none for bottom pinning;
  custom scroll code for no gain.

## Design

- `scad_customize_section.dart` exposes two widgets built from the same
  `ScadCustomizer`: `ScadCustomizeFields` (grouped param fields) and
  `ScadCustomizeControls` (set row, button row, error). The dialogs and
  `_guard` helpers move with the controls.
- `details_pane.dart`: when the selected entry is a `.scad` model entry and
  OpenSCAD is available, the `ListView` is wrapped in
  `Column[Expanded(ListView), bar]`. The bar has a top divider, the pane's
  12 px horizontal padding, and shows `ScadCustomizeControls` only once the
  customizer has loaded and has params (otherwise nothing). The customizer
  instance is the cached `state.customizerFor(path)`, shared with the
  fields. `_ScadBody` keeps owning load and cancel-on-dispose.
- The error box in the bar is capped lower than today (about 120 px,
  scrolls inside) so a long OpenSCAD log can't eat the pane.

## Left to the builder

- Exact widget names and how the bar observes load completion.
- Updating `test/ui/scad_customize_section_test.dart` and details-pane tests
  to the split; add a test that the Generate button is on screen with many
  params in a short pane.
