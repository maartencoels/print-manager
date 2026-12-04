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
      refreshFolder: (_) {},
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
            child: ScadCustomizeSection(customizer: c),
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
        refreshFolder: (_) {},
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
            child: ScadCustomizeSection(customizer: d),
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

  testWidgets('Save to project is disabled before Generate, enabled after', (
    t,
  ) async {
    File('${tmp.path}/gen.stl').writeAsStringSync('solid x');
    renderer.valueResult = ScadOk('${tmp.path}/gen.stl');
    await pumpSection(t);
    expect(
      t.widget<ButtonStyleButton>(key('customize-save')).onPressed,
      isNull,
    );
    await t.tap(key('customize-generate'));
    await t.pump();
    await t.pump();
    expect(
      t.widget<ButtonStyleButton>(key('customize-save')).onPressed,
      isNotNull,
    );
    await t.tap(key('customize-save'));
    // The staging copy is real (async) file IO.
    for (var i = 0; i < 50 && copied.isEmpty; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await t.pump();
    }
    expect(copied, hasLength(1));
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

  testWidgets('a sidecar error disables Save as default and shows a warning', (
    t,
  ) async {
    File('${tmp.path}/part.json').writeAsStringSync('{ not json');
    await t.runAsync(c.load);
    await pumpSection(t);
    expect(
      t.widget<ButtonStyleButton>(key('customize-default')).onPressed,
      isNull,
    );
    expect(find.textContaining('Could not read part.json'), findsOneWidget);
  });

  testWidgets('a render error shows in a selectable box', (t) async {
    renderer.valueResult = ScadError('ERROR: boom');
    await pumpSection(t);
    await t.tap(key('customize-generate'));
    await t.pump();
    await t.pump();
    expect(find.widgetWithText(SelectableText, 'ERROR: boom'), findsOneWidget);
  });

  testWidgets('Save as default writes the sidecar; failure is shown', (
    t,
  ) async {
    await pumpSection(t);
    await t.tap(key('customize-default'));
    await t.pump();
    expect(File('${tmp.path}/part.json').existsSync(), isTrue);
    // Make the write fail: the sidecar path becomes a directory.
    File('${tmp.path}/part.json').deleteSync();
    Directory('${tmp.path}/part.json').createSync();
    await t.tap(key('customize-default'));
    await t.pump();
    await t.pump();
    expect(find.byType(SnackBar), findsOneWidget);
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
}
