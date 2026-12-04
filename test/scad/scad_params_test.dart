import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/scad/scad_params.dart';

void main() {
  ScadParam one(String src) {
    final ps = parseScadParams(src);
    expect(ps, hasLength(1));
    return ps.single;
  }

  test('range slider', () {
    final p = one('width = 120; // [50:200]');
    expect(p.widget, ParamWidget.slider);
    expect(p.min, 50);
    expect(p.max, 200);
    expect(p.step, isNull);
    expect(p.defaultValue, 120);
    expect(p.name, 'width');
  });

  test('range slider with step', () {
    final p = one('h = 5; // [1:0.5:10]');
    expect(p.widget, ParamWidget.slider);
    expect(p.min, 1);
    expect(p.step, 0.5);
    expect(p.max, 10);
  });

  test('string dropdown', () {
    final p = one('shape = "round"; // [round, square]');
    expect(p.widget, ParamWidget.dropdown);
    expect(p.options.map((o) => o.value), ['round', 'square']);
    expect(p.options.map((o) => o.label), ['round', 'square']);
    expect(p.defaultValue, 'round');
  });

  test('numeric dropdown with labels', () {
    final p = one('size = 20; // [10:Small, 20:Large]');
    expect(p.widget, ParamWidget.dropdown);
    expect(p.options[0].value, 10);
    expect(p.options[0].label, 'Small');
    expect(p.options[1].value, 20);
    expect(p.options[1].label, 'Large');
    expect(p.defaultValue, 20);
  });

  test('checkbox, text, vector, number', () {
    expect(one('lid = true;').widget, ParamWidget.checkbox);
    expect(one('lid = false;').defaultValue, false);
    final t = one('label = "Hi"; // 8');
    expect(t.widget, ParamWidget.text);
    expect(t.maxLength, 8);
    final v = one('v = [1, 2, 3];');
    expect(v.widget, ParamWidget.vector);
    expect(v.defaultValue, [1, 2, 3]);
    final n = one('t = 2.5;');
    expect(n.widget, ParamWidget.number);
    expect(n.defaultValue, 2.5);
    expect(one('n = -3;').defaultValue, -3);
    expect(one('s = "a";').widget, ParamWidget.text);
    expect(one('s = "a";').maxLength, isNull);
  });

  test('description from comment above', () {
    expect(one('// Wall thickness\nt = 2;').description, 'Wall thickness');
    expect(one('// Wall\n\nt = 2;').description, '');
    expect(one('t = 2;').description, '');
  });

  test('groups and hidden', () {
    final ps = parseScadParams('''
a = 1;
/* [Size] */
b = 2;
c = 3;
/* [Other] */
d = 4;
/* [Hidden] */
e = 5;
/* [Global] */
f = 6;
''');
    expect(ps.map((p) => p.name), ['a', 'b', 'c', 'd', 'f']);
    expect(ps.map((p) => p.group), ['', 'Size', 'Size', 'Other', 'Global']);
  });

  List<String> names(String src) =>
      parseScadParams(src).map((p) => p.name).toList();

  // Expected values below come from the bundled binary's
  // `--export-format param` on the same snippets.
  test('stops at the first statement with a brace block', () {
    expect(names('a = 1;\nmodule m() { }\nb = 2;'), ['a']);
    expect(names('a = 1;\nmodule m()\n{\n}\nb = 2;'), ['a']);
    expect(names('a = 1;\nif (a) { q = 1; }\nz = 9;'), ['a']);
    expect(names('a = 1;\n{ q = 1; }\nz = 9;'), ['a']);
    expect(names('a = 1;\ncube(1) { sphere(1); }\nz = 9;'), ['a']);
  });

  test(
    'stop is line granular: earlier statements on that line are dropped',
    () {
      expect(names('a=1; if (a) { q = 1; } z = 9;'), isEmpty);
      expect(names('a=1;\nb=2; module m(){}\nz = 9;'), ['a']);
    },
  );

  test('statements without braces do not stop', () {
    expect(names('a=1;\ncube(1);\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\nfunction f(x) = x;\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\nif (a) cube(1);\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\nfor (i=[0:1]) cube(1);\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\ninclude <x.scad>\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\nuse <x.scad>\nz = 9;'), ['a', 'z']);
    expect(names('a=1;\nw = a*2;\nz = 9;'), ['a', 'z']);
  });

  test('several statements on one line', () {
    expect(names('x = 7; y = 8;'), ['x', 'y']);
    final ps = parseScadParams('// d1\na = 1; b = 2;\n// d2\nc = 3;');
    expect(ps.map((p) => p.description), ['d1', 'd1', 'd2']);
  });

  test('annotation is ignored when the line has several statements', () {
    final ps = parseScadParams('b = 2; c = 3; // [1:5]');
    expect(ps.map((p) => p.widget), [ParamWidget.number, ParamWidget.number]);
  });

  test('multi-line assignment reads annotation from the name line', () {
    final ps = parseScadParams('// desc\nn = 5 // [1:3]\n;\nm = 2;');
    expect(ps.map((p) => p.name), ['n', 'm']);
    expect(ps[0].widget, ParamWidget.slider);
    expect(ps[0].description, 'desc');
    expect(ps[0].min, 1);
    expect(ps[0].max, 5);
    expect(ps[0].defaultValue, 5);
    expect(ps[1].widget, ParamWidget.number);
    // Annotation on the line after the name is not used.
    expect(one('s = \n"a"; // [a,b]').widget, ParamWidget.text);
    expect(one('b = 5\n// [1:9]\n;').widget, ParamWidget.number);
    final t = one('t = "x" // [x,y]\n;');
    expect(t.widget, ParamWidget.dropdown);
  });

  test('multi-line vector default', () {
    final ps = parseScadParams('colors = [\n  1, // one\n  2\n];\nk = 1;');
    expect(ps.map((p) => p.name), ['colors', 'k']);
    expect(ps[0].widget, ParamWidget.vector);
    expect(ps[0].defaultValue, [1, 2]);
  });

  test('slider range widens to contain the default', () {
    var p = one('n = 5; // [1:3]');
    expect([p.min, p.max], [1, 5]);
    p = one('m = 0; // [2:3]');
    expect([p.min, p.max], [0, 3]);
    p = one('l = 9; // [1:2:4]');
    expect([p.min, p.step, p.max], [1, 2, 9]);
    p = one('k = 1.5; // [1:2]');
    expect([p.min, p.max], [1, 2]);
  });

  test('group header applies from the next line', () {
    final ps = parseScadParams('/* [G] */ a = 1;\nb = 2; /* [H] */ c = 3;');
    expect(ps.map((p) => p.group), ['', 'G', 'G']);
  });

  test('plain single-line block comment resets the group', () {
    final ps = parseScadParams('/* [G] */\na=1;\n/* plain */\nb=2;\nc=3;');
    expect(ps.map((p) => p.group), ['G', '', '']);
  });

  test('multi-line block comment never sets or resets a group', () {
    final a = parseScadParams('/* [G] */\na=1;\n/* plain\nmore */\nb=2;');
    expect(a.map((p) => p.group), ['G', 'G']);
    final b = parseScadParams('a=1;\n/*\n[H]\n*/\nb=2;');
    expect(b.map((p) => p.group), ['', '']);
  });

  test('last group header on a line wins', () {
    final ps = parseScadParams('/* [H] */ /* [I] */\nb=2;');
    expect(ps.single.group, 'I');
  });

  test('non-literals are excluded', () {
    expect(
      parseScadParams('a = 1;\nw = a * 2;\nx = [a, 2];\ny = sin(3);'),
      hasLength(1),
    );
  });

  test('quotes containing // and ;', () {
    final p = one('s = "a//b;c"; // [a//b;c, d]');
    expect(p.defaultValue, 'a//b;c');
    expect(p.widget, ParamWidget.dropdown);
    expect(one(r's = "q\"x;"; // 5').defaultValue, 'q"x;');
  });

  test('block comment that is not a group is ignored', () {
    final ps = parseScadParams('''
/* just a comment
   with a = 5; inside */
b = 2;
/* [Size] */ c = 3;
''');
    expect(ps.map((p) => p.name), ['b', 'c']);
    expect(ps.last.group, '');
  });

  test('plain trailing comment is not a widget', () {
    final p = one('a = 5; // millimetres');
    expect(p.widget, ParamWidget.number);
  });

  test('block comment above is not a description', () {
    expect(one('/* x */\na = 1;').description, '');
  });
}
