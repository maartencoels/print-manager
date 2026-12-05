import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/scad/param_sets.dart';
import 'package:print_browser/scad/scad_params.dart';

ScadParam _p(String name, Object d, ParamWidget w) =>
    ScadParam(name: name, defaultValue: d, widget: w);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('param_sets'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('sidecarPathFor swaps the extension', () {
    expect(sidecarPathFor('/a/b/box.scad'), '/a/b/box.json');
  });

  test('keeps foreign sets and keys', () {
    final path = '${dir.path}/m.json';
    File(path).writeAsStringSync(
      jsonEncode({
        'fileFormatVersion': '1',
        'extra': 1,
        'parameterSets': {
          'Mine': {'a': '1', 'b': 'x'},
          'Default': {'a': '9'},
        },
      }),
    );
    final sets = ParamSets.read(path)!;
    sets.put('Default', {'a': '5'});
    sets.write(path);
    final out = jsonDecode(File(path).readAsStringSync()) as Map;
    expect(out['extra'], 1);
    expect(out['parameterSets']['Mine'], {'a': '1', 'b': 'x'});
    expect(out['parameterSets']['Default'], {'a': '5'});
    expect(File('$path.tmp').existsSync(), isFalse);
  });

  test('creates file when missing', () {
    final path = '${dir.path}/new.json';
    expect(ParamSets.read(path), isNull);
    final sets = ParamSets();
    sets.put('Default', {'w': '3'});
    sets.write(path);
    expect(jsonDecode(File(path).readAsStringSync()), {
      'fileFormatVersion': '1',
      'parameterSets': {
        'Default': {'w': '3'},
      },
    });
  });

  test('unparsable throws and file is untouched', () {
    final path = '${dir.path}/bad.json';
    File(path).writeAsStringSync('{not json');
    expect(() => ParamSets.read(path), throwsFormatException);
    expect(File(path).readAsStringSync(), '{not json');
  });

  test('wrong-shaped json throws FormatException', () {
    final path = '${dir.path}/arr.json';
    File(path).writeAsStringSync('[1]');
    expect(() => ParamSets.read(path), throwsFormatException);
  });

  test('set returns null for unknown name', () {
    expect(ParamSets().set('nope'), isNull);
  });

  test('encode matches OpenSCAD (strings bare)', () {
    expect(encodeScadValue(120), '120');
    expect(encodeScadValue(120.0), '120');
    expect(encodeScadValue(2.5), '2.5');
    expect(encodeScadValue(true), 'true');
    expect(encodeScadValue('abc'), 'abc');
    expect(encodeScadValue([1, 2.5]), '[1, 2.5]');
  });

  test('decode round-trips each type', () {
    final n = _p('n', 1, ParamWidget.number);
    final b = _p('b', false, ParamWidget.checkbox);
    final s = _p('s', 'd', ParamWidget.text);
    final v = _p('v', [1, 2], ParamWidget.vector);
    expect(decodeScadValue(encodeScadValue(2.5), n), 2.5);
    expect(decodeScadValue(encodeScadValue(true), b), true);
    expect(decodeScadValue(encodeScadValue('abc'), s), 'abc');
    expect(decodeScadValue(encodeScadValue([3, 4.5]), v), [3, 4.5]);
  });

  test('decode falls back to default on bad input', () {
    expect(decodeScadValue('x', _p('n', 7, ParamWidget.number)), 7);
    expect(decodeScadValue('maybe', _p('b', true, ParamWidget.checkbox)), true);
    expect(decodeScadValue('[1,x]', _p('v', [1, 2], ParamWidget.vector)), [
      1,
      2,
    ]);
    expect(decodeScadValue('3', _p('v', [1, 2], ParamWidget.vector)), [1, 2]);
  });

  ParamSets setsOf(Map<String, Map<String, String>> m) {
    final s = ParamSets();
    m.forEach(s.put);
    return s;
  }

  test('names in file order; rename keeps position; remove drops; put keeps '
      'position', () {
    final path = '${dir.path}/o.json';
    setsOf({
      'A': {'a': '1'},
      'B': {'a': '2'},
      'C': {'a': '3'},
    }).write(path);
    final s = ParamSets.read(path)!..rename('B', 'Z');
    s.write(path);
    var back = ParamSets.read(path)!;
    expect(back.names, ['A', 'Z', 'C']);
    expect(back.set('Z'), {'a': '2'});
    back
      ..remove('A')
      ..write(path);
    back = ParamSets.read(path)!;
    expect(back.names, ['Z', 'C']);
    back
      ..put('Z', {'a': '9'})
      ..write(path);
    back = ParamSets.read(path)!;
    expect(back.names, ['Z', 'C']);
    expect(back.set('Z'), {'a': '9'});
    back.put('N', {});
    expect(back.names, ['Z', 'C', 'N']);
  });

  test('rename onto an existing name throws and changes nothing', () {
    final s = setsOf({
      'A': {'a': '1'},
      'B': {'a': '2'},
    });
    expect(() => s.rename('A', 'B'), throwsArgumentError);
    expect(s.names, ['A', 'B']);
    expect(s.set('B'), {'a': '2'});
    s.rename('A', 'A');
    expect(s.names, ['A', 'B']);
  });

  test('effectiveSetName', () {
    final ab = setsOf({'A': {}, 'B': {}});
    expect(effectiveSetName(ab, 'B'), 'B');
    expect(effectiveSetName(ab, 'gone'), 'A');
    expect(effectiveSetName(ab, null), 'A');
    expect(effectiveSetName(ParamSets(), 'x'), isNull);
    expect(effectiveSetName(null, 'x'), isNull);
  });

  test('valuesFor fills missing params with defaults', () {
    final params = [
      _p('a', 1, ParamWidget.number),
      _p('b', 2, ParamWidget.number),
      _p('s', 'x', ParamWidget.text),
    ];
    expect(valuesFor(params, {'a': '5', 'zzz': '1'}), {
      'a': 5,
      'b': 2,
      's': 'x',
    });
    expect(valuesFor(params, null), {'a': 1, 'b': 2, 's': 'x'});
  });

  group('sidecarStamp', () {
    late String scad, sidecar;
    setUp(() {
      scad = '${dir.path}/m.scad';
      sidecar = '${dir.path}/m.json';
    });

    void writeDoc(Map<String, Object> sets) => File(sidecar).writeAsStringSync(
      jsonEncode({'fileFormatVersion': '1', 'parameterSets': sets}),
    );

    test('is 0 when there is no sidecar or no set', () {
      expect(sidecarStamp(scad), 0);
      writeDoc({});
      expect(sidecarStamp(scad), 0);
    });

    test('ignores sets that are not effective', () {
      writeDoc({
        'A': {'a': '1'},
        'B': {'a': '1'},
      });
      final before = sidecarStamp(scad);
      expect(before, isNot(0));
      writeDoc({
        'A': {'a': '1'},
        'B': {'a': '2'},
      });
      expect(sidecarStamp(scad), before);
      writeDoc({
        'A': {'a': '2'},
        'B': {'a': '2'},
      });
      expect(sidecarStamp(scad), isNot(before));
    });

    test('remembered set changes it, as does renaming the effective set', () {
      writeDoc({
        'A': {'a': '1'},
        'B': {'a': '1'},
      });
      final plain = sidecarStamp(scad);
      expect(sidecarStamp(scad, remembered: 'B'), isNot(plain));
      writeDoc({
        'A2': {'a': '1'},
        'B': {'a': '1'},
      });
      expect(sidecarStamp(scad), isNot(plain));
    });

    test('a remembered set that is gone falls back to the first set', () {
      writeDoc({
        'A': {'a': '1'},
        'B': {'a': '2'},
      });
      final plain = sidecarStamp(scad);
      expect(sidecarStamp(scad, remembered: 'gone'), plain);
      expect(sidecarStamp(scad, remembered: 'A'), plain);
    });

    test('is the mtime when unparsable', () {
      File(sidecar).writeAsStringSync('{not json');
      final t = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      File(sidecar).setLastModifiedSync(t);
      expect(sidecarStamp(scad), t.millisecondsSinceEpoch);
    });
  });

  test('setNameError', () {
    expect(setNameError('', []), 'Enter a name');
    expect(setNameError('  ', []), 'Enter a name');
    expect(setNameError(' A ', ['A']), 'A set named "A" already exists');
    expect(setNameError('a', ['A']), isNull);
  });

  group('exportFileName', () {
    test('basic', () {
      expect(exportFileName('bracket.scad', 'Wide'), 'bracket-Wide.stl');
      expect(exportFileName('bracket.scad', null), 'bracket.stl');
      expect(exportFileName('b.scad', 'x/y:z'), 'b-x-y-z.stl');
    });

    test('long set name is cut to 200 bytes', () {
      final n = exportFileName('bracket.scad', 'x' * 300);
      expect(n, startsWith('bracket-'));
      expect(n, endsWith('.stl'));
      expect(utf8.encode(n).length, lessThanOrEqualTo(200));
    });

    test('never cuts inside a character', () {
      final n = exportFileName('bracket.scad', '日' * 100);
      expect(utf8.encode(n).length, lessThanOrEqualTo(200));
      expect(n, isNot(contains('�')));
      expect(n.substring(8, n.length - 4), '日' * ((200 - 12) ~/ 3));
    });

    test('a huge multi-byte stem is trimmed on a character boundary', () {
      for (final set in ['Wide', null]) {
        final n = exportFileName('${'é/:' * 200}.scad', set);
        expect(utf8.encode(n).length, lessThanOrEqualTo(200));
        expect(utf8.decode(utf8.encode(n)), n);
        expect(n, endsWith('.stl'));
        expect(n.contains('/') || n.contains(':'), isFalse);
      }
      final n = exportFileName('${'日' * 200}.scad', null);
      expect(utf8.encode(n).length, lessThanOrEqualTo(200));
      expect(n, '${'日' * 65}.stl');
    });
  });
}
