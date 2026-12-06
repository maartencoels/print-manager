import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/scad_customizer.dart';
import 'package:print_browser/ui/previews/scad_customize_section.dart';

import '../fixtures/fakes.dart';

const _source = '''
/* [Size] */
width = 20; // [10:1:50]
count = 3;
mode = "a"; // [a, b, c]
round = true;
label = "hi"; // 8
size = [1, 2, 3];
cube(width);
''';

void main() {
  late Directory tmp;
  late String scad;
  late FakeScadRenderer renderer;
  late ScadCustomizer c;
  late List<String> copied;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('scad_section_test');
    scad = '${tmp.path}/part.scad';
    File(scad).writeAsStringSync(_source);
    renderer = FakeScadRenderer();
    copied = [];
    c = ScadCustomizer(
      scadPath: scad,
      renderer: renderer,
      copyInto: (f, d) async => copied.add(f),
      rememberedSet: () => null,
      remember: (_) {},
    );
    await c.load();
  });

  tearDown(() {
    c.dispose();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pumpSection(WidgetTester t) async {
    t.view.physicalSize = const Size(500, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ScadCustomizeFields(customizer: c),
                ScadCustomizeControls(customizer: c),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  testWidgets('one field of the right type per parameter', (t) async {
    await pumpSection(t);
    expect(find.byType(ExpansionTile), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(key('param-width'), findsOneWidget);
    expect(key('param-count'), findsOneWidget);
    expect(find.byType(DropdownButton<Object>), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(key('param-label'), findsOneWidget);
    expect(key('param-size-0'), findsOneWidget);
    expect(key('param-size-1'), findsOneWidget);
    expect(key('param-size-2'), findsOneWidget);
  });

  testWidgets('a decimal step snaps to clean decimals', (t) async {
    final decimal = await t.runAsync(() async {
      final path = '${tmp.path}/dec.scad';
      File(path).writeAsStringSync('w = 5; // [1:0.1:100]\nh = 2; // [0:5]\n');
      final d = ScadCustomizer(
        scadPath: path,
        renderer: renderer,
        copyInto: (f, d) async {},
        rememberedSet: () => null,
        remember: (_) {},
      );
      await d.load();
      return d;
    });
    final d = decimal!;
    addTearDown(d.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ScadCustomizeFields(customizer: d),
                ScadCustomizeControls(customizer: d),
              ],
            ),
          ),
        ),
      ),
    );
    Slider slider(String name) => t.widget<Slider>(key('param-$name'));
    slider('w').onChanged!(3.31);
    expect(d.values['w'], 3.3);
    slider('w').onChanged!(99.94);
    expect(d.values['w'], 99.9);
    slider('h').onChanged!(3.2);
    expect(d.values['h'], 3);
    expect(d.values['h'], isA<int>());
  });

  testWidgets('slider edit then Generate renders the encoded value', (t) async {
    await pumpSection(t);
    await t.drag(find.byType(Slider), const Offset(60, 0));
    await t.pump();
    final width = c.values['width'];
    expect(width, isNot(20));
    await t.tap(key('customize-generate'));
    await t.pump();
    await t.pump();
    expect(renderer.valueCalls, hasLength(1));
    expect(renderer.valueCalls.single.values['width'], '$width');
  });

  testWidgets('numeric field keeps the slider in sync; invalid is ignored', (
    t,
  ) async {
    await pumpSection(t);
    await t.enterText(key('param-width-field'), '30');
    await t.pump();
    expect(c.values['width'], 30);
    expect(t.widget<Slider>(find.byType(Slider)).value, 30);
    await t.enterText(key('param-width-field'), 'abc');
    await t.pump();
    expect(c.values['width'], 30);
  });

  testWidgets('Export STL renders and copies the selected set', (t) async {
    File('${tmp.path}/gen.stl').writeAsStringSync('solid x');
    File('${tmp.path}/part.json')
        .writeAsStringSync('{"parameterSets":{"Wide":{"width":"30"}}}');
    await t.runAsync(c.load);
    renderer.valueResult = ScadOk('${tmp.path}/gen.stl');
    await pumpSection(t);
    await t.tap(key('customize-export'));
    // The staging copy is real (async) file IO.
    for (var i = 0; i < 50 && copied.isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    expect(renderer.valueCalls.single.values['width'], '30');
    expect(copied.single, endsWith('/part-Wide.stl'));
  });

  void writeSets(String json) =>
      File('${tmp.path}/part.json').writeAsStringSync(json);

  const twoSets = '{"parameterSets":{"A":{"width":"30"},"B":{"width":"40"}}}';

  Future<void> waitCopied(WidgetTester t) async {
    for (var i = 0; i < 50 && copied.isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
  }

  String exportLabel(WidgetTester t) =>
      (t.widget<OutlinedButton>(key('customize-export')).child! as Text).data!;

  testWidgets('picker lists sets and marks the dirty one', (t) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    expect(find.text('A'), findsWidgets);
    await t.tap(key('customize-set-picker'));
    await t.pump();
    expect(find.text('A'), findsWidgets);
    expect(find.text('B'), findsWidgets);
    await t.tap(find.text('A').last);
    await t.pump();
    expect(exportLabel(t), 'Export STL');
    await t.enterText(key('param-width-field'), '33');
    await t.pump();
    expect(find.text('A •'), findsWidgets);
    expect(exportLabel(t), 'Save & Export STL');
  });

  testWidgets('switching with unsaved changes asks to discard', (t) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    await t.enterText(key('param-width-field'), '33');
    await t.pump();
    Future<void> pickB() async {
      await t.tap(key('customize-set-picker'));
      await t.pump();
      await t.tap(find.text('B').last);
      await t.pumpAndSettle();
    }

    await pickB();
    expect(find.text('Discard changes to A?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(c.selectedSet, 'A');
    expect(c.values['width'], 33);
    await pickB();
    await t.tap(key('confirm-discard'));
    await t.pumpAndSettle();
    expect(c.selectedSet, 'B');
    expect(c.values['width'], 40);
  });

  testWidgets('save as new asks for a name and rejects a duplicate', (t) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    await t.tap(key('customize-save-as-new'));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(key('set-name-ok')).onPressed, isNull);
    await t.enterText(key('set-name-field'), 'A');
    await t.pump();
    expect(find.text('A set named "A" already exists'), findsOneWidget);
    expect(t.widget<FilledButton>(key('set-name-ok')).onPressed, isNull);
    await t.enterText(key('set-name-field'), 'Wide');
    await t.pump();
    await t.tap(key('set-name-ok'));
    await t.pumpAndSettle();
    expect(c.selectedSet, 'Wide');
  });

  testWidgets('no sets: Save & Export asks for a name, then exports', (
    t,
  ) async {
    File('${tmp.path}/gen.stl').writeAsStringSync('solid x');
    renderer.valueResult = ScadOk('${tmp.path}/gen.stl');
    await pumpSection(t);
    expect(find.text('No saved sets'), findsOneWidget);
    expect(exportLabel(t), 'Save & Export STL');
    await t.tap(key('customize-export'));
    // ensureLoaded's future belongs to the real zone.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pumpAndSettle();
    expect(find.text('Save parameter set'), findsOneWidget);
    await t.enterText(key('set-name-field'), 'Wide');
    await t.pump();
    await t.tap(key('set-name-ok'));
    await t.pump();
    await waitCopied(t);
    expect(c.selectedSet, 'Wide');
    expect(copied.single, endsWith('/part-Wide.stl'));
  });

  testWidgets('rename uses the name dialog', (t) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    await t.tap(key('customize-set-menu'));
    await t.pumpAndSettle();
    await t.tap(key('customize-rename'));
    await t.pumpAndSettle();
    expect(find.text('Rename parameter set'), findsOneWidget);
    await t.enterText(key('set-name-field'), 'B');
    await t.pump();
    expect(t.widget<FilledButton>(key('set-name-ok')).onPressed, isNull);
    await t.enterText(key('set-name-field'), 'Z');
    await t.pump();
    await t.tap(key('set-name-ok'));
    await t.pumpAndSettle();
    expect(c.setNames, ['Z', 'B']);
    expect(c.selectedSet, 'Z');
  });

  testWidgets('a failed action shows the message without the exception type', (
    t,
  ) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    await t.tap(key('customize-set-menu'));
    await t.pumpAndSettle();
    await t.tap(key('customize-rename'));
    await t.pumpAndSettle();
    await t.enterText(key('set-name-field'), 'Z');
    await t.pump();
    writeSets('{"parameterSets": {}}'); // A vanishes behind the dialog
    await t.tap(key('set-name-ok'));
    await t.pumpAndSettle();
    expect(find.text('The set "A" no longer exists'), findsOneWidget);
    expect(find.textContaining('Bad state'), findsNothing);
  });

  testWidgets('delete confirms and falls back', (t) async {
    writeSets(twoSets);
    await t.runAsync(c.load);
    await pumpSection(t);
    await t.tap(key('customize-set-menu'));
    await t.pumpAndSettle();
    await t.tap(key('customize-delete'));
    await t.pumpAndSettle();
    expect(find.text('Delete set A?'), findsOneWidget);
    await t.tap(key('confirm-delete'));
    await t.pumpAndSettle();
    expect(c.setNames, ['B']);
    expect(c.selectedSet, 'B');
    expect(c.values['width'], 40);
  });

  testWidgets('Cancel is visible only while rendering', (t) async {
    final hold = Completer<void>();
    renderer.valueHolds.add(hold);
    await pumpSection(t);
    expect(key('customize-cancel'), findsNothing);
    await t.tap(key('customize-generate'));
    await t.pump();
    expect(key('customize-cancel'), findsOneWidget);
    await t.tap(key('customize-cancel'));
    await t.pump();
    expect(key('customize-cancel'), findsNothing);
  });

  testWidgets('unparsable sidecar disables set actions; export reads '
      'Export STL', (t) async {
    writeSets('{ not json');
    await t.runAsync(c.load);
    await pumpSection(t);
    expect(find.textContaining('Could not read part.json'), findsOneWidget);
    expect(key('customize-set-picker'), findsNothing);
    expect(
      t.widget<ButtonStyleButton>(key('customize-save')).onPressed,
      isNull,
    );
    expect(
      t.widget<ButtonStyleButton>(key('customize-save-as-new')).onPressed,
      isNull,
    );
    expect(
      t.widget<PopupMenuButton<String>>(key('customize-set-menu')).enabled,
      isFalse,
    );
    expect(exportLabel(t), 'Export STL');
  });

  testWidgets('a render error shows in a selectable box', (t) async {
    renderer.valueResult = ScadError('ERROR: boom');
    await pumpSection(t);
    await t.tap(key('customize-generate'));
    await t.pump();
    await t.pump();
    expect(find.widgetWithText(SelectableText, 'ERROR: boom'), findsOneWidget);
  });

  testWidgets('a long render error is capped at 120 px', (t) async {
    renderer.valueResult = ScadError(List.filled(200, 'ERROR line').join('\n'));
    await pumpSection(t);
    await t.tap(key('customize-generate'));
    await t.pump();
    await t.pump();
    // 120 px box plus its 8 px top margin.
    expect(t.getSize(key('customize-error')).height, lessThanOrEqualTo(128));
  });

  testWidgets('Reset to original restores the file values', (t) async {
    await pumpSection(t);
    await t.enterText(key('param-width-field'), '30');
    await t.pump();
    await t.tap(key('customize-reset'));
    await t.pump();
    expect(c.values['width'], 20);
    expect(t.widget<Slider>(find.byType(Slider)).value, 20);
  });

  testWidgets('fields in a group are left-aligned like ungrouped ones', (
    t,
  ) async {
    await pumpSection(t);
    // Narrow fields (number box, dropdown) start at the tile's left edge.
    final tileLeft = t.getTopLeft(find.byType(ExpansionTile)).dx;
    expect(t.getTopLeft(key('param-count')).dx, tileLeft);
    expect(t.getTopLeft(find.byType(DropdownButton<Object>)).dx, tileLeft);
  });

  testWidgets('collapsing a group, then reopening the form, does not crash', (
    t,
  ) async {
    await pumpSection(t);
    await t.tap(find.text('Size'));
    await t.pumpAndSettle();
    await t.tap(find.text('Size'));
    await t.pumpAndSettle();
    // The pane drops the form when another file is shown, then rebuilds it.
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    await pumpSection(t);
    expect(t.takeException(), isNull);
    expect(key('param-count'), findsOneWidget);
  });

  testWidgets('a collapsed group stays collapsed when the form reopens', (
    t,
  ) async {
    await pumpSection(t);
    await t.tap(find.text('Size'));
    await t.pumpAndSettle();
    expect(key('param-count'), findsNothing);
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    await pumpSection(t);
    expect(key('param-count'), findsNothing);
  });
}
