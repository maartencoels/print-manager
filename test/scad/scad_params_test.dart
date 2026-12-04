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

  test('stops at first module or function', () {
    expect(parseScadParams('a = 1;\nmodule m() { }\nb = 2;').map((p) => p.name),
        ['a']);
    expect(
        parseScadParams('a = 1;\nfunction f(x) = x;\nb = 2;')
            .map((p) => p.name),
        ['a']);
  });

  test('ignores assignments inside braces', () {
    final ps = parseScadParams('''
a = 1;
if (a) {
  b = 2;
}
c = 3;
''');
    expect(ps.map((p) => p.name), ['a', 'c']);
  });

  test('non-literals are excluded', () {
    expect(parseScadParams('a = 1;\nw = a * 2;\nx = [a, 2];\ny = sin(3);'),
        hasLength(1));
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
    expect(ps.last.group, 'Size');
  });

  test('plain trailing comment is not a widget', () {
    final p = one('a = 5; // millimetres');
    expect(p.widget, ParamWidget.number);
  });

  test('block comment above is not a description', () {
    expect(one('/* x */\na = 1;').description, '');
  });
}
