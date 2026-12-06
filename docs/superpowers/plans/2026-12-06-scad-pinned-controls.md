# Pinned Customize Controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep every `.scad` Customize control in a fixed bar at the bottom of the details pane while the parameter fields scroll above it.

**Architecture:** `ScadCustomizeSection` is split into `ScadCustomizeFields` (grouped param fields) and `ScadCustomizeControls` (set row, action buttons, error box). `DetailsPane` wraps its `ListView` in `Column[Expanded(ListView), bar]` when the selection is a customizable `.scad`; the bar renders the controls for the cached `state.customizerFor(path)` once it has params.

**Tech Stack:** Flutter (package `material_ui`), `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-06-scad-pinned-controls-design.md`

## Global Constraints

- No change to other file types: without the bar the pane is exactly today's `ListView` (key `details-list`).
- No change to what any control does, its `ValueKey`, or its enabled rules.
- The bar never overlays a field (layout split, no `Stack`).
- Error box in the bar: `maxHeight: 120`, scrolls inside.
- Bar: a `Divider` on top, 12 px horizontal padding (matching the list's `EdgeInsets.all(12)`).

## Review Focus

- A narrow pane: the button/set rows must wrap (they are `Wrap`s today) and the bar grows instead of overflowing. Test in Task 2 at width 300.
- A long OpenSCAD error: the bar stays bounded (box ≤ 120 px) and Generate stays on screen. Test in Task 1 (box height) and Task 2 (Generate visible with an error).
- Before params load / a `.scad` with no params / OpenSCAD unavailable / a non-model `.scad`: no bar at all. Task 2 extends the existing "no form" tests to assert `customize-bar` is absent.
- Switching selection from a `.scad` to another file removes the bar. Task 2 test.
- Many params in a short pane: Generate, Export STL and the Set picker are hit-testable without scrolling. Task 2 test.

---

### Task 1: Split the Customize section into fields and controls

**Files:**
- Modify: `lib/ui/previews/scad_customize_section.dart`
- Test: `test/ui/scad_customize_section_test.dart`

**Interfaces:**
- Produces:
  - `class ScadCustomizeFields extends StatelessWidget { const ScadCustomizeFields({super.key, required ScadCustomizer customizer}); }` — a `Column(key: ValueKey('customize-section'), crossAxisAlignment: start)` of the grouped `_ParamField`s / `ExpansionTile`s exactly as today, inside a `ListenableBuilder` on the customizer.
  - `class ScadCustomizeControls extends StatelessWidget { const ScadCustomizeControls({super.key, required ScadCustomizer customizer}); }` — a `Column(key: ValueKey('customize-controls'), crossAxisAlignment: start, mainAxisSize: min)` of: the set row, the action `Wrap` (with `SizedBox(height: 8)` between them unchanged where it was), and the error box; inside a `ListenableBuilder`. All set/dialog/export/`_guard` methods move to this class.
  - `ScadCustomizeSection` is removed (its only caller is changed in Task 2).

- [ ] **Step 1: Update the test harness and add the error-height test**

Change `pumpSection` (and the decimal-step test's inline pump) to pump both parts as the pane will:

```dart
body: SingleChildScrollView(
  child: Column(children: [
    ScadCustomizeFields(customizer: c),
    ScadCustomizeControls(customizer: c),
  ]),
),
```

Add:

```dart
testWidgets('a long render error is capped at 120 px', (t) async {
  renderer.valueResult = ScadError(List.filled(200, 'ERROR line').join('\n'));
  await pumpSection(t);
  await t.tap(key('customize-generate'));
  await t.pumpAndSettle();
  expect(t.getSize(key('customize-error')).height, lessThanOrEqualTo(120));
});
```


- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/ui/scad_customize_section_test.dart`
Expected: compile failure, `ScadCustomizeFields` not defined.

- [ ] **Step 3: Implement the split in `scad_customize_section.dart`**

Move code; do not change behaviour. Error container `maxHeight: 240` → `120`. Doc comments: fields = "scrolls with the pane"; controls = "pinned under the pane".

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/ui/scad_customize_section_test.dart`
Expected: all pass. (`details_pane.dart` won't compile yet — Task 2 — so run only this file.)

- [ ] **Step 5: Commit**

```bash
git add lib/ui/previews/scad_customize_section.dart test/ui/scad_customize_section_test.dart
git commit -m "refactor(scad): split customize section into fields and controls"
```

### Task 2: Pin the controls bar in the details pane

**Files:**
- Modify: `lib/ui/details_pane.dart:81-95` (build) and `:534-536` (`_ScadBody` uses `ScadCustomizeFields`)
- Test: `test/ui/details_pane_test.dart` (`group('scad', ...)`)

**Interfaces:**
- Consumes: `ScadCustomizeFields`, `ScadCustomizeControls` from Task 1.
- Produces: bar widget keyed `ValueKey('customize-bar')`.

- [ ] **Step 1: Write the failing tests** (in `group('scad')`; `bar = find.byKey(const ValueKey('customize-bar'))`)

```dart
Future<void> pumpManyParams(WidgetTester t) async {
  useScad();
  await t.runAsync(() => state.chooseRoot(root));
  final src = [for (var i = 0; i < 40; i++) 'p$i = $i; // [0:100]'].join('\n');
  await addScad('p.scad', thumb: '$root/none.png', src: '$src\ncube(1);\n');
  await pumpPane(t, 'p.scad'); // 400 x 1400
}

testWidgets('controls stay on screen with many parameters', (t) async {
  await pumpManyParams(t);
  expect(bar, findsOneWidget);
  expect(generate.hitTestable(), findsOneWidget);
  expect(find.byKey(const ValueKey('customize-export')).hitTestable(), findsOneWidget);
  expect(find.byKey(const ValueKey('customize-set-picker')).hitTestable(), findsOneWidget);
  expect(find.byKey(const ValueKey('param-p39')).hitTestable(), findsNothing);
  // The bar sits at the bottom of the pane.
  expect(t.getBottomLeft(bar).dy, t.getBottomLeft(find.byType(DetailsPane)).dy);
});

testWidgets('a narrow pane wraps the bar without overflow', (t) async {
  await pumpManyParams(t);
  t.view.physicalSize = const Size(300, 1400);
  await t.pump();
  expect(t.takeException(), isNull);
  expect(generate.hitTestable(), findsOneWidget);
});

testWidgets('selecting another file removes the bar', (t) async {
  useScad();
  await t.runAsync(() => state.chooseRoot(root));
  await addScad('p.scad', thumb: '$root/none.png');
  await pumpPane(t, 'p.scad');
  expect(bar, findsOneWidget);
  state.select('$root/loose.stl');
  await t.pump();
  expect(bar, findsNothing);
  expect(find.byKey(const ValueKey('details-list')), findsOneWidget);
});
```

Add `expect(bar, findsNothing);` to the existing tests 'without a thumbnail shows the source card and no form', 'a source that cannot be read shows why', 'unavailable renderer says so and has no form', and 'no parameters shows no form'.

- [ ] **Step 2: Run tests to verify they fail**

Run: `flutter test test/ui/details_pane_test.dart`
Expected: compile failure on `ScadCustomizeSection` (removed in Task 1), then the new tests fail on `customize-bar`.

- [ ] **Step 3: Implement in `details_pane.dart`**

- `_ScadBody` builds `ScadCustomizeFields(customizer: c)` where it built `ScadCustomizeSection`.
- In `build`, after the `ListView`: if `entry.kind == FileKind.scad && isModelEntry(entry) && state.scad?.available == true`, return
  `Column(children: [Expanded(child: list), _controlsBar(entry)])`; otherwise return `list` unchanged.
- `Widget _controlsBar(EntryRecord e)`: `ListenableBuilder` on `state.customizerFor(e.path)`; when `params.isEmpty` → `SizedBox.shrink()`; else
  `Column(key: ValueKey('customize-bar'), mainAxisSize: min, crossAxisAlignment: stretch, children: [Divider(height: 1), Padding(EdgeInsets.fromLTRB(12, 8, 12, 12), child: ScadCustomizeControls(customizer: c))])`.
  Key the bar by path too if needed so a switch between two `.scad` files doesn't reuse dialogs' state (`KeyedSubtree(key: ValueKey('bar:${e.path}'))`).

The bar shows as soon as the customizer has params; `_ScadBody` still owns loading and cancel-on-dispose. Note: `params` is empty before load, which is what hides the bar while loading.

- [ ] **Step 4: Run tests to verify they pass**

Run: `flutter test test/ui/ && flutter analyze`
Expected: all pass, no analyzer issues.

- [ ] **Step 5: Commit**

```bash
git add lib/ui/details_pane.dart test/ui/details_pane_test.dart
git commit -m "feat(scad): pin customize controls at the bottom of the details pane"
```

- [ ] **Step 6: Full suite**

Run: `flutter test`
Expected: all pass (`test/app/scad_*` don't touch the widgets but run them anyway).
