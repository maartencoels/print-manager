import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/scad_customizer.dart';
import 'package:print_browser/scad/scad_params.dart';

import '../fixtures/fakes.dart';

const _source = '''
width = 100; // [10:200]
lid = true;
label = "hi";
module m() {}
''';

void main() {
  late Directory dir;
  late String scad, sidecar;
  late FakeScadRenderer fake;
  late List<String> copied, refreshed;
  late ScadCustomizer c;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('customizer');
    scad = p.join(dir.path, 'box.scad');
    sidecar = p.join(dir.path, 'box.json');
    File(scad).writeAsStringSync(_source);
    fake = FakeScadRenderer();
    copied = [];
    refreshed = [];
    c = ScadCustomizer(
      scadPath: scad,
      renderer: fake,
      copyInto: (f, d) async => copied.add('$f -> $d'),
      refreshFolder: refreshed.add,
    );
  });
  tearDown(() {
    c.dispose();
    dir.deleteSync(recursive: true);
  });

  Map<String, dynamic> sidecarJson() =>
      jsonDecode(File(sidecar).readAsStringSync()) as Map<String, dynamic>;

  test('load picks Last used over Default over file values', () async {
    File(sidecar).writeAsStringSync(
      jsonEncode({
        'fileFormatVersion': '1',
        'parameterSets': {
          'Default': {'width': '120', 'lid': 'false'},
          'Last used': {'width': '150'},
        },
      }),
    );
    await c.load();
    expect(c.values, {'width': 150, 'lid': false, 'label': 'hi'});
    expect(c.sidecarError, isNull);
  });

  group('ensureLoaded', () {
    void bumpScad(String body) => File(scad)
      ..writeAsStringSync(body)
      ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));

    test('loads once while nothing changed', () async {
      await c.ensureLoaded();
      c.setValue('width', 130);
      await c.ensureLoaded();
      expect(c.values['width'], 130);
    });

    test('reloads after the scad changed', () async {
      await c.ensureLoaded();
      c.setValue('width', 130);
      bumpScad('depth = 5; // [1:10]\ncube(depth);\n');
      await c.ensureLoaded();
      expect(c.params.map((q) => q.name), ['depth']);
      expect(c.values, {'depth': 5});
    });

    test('reloads after the Default set changed elsewhere', () async {
      await c.ensureLoaded();
      File(sidecar).writeAsStringSync(
        jsonEncode({
          'parameterSets': {
            'Default': {'width': '42'},
          },
        }),
      );
      await c.ensureLoaded();
      expect(c.values['width'], 42);
    });

    test('its own writes do not reload', () async {
      await c.ensureLoaded();
      c.setValue('width', 130);
      await c.generate(); // writes Last used
      c.setValue('width', 140);
      await c.saveAsDefault(); // writes Default
      c.setValue('width', 150);
      await c.ensureLoaded();
      expect(c.values['width'], 150);
    });

    test('does not reload while rendering', () async {
      await c.ensureLoaded();
      final hold = Completer<void>();
      fake.valueHolds.add(hold);
      c.setValue('width', 130);
      final f = c.generate();
      bumpScad('depth = 5;\n');
      await c.ensureLoaded();
      expect(c.values['width'], 130);
      hold.complete();
      await f;
      await c.ensureLoaded();
      expect(c.params.map((q) => q.name), ['depth']);
    });
  });

  test('generate renders then writes Last used', () async {
    await c.load();
    final hold = Completer<void>();
    fake.valueHolds.add(hold);
    c.setValue('width', 120);
    final f = c.generate();
    expect(c.status, CustomizeStatus.rendering);
    hold.complete();
    await f;
    expect(c.status, CustomizeStatus.done);
    expect(c.generatedStl, '$scad.generated.stl');
    expect(fake.valueCalls.single.values, {
      'width': '120',
      'lid': 'true',
      'label': 'hi',
    });
    expect(sidecarJson()['parameterSets']['Last used'], {
      'width': '120',
      'lid': 'true',
      'label': 'hi',
    });
  });

  test('a failing render sets error and leaves the sidecar alone', () async {
    await c.load();
    fake.valueResult = ScadError('boom');
    await c.generate();
    expect(c.status, CustomizeStatus.failed);
    expect(c.error, 'boom');
    expect(File(sidecar).existsSync(), isFalse);
  });

  test('second generate cancels the first', () async {
    await c.load();
    final holds = [Completer<void>(), Completer<void>()];
    fake.valueHolds.addAll(holds);
    fake.valueResult = ScadOk('/second.stl');
    final first = c.generate();
    final second = c.generate();
    expect(fake.valueCalls[0].cancel!.isCancelled, isTrue);
    expect(fake.valueCalls[1].cancel!.isCancelled, isFalse);
    holds[1].complete();
    await Future.wait([first, second]);
    expect(c.generatedStl, '/second.stl');
    expect(c.status, CustomizeStatus.done);
  });

  test('cancelled superseded render does not touch state', () async {
    await c.load();
    final holds = [Completer<void>(), Completer<void>()];
    fake.valueHolds.addAll(holds);
    final first = c.generate();
    final second = c.generate();
    await first; // returns ScadCancelled; must not reset status
    expect(c.status, CustomizeStatus.rendering);
    expect(c.generatedStl, isNull);
    holds[1].complete();
    await second;
    expect(c.status, CustomizeStatus.done);
  });

  test('cancel returns to idle, or done after an earlier result', () async {
    await c.load();
    fake.valueHolds.add(Completer<void>());
    final f = c.generate();
    c.cancel();
    expect(c.status, CustomizeStatus.idle);
    expect(fake.valueCalls.single.cancel!.isCancelled, isTrue);
    await f;
    expect(c.status, CustomizeStatus.idle);

    await c.generate();
    expect(c.status, CustomizeStatus.done);
    fake.valueHolds.add(Completer<void>());
    final g = c.generate();
    c.cancel();
    await g;
    expect(c.status, CustomizeStatus.done);
    expect(c.generatedStl, isNotNull);
  });

  test('dispose cancels a running render', () async {
    await c.load();
    fake.valueHolds.add(Completer<void>());
    final f = c.generate();
    c.dispose();
    expect(fake.valueCalls.single.cancel!.isCancelled, isTrue);
    await f;
    c = ScadCustomizer(
      scadPath: scad,
      renderer: fake,
      copyInto: (f, d) async {},
      refreshFolder: (_) {},
    ); // for tearDown
  });

  test('saveAsDefault keeps foreign sets and merges old keys', () async {
    File(sidecar).writeAsStringSync(
      jsonEncode({
        'fileFormatVersion': '1',
        'extra': 1,
        'parameterSets': {
          'Mine': {'width': '1'},
          'Default': {'gone': '7'},
        },
      }),
    );
    await c.load();
    c.setValue('width', 130);
    await c.saveAsDefault();
    final j = sidecarJson();
    expect(j['extra'], 1);
    expect(j['parameterSets']['Mine'], {'width': '1'});
    expect(j['parameterSets']['Default'], {
      'gone': '7',
      'width': '130',
      'lid': 'true',
      'label': 'hi',
    });
    expect(refreshed, [dir.path]);
  });

  test('resetToOriginal restores file defaults, sidecar unchanged', () async {
    File(sidecar).writeAsStringSync(
      jsonEncode({
        'parameterSets': {
          'Default': {'width': '120'},
        },
      }),
    );
    final before = File(sidecar).readAsStringSync();
    await c.load();
    expect(c.values['width'], 120);
    c.resetToOriginal();
    expect(c.values, {'width': 100, 'lid': true, 'label': 'hi'});
    expect(File(sidecar).readAsStringSync(), before);
  });

  test('unparsable sidecar: generate works, file untouched', () async {
    File(sidecar).writeAsStringSync('{not json');
    await c.load();
    expect(
      c.sidecarError,
      'Could not read box.json; parameter sets are not saved',
    );
    expect(c.values['width'], 100);
    await c.generate();
    expect(c.status, CustomizeStatus.done);
    await c.saveAsDefault();
    expect(File(sidecar).readAsStringSync(), '{not json');
    expect(refreshed, isEmpty);
  });

  group('outputFileName', () {
    ScadParam num_(String n, num d) =>
        ScadParam(name: n, defaultValue: d, widget: ParamWidget.number);
    final box = [
      num_('width', 100),
      ScadParam(name: 'lid', defaultValue: true, widget: ParamWidget.checkbox),
      ScadParam(
        name: 'v',
        defaultValue: <num>[1, 2],
        widget: ParamWidget.vector,
      ),
      ScadParam(name: 'label', defaultValue: 'a', widget: ParamWidget.text),
    ];

    test('lists changed parameters', () {
      expect(
        outputFileName('box.scad', box, {
          'width': 120,
          'lid': false,
          'v': <num>[1, 2],
          'label': 'a',
        }),
        'box (width=120, lid=false).stl',
      );
      expect(
        outputFileName('box.scad', box, {
          'v': <num>[3, 4],
        }),
        'box (v=[3,4]).stl',
      );
    });

    test('no change gives the bare stem', () {
      expect(
        outputFileName('box.scad', box, {'width': 100, 'lid': true}),
        'box.stl',
      );
    });

    test('sanitizes and truncates', () {
      final name = outputFileName('box.scad', box, {
        'width': 120,
        'label': 'é/:\n' * 125,
      });
      expect(utf8.encode(name).length, lessThanOrEqualTo(200));
      expect(name, startsWith('box (width=120, …'));
      expect(name, endsWith(', …).stl'));
      expect(name.contains('/'), isFalse);
      expect(name.contains(':'), isFalse);
      expect(name.contains('\n'), isFalse);
    });
  });

  test('saveToProject copies a named file into the scad folder', () async {
    await c.load();
    final stl = File(p.join(dir.path, 'gen', 'x.stl'))
      ..createSync(recursive: true)
      ..writeAsStringSync('stl');
    fake.valueResult = ScadOk(stl.path);
    c.setValue('width', 120);
    await c.generate();
    String? staged;
    c.dispose();
    c = ScadCustomizer(
      scadPath: scad,
      renderer: fake,
      copyInto: (f, d) async {
        staged = f;
        expect(File(f).readAsStringSync(), 'stl');
        copied.add(d);
      },
      refreshFolder: refreshed.add,
    );
    await c.load();
    c.setValue('width', 120);
    await c.generate();
    await c.saveToProject();
    expect(p.basename(staged!), 'box (width=120).stl');
    expect(p.dirname(p.dirname(p.dirname(staged!))), p.join(dir.path, 'gen'));
    expect(p.basename(p.dirname(p.dirname(staged!))), 'out');
    expect(copied, [dir.path]);
  });

  test('saveToProject names the file from the rendered values', () async {
    final stl = File(p.join(dir.path, 'gen', 'x.stl'))
      ..createSync(recursive: true)
      ..writeAsStringSync('stl');
    String? staged;
    c.dispose();
    c = ScadCustomizer(
      scadPath: scad,
      renderer: fake,
      copyInto: (f, d) async => staged = f,
      refreshFolder: refreshed.add,
    );
    await c.load();
    fake.valueResult = ScadOk(stl.path);
    c.setValue('width', 120);
    await c.generate();
    c.setValue('width', 130);
    await c.saveToProject();
    expect(p.basename(staged!), 'box (width=120).stl');
  });

  group('outputFileName byte limits', () {
    ScadParam t(String n) =>
        ScadParam(name: n, defaultValue: 'a', widget: ParamWidget.text);

    void check(String name) {
      expect(utf8.encode(name).length, lessThanOrEqualTo(200));
      expect(utf8.decode(utf8.encode(name)), name);
      expect(name, endsWith('.stl'));
      expect(name.contains('/') || name.contains(':'), isFalse);
    }

    test('a huge multi-byte stem is trimmed on a character boundary', () {
      final name = outputFileName('${'é/:' * 200}.scad', [t('a')], {'a': 'b'});
      check(name);
      expect(name, contains(' (…).stl'));
    });

    test('a huge stem with no changes is trimmed', () {
      check(outputFileName('${'日' * 200}.scad', [t('a')], {'a': 'a'}));
    });

    test('only the first of several items fits', () {
      final long = 'é' * 90;
      final name = outputFileName(
        'box.scad',
        [t('a'), t('b'), t('c')],
        {'a': 'x', 'b': long, 'c': long},
      );
      check(name);
      expect(name, 'box (a=x, …).stl');
    });
  });
}
