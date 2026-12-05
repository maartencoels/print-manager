import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/scad_customizer.dart';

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
  late List<String> copied;
  late List<String?> remembers;
  String? remembered;
  late ScadCustomizer c;

  ScadCustomizer make(
    String path, {
    Future<void> Function(String f, String d)? copyInto,
  }) => ScadCustomizer(
    scadPath: path,
    renderer: fake,
    copyInto: copyInto ?? (f, d) async => copied.add('$f -> $d'),
    rememberedSet: () => remembered,
    remember: remembers.add,
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('customizer');
    scad = p.join(dir.path, 'box.scad');
    sidecar = p.join(dir.path, 'box.json');
    File(scad).writeAsStringSync(_source);
    fake = FakeScadRenderer();
    copied = [];
    remembers = [];
    remembered = null;
    c = make(scad);
  });
  tearDown(() {
    c.dispose();
    dir.deleteSync(recursive: true);
  });

  test('load uses the first set over the file values', () async {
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
    expect(c.values, {'width': 120, 'lid': false, 'label': 'hi'});
    expect(c.setNames, ['Default', 'Last used']);
    expect(c.selectedSet, 'Default');
    expect(c.isDirty, isFalse);
    expect(c.sidecarError, isNull);
  });

  test('without sets the form shows the file values', () async {
    await c.load();
    expect(c.values, {'width': 100, 'lid': true, 'label': 'hi'});
    expect(c.setNames, isEmpty);
    expect(c.selectedSet, isNull);
    expect(c.isDirty, isFalse);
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
      bumpScad('depth = 5; // [1:10]\ncube(depth);\n');
      await c.ensureLoaded();
      expect(c.params.map((q) => q.name), ['depth']);
      expect(c.values, {'depth': 5});
    });

    test('a scad change keeps edits only for params still declared', () async {
      await c.ensureLoaded();
      c.setValue('width', 130);
      c.setValue('label', 'yo');
      bumpScad('width = 100;\ndepth = 5; // [1:10]\ncube(depth);\n');
      await c.ensureLoaded();
      expect(c.values, {'width': 130, 'depth': 5});
      expect(c.isDirty, isTrue);
    });

    test('reloads after the sidecar changed elsewhere', () async {
      await c.ensureLoaded();
      File(sidecar).writeAsStringSync(
        jsonEncode({
          'parameterSets': {
            'Mine': {'width': '42'},
          },
        }),
      );
      await c.ensureLoaded();
      expect(c.values['width'], 42);
      expect(c.setNames, ['Mine']);
      expect(c.selectedSet, 'Mine');
    });

    test('its own writes do not reload', () async {
      File(sidecar).writeAsStringSync(
        jsonEncode({
          'parameterSets': {
            'A': {'width': '1'},
          },
        }),
      );
      final first = c.ensureLoaded();
      await first;
      c.setValue('width', 140);
      c.save();
      c.saveAsNew('B');
      expect(identical(c.ensureLoaded(), first), isTrue);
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

  test('generate renders and writes nothing', () async {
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
    expect(File(sidecar).existsSync(), isFalse);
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
    c = make(scad); // for tearDown
  });

  test('resetToOriginal restores file defaults, sidecar unchanged', () async {
    File(sidecar).writeAsStringSync(
      jsonEncode({
        'parameterSets': {
          'A': {'width': '120'},
        },
      }),
    );
    final before = File(sidecar).readAsStringSync();
    await c.load();
    expect(c.values['width'], 120);
    expect(c.isDirty, isFalse);
    c.resetToOriginal();
    expect(c.values, {'width': 100, 'lid': true, 'label': 'hi'});
    expect(c.isDirty, isTrue);
    expect(c.selectedSet, 'A');
    expect(File(sidecar).readAsStringSync(), before);
  });

  test(
    'unparsable sidecar: generate works, set actions write nothing',
    () async {
      File(sidecar).writeAsStringSync('{not json');
      await c.load();
      expect(
        c.sidecarError,
        'Could not read box.json; parameter sets are not saved',
      );
      expect(c.values['width'], 100);
      expect(c.setNames, isEmpty);
      await c.generate();
      expect(c.status, CustomizeStatus.done);
      expect(() => c.saveAsNew('A'), throwsStateError);
      expect(File(sidecar).readAsStringSync(), '{not json');
      expect(remembers, isEmpty);
    },
  );

  group('named sets', () {
    late String bracket, bracketJson;
    late List<({String file, String dir})> exports;
    var bump = 0;

    const src = 'w = 1; // [0:100]\nh = 4;\ncube([w, h, 1]);\n';

    /// Writes the sidecar as another program would, with a fresh mtime.
    void writeSets(Map<String, Map<String, String>> sets) {
      File(bracketJson)
        ..writeAsStringSync(
          jsonEncode({'fileFormatVersion': '1', 'parameterSets': sets}),
        )
        ..setLastModifiedSync(DateTime.now().add(Duration(minutes: ++bump)));
    }

    Map<String, dynamic> sets() =>
        (jsonDecode(File(bracketJson).readAsStringSync())
                as Map<String, dynamic>)['parameterSets']
            as Map<String, dynamic>;

    setUp(() {
      bracket = p.join(dir.path, 'bracket.scad');
      bracketJson = p.join(dir.path, 'bracket.json');
      File(bracket).writeAsStringSync(src);
      exports = [];
      fake.valueResult = ScadOk(
        (File(p.join(dir.path, 'gen', 'x.stl'))
              ..createSync(recursive: true)
              ..writeAsStringSync('stl'))
            .path,
      );
      c.dispose();
      c = make(
        bracket,
        copyInto: (f, d) async {
          expect(File(f).readAsStringSync(), 'stl');
          exports.add((file: f, dir: d));
        },
      );
    });

    test('opens on the remembered set, else the first', () async {
      writeSets({
        'A': {'w': '1'},
        'B': {'w': '2'},
      });
      remembered = 'B';
      await c.load();
      expect(c.values['w'], 2);
      expect(c.selectedSet, 'B');
      c.dispose();
      remembered = null;
      c = make(bracket);
      await c.load();
      expect(c.values['w'], 1);
      expect(c.selectedSet, 'A');
      // A remembered set that no longer exists falls back to the first.
      c.dispose();
      remembered = 'gone';
      c = make(bracket);
      await c.load();
      expect(c.selectedSet, 'A');
      expect(remembers, isEmpty);
    });

    test('generate never writes the sidecar', () async {
      writeSets({
        'A': {'w': '1'},
      });
      final before = File(bracketJson).readAsBytesSync();
      await c.load();
      c.setValue('w', 7);
      await c.generate();
      expect(c.status, CustomizeStatus.done);
      expect(File(bracketJson).readAsBytesSync(), before);
      expect(c.isDirty, isTrue);
      expect(sets().keys, ['A']);
    });

    test('save writes the selected set only and keeps foreign keys', () async {
      writeSets({
        'A': {'w': '1', 'old': 'x'},
        'B': {'w': '2'},
      });
      await c.load();
      c.setValue('w', 5);
      expect(c.isDirty, isTrue);
      c.save();
      expect(sets(), {
        'A': {'w': '5', 'old': 'x', 'h': '4'},
        'B': {'w': '2'},
      });
      expect(c.isDirty, isFalse);
      expect(remembers, ['A']);
      expect(File('$bracketJson.tmp').existsSync(), isFalse);
    });

    test('save with no set selected throws', () async {
      await c.load();
      expect(c.save, throwsStateError);
      expect(File(bracketJson).existsSync(), isFalse);
    });

    test('saveAsNew validates and selects', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      c.setValue('w', 9);
      expect(() => c.saveAsNew('A'), throwsArgumentError);
      expect(() => c.saveAsNew('  '), throwsArgumentError);
      expect(remembers, isEmpty);
      c.saveAsNew(' Wide ');
      expect(c.setNames, ['A', 'Wide']);
      expect(c.selectedSet, 'Wide');
      expect(c.isDirty, isFalse);
      expect(remembers, ['Wide']);
      expect(sets(), {
        'A': {'w': '1'},
        'Wide': {'w': '9', 'h': '4'},
      });
    });

    test('saveAsNew without a sidecar creates it', () async {
      await c.load();
      c.saveAsNew('First');
      expect(sets(), {
        'First': {'w': '1', 'h': '4'},
      });
      expect(c.selectedSet, 'First');
    });

    test(
      'rename keeps order and remembers; delete falls back to first',
      () async {
        writeSets({
          'A': {'w': '1'},
          'B': {'w': '2'},
          'C': {'w': '3'},
        });
        remembered = 'B';
        await c.load();
        expect(() => c.renameSet('A'), throwsArgumentError);
        expect(() => c.renameSet(' '), throwsArgumentError);
        c.renameSet(' Wide ');
        expect(c.setNames, ['A', 'Wide', 'C']);
        expect(sets().keys, ['A', 'Wide', 'C']);
        expect(c.selectedSet, 'Wide');
        expect(remembers, ['Wide']);

        c.setValue('w', 50);
        c.deleteSet();
        expect(sets().keys, ['A', 'C']);
        expect(c.setNames, ['A', 'C']);
        expect(c.selectedSet, 'A');
        expect(c.values['w'], 1);
        expect(c.isDirty, isFalse);
        expect(remembers, ['Wide', 'A']);

        c.deleteSet();
        c.deleteSet();
        expect(c.setNames, isEmpty);
        expect(c.selectedSet, isNull);
        expect(c.values, {'w': 1, 'h': 4});
        expect(remembers.last, isNull);
        expect(c.deleteSet, throwsStateError);
      },
    );

    test('selectSet loads values and remembers', () async {
      writeSets({
        'A': {'w': '1'},
        'B': {'w': '2', 'h': '8'},
      });
      await c.load();
      c.setValue('w', 30);
      c.selectSet('B');
      expect(c.selectedSet, 'B');
      expect(c.values, {'w': 2, 'h': 8});
      expect(c.isDirty, isFalse);
      expect(remembers, ['B']);
      expect(() => c.selectSet('nope'), throwsArgumentError);
    });

    test(
      'exportStl names <stem>-<set>.stl and saves first when dirty',
      () async {
        writeSets({
          'A': {'w': '1'},
          'Wide': {'w': '2'},
        });
        remembered = 'Wide';
        await c.load();
        c.setValue('w', 60);
        await c.exportStl();
        expect(sets()['Wide'], {'w': '60', 'h': '4'});
        expect(c.isDirty, isFalse);
        expect(fake.valueCalls.single.values, {'w': '60', 'h': '4'});
        final e = exports.single;
        expect(p.basename(e.file), 'bracket-Wide.stl');
        expect(e.dir, dir.path);
        expect(p.basename(p.dirname(p.dirname(e.file))), 'out');
        expect(
          p.dirname(p.dirname(p.dirname(e.file))),
          p.join(dir.path, 'gen'),
        );
      },
    );

    test('exportStl renders again when the last generate is stale', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      await c.generate();
      expect(fake.valueCalls.last.values['w'], '1');
      c.setValue('w', 2);
      await c.exportStl();
      expect(fake.valueCalls, hasLength(2));
      expect(fake.valueCalls.last.values['w'], '2');
      expect(exports, hasLength(1));
    });

    test('exportStl reuses an up-to-date generate', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      c.setValue('w', 2);
      await c.generate();
      await c.exportStl();
      expect(fake.valueCalls, hasLength(1));
      expect(sets()['A'], {'w': '2', 'h': '4'});
      expect(exports, hasLength(1));
    });

    void bumpBracket() => File(bracket)
      ..writeAsStringSync('$src// edited\n')
      ..setLastModifiedSync(DateTime.now().add(Duration(minutes: ++bump)));

    test('exportStl renders again after the scad changed', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      await c.generate();
      bumpBracket(); // same params, other geometry
      await c.ensureLoaded();
      await c.exportStl();
      expect(fake.valueCalls, hasLength(2));
      expect(exports, hasLength(1));
    });

    test('a render of a scad that changed meanwhile is not exported', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      final hold = Completer<void>();
      fake.valueHolds.add(hold);
      final f = c.generate();
      bumpBracket();
      hold.complete();
      await f;
      expect(c.status, CustomizeStatus.done); // still shown as a preview
      await c.exportStl();
      expect(fake.valueCalls, hasLength(2));
      expect(exports, hasLength(1));
    });

    test('exportStl exports nothing if another set is selected during the '
        'render', () async {
      writeSets({
        'A': {'w': '1'},
        'B': {'w': '2'},
      });
      await c.load();
      final hold = Completer<void>();
      fake.valueHolds.add(hold);
      final f = c.exportStl();
      expect(fake.valueCalls.single.values['w'], '1');
      c.selectSet('B');
      hold.complete();
      await f;
      expect(exports, isEmpty);
      expect(c.selectedSet, 'B');
    });

    test('exportStl exports nothing when the render fails', () async {
      writeSets({
        'A': {'w': '1'},
      });
      await c.load();
      fake.valueResult = ScadError('boom');
      await c.exportStl();
      expect(c.status, CustomizeStatus.failed);
      expect(exports, isEmpty);
    });

    test('exportStl with an unparsable sidecar exports <stem>.stl and writes '
        'nothing', () async {
      File(bracketJson).writeAsStringSync('{bad');
      await c.load();
      c.setValue('w', 5);
      await c.exportStl();
      expect(p.basename(exports.single.file), 'bracket.stl');
      expect(File(bracketJson).readAsStringSync(), '{bad');
      expect(c.sidecarError, isNotNull);
      expect(fake.valueCalls.single.values['w'], '5');
    });

    test('exportStl with no set throws StateError', () async {
      await c.load();
      await expectLater(c.exportStl(), throwsStateError);
      expect(exports, isEmpty);
      expect(fake.valueCalls, isEmpty);
    });

    test(
      'external change while dirty keeps edits, refreshes baseline',
      () async {
        writeSets({
          'A': {'w': '2'},
        });
        await c.ensureLoaded();
        c.setValue('w', 9);
        writeSets({
          'A': {'w': '3'},
          'N': {'w': '4'},
        });
        await c.ensureLoaded();
        expect(c.values['w'], 9);
        expect(c.isDirty, isTrue);
        expect(c.setNames, ['A', 'N']);
        c.resetToOriginal();
        expect(c.values['w'], 1);
        expect(c.isDirty, isTrue);
        c.setValue('w', 3);
        expect(c.isDirty, isFalse); // the baseline is the re-read set
        c.setValue('w', 8);
        c.selectSet('A');
        expect(c.values['w'], 3);
      },
    );

    test('external change without edits follows the set', () async {
      writeSets({
        'A': {'w': '2'},
      });
      await c.ensureLoaded();
      writeSets({
        'A': {'w': '3'},
      });
      await c.ensureLoaded();
      expect(c.values['w'], 3);
      expect(c.isDirty, isFalse);
    });

    test('external delete of the selected set while dirty keeps edits on the '
        'effective set', () async {
      writeSets({
        'A': {'w': '3'},
        'B': {'w': '2'},
      });
      remembered = 'B';
      await c.ensureLoaded();
      expect(c.selectedSet, 'B');
      c.setValue('w', 9);
      writeSets({
        'A': {'w': '3'},
      });
      await c.ensureLoaded();
      expect(c.selectedSet, 'A');
      expect(c.setNames, ['A']);
      expect(c.values['w'], 9);
      expect(c.isDirty, isTrue);
      c.save();
      expect(sets(), {
        'A': {'w': '9', 'h': '4'},
      });
    });

    test(
      'missing param in a set compares against the declared default',
      () async {
        writeSets({
          'A': {'w': '1'},
        });
        await c.load();
        expect(c.values['h'], 4);
        expect(c.isDirty, isFalse);
        c.setValue('h', 5);
        expect(c.isDirty, isTrue);
        c.setValue('h', 4.0);
        expect(c.isDirty, isFalse); // compared encoded
      },
    );
  });
}
