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
    sets.put(defaultSetName, {'a': '5'});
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
    sets.put(defaultSetName, {'w': '3'});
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

  test('effectiveValues precedence', () {
    final params = [
      _p('a', 1, ParamWidget.number),
      _p('b', 2, ParamWidget.number),
      _p('c', 3, ParamWidget.number),
    ];
    final sets = ParamSets()
      ..put(defaultSetName, {'b': '20', 'c': '30', 'zzz': '1'})
      ..put(lastUsedSetName, {'c': '300'});
    expect(effectiveValues(params, sets, preferLastUsed: true), {
      'a': 1,
      'b': 20,
      'c': 300,
    });
    expect(effectiveValues(params, sets, preferLastUsed: false), {
      'a': 1,
      'b': 20,
      'c': 30,
    });
    expect(effectiveValues(params, null, preferLastUsed: true), {
      'a': 1,
      'b': 2,
      'c': 3,
    });
  });

  group('sidecarStamp', () {
    late String scad, sidecar;
    setUp(() {
      scad = '${dir.path}/m.scad';
      sidecar = '${dir.path}/m.json';
    });

    void writeDoc(Map<String, Object> sets, {Map<String, Object>? extra}) =>
        File(sidecar).writeAsStringSync(
          jsonEncode({
            'fileFormatVersion': '1',
            ...?extra,
            'parameterSets': sets,
          }),
        );

    test('is 0 when missing or without a Default set', () {
      expect(sidecarStamp(scad), 0);
      writeDoc({
        lastUsedSetName: {'a': '1'},
      });
      expect(sidecarStamp(scad), 0);
    });

    test('writing Last used leaves it unchanged', () {
      writeDoc({
        defaultSetName: {'a': '1', 'b': 'x'},
      });
      final before = sidecarStamp(scad);
      expect(before, isNot(0));
      ParamSets.read(sidecar)!
        ..put(lastUsedSetName, {'a': '7'})
        ..write(sidecar);
      File(sidecar)
          .setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      expect(sidecarStamp(scad), before);
      // Key order, other keys and formatting do not matter either.
      writeDoc(
        {
          lastUsedSetName: {'a': '8'},
          defaultSetName: {'b': 'x', 'a': '1'},
        },
        extra: {'other': true},
      );
      expect(sidecarStamp(scad), before);
    });

    test('changing Default changes it', () {
      writeDoc({
        defaultSetName: {'a': '1'},
      });
      final before = sidecarStamp(scad);
      writeDoc({
        defaultSetName: {'a': '2'},
      });
      expect(sidecarStamp(scad), isNot(before));
    });

    test('is the mtime when unparsable', () {
      File(sidecar).writeAsStringSync('{not json');
      final t = DateTime.fromMillisecondsSinceEpoch(1700000000000);
      File(sidecar).setLastModifiedSync(t);
      expect(sidecarStamp(scad), t.millisecondsSinceEpoch);
    });
  });
}
