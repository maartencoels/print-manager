import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart';

void main() {
  late Directory tmp;
  late String log;
  late String scad;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('scad_renderer_test');
    log = '${tmp.path}/calls.log';
    scad = '${tmp.path}/m.scad';
    File(scad).writeAsStringSync('cube(1);');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A fake OpenSCAD: logs its args, finds the `-o` target, then runs [body].
  OpenScadRenderer fake(String body, {int maxDefaultJobs = 2}) {
    final exe = File('${tmp.path}/fake.sh')
      ..writeAsStringSync('''#!/bin/sh
echo "\$@" >> "$log"
out=""
prev=""
for a in "\$@"; do
  if [ "\$prev" = "-o" ]; then out="\$a"; fi
  prev="\$a"
done
$body
''');
    Process.runSync('chmod', ['+x', exe.path]);
    return OpenScadRenderer(
      executable: exe.path,
      cacheDir: '${tmp.path}/cache',
      maxDefaultJobs: maxDefaultJobs,
    );
  }

  const ok = 'head -c 200 /dev/zero > "\$out"';

  test('exit 0 with output is ScadOk', () async {
    final r = await fake(ok).renderDefault(scad);
    expect(r, isA<ScadOk>());
    expect(File((r as ScadOk).stlPath).lengthSync(), 200);
  });

  test('empty top level object is ScadEmpty', () async {
    final r = await fake(
      'echo "WARNING: Current top level object is empty." >&2; exit 1',
    ).renderDefault(scad);
    expect(r, isA<ScadEmpty>());
  });

  test('parser error is ScadError with the log', () async {
    final r = await fake('echo "ERROR: Parser error" >&2; exit 1')
        .renderDefault(scad);
    expect(r, isA<ScadError>());
    expect((r as ScadError).log, contains('ERROR: Parser error'));
  });

  test('timeout kills the process and leaves no output', () async {
    final r = await fake('echo partial > "\$out"; sleep 5')
        .renderDefault(scad, timeout: const Duration(milliseconds: 200));
    expect(r, isA<ScadError>());
    expect((r as ScadError).log, contains('Timed out'));
    final stls = Directory('${tmp.path}/cache')
        .listSync(recursive: true)
        .where((e) => e.path.endsWith('.stl'));
    expect(stls, isEmpty);
  });

  test('cancel during render is ScadCancelled', () async {
    final cancel = RenderCancel();
    final f = fake('echo partial > "\$out"; sleep 5')
        .renderValues(scad, {'w': '1'}, cancel: cancel);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    cancel.cancel();
    expect(await f, isA<ScadCancelled>());
    expect(cancel.isCancelled, isTrue);
  });

  test('second renderDefault with same inputs is a cache hit', () async {
    final r = fake(ok);
    final a = await r.renderDefault(scad);
    final b = await r.renderDefault(scad);
    expect((b as ScadOk).stlPath, (a as ScadOk).stlPath);
    expect(File(log).readAsLinesSync(), hasLength(1));
  });

  test('changed sidecar misses the cache', () async {
    final r = fake(ok);
    await r.renderDefault(scad);
    ParamSets()
      ..put('A', {'w': '2'})
      ..write(sidecarPathFor(scad));
    await r.renderDefault(scad);
    expect(File(log).readAsLinesSync(), hasLength(2));
  });

  test('maxDefaultJobs bounds concurrency', () async {
    final ev = '${tmp.path}/ev';
    final r = fake(
      'echo start >> "$ev"; sleep 0.5; echo end >> "$ev"; $ok',
      maxDefaultJobs: 2,
    );
    final files = <String>[];
    for (var i = 0; i < 3; i++) {
      final f = '${tmp.path}/m$i.scad';
      File(f).writeAsStringSync('cube($i);');
      files.add(f);
    }
    var peak = 0;
    final probe = Stream.periodic(const Duration(milliseconds: 20)).listen((_) {
      final f = File(ev);
      if (!f.existsSync()) return;
      final lines = f.readAsLinesSync();
      final running =
          lines.where((l) => l == 'start').length -
          lines.where((l) => l == 'end').length;
      if (running > peak) peak = running;
    });
    final results = await Future.wait(files.map(r.renderDefault));
    await probe.cancel();
    expect(results, everyElement(isA<ScadOk>()));
    expect(peak, 2);
  });

  test('null executable is unavailable', () async {
    final r = OpenScadRenderer(executable: null, cacheDir: '${tmp.path}/c');
    expect(r.available, isFalse);
    expect(await r.renderDefault(scad), isA<ScadUnavailable>());
    expect(await r.renderValues(scad, {}), isA<ScadUnavailable>());
  });

  void writeAB() => ParamSets()
    ..put('A', {'w': '1'})
    ..put('B', {'w': '2'})
    ..write(sidecarPathFor(scad));

  test('renderDefault passes -P with the effective set', () async {
    final r = fake(ok);
    writeAB();
    await r.renderDefault(scad, remembered: 'B');
    var line = File(log).readAsStringSync();
    expect(line, contains('-P B'));
    expect(line, contains('-p ${sidecarPathFor(scad)}'));
    File(log).deleteSync();
    await r.renderDefault(scad, remembered: 'gone');
    expect(File(log).readAsStringSync(), contains('-P A'));
  });

  test('renderDefault with no sets passes no -p', () async {
    await fake(ok).renderDefault(scad);
    expect(File(log).readAsStringSync(), isNot(contains('-p')));
    expect(File(log).readAsStringSync(), isNot(contains('-P')));
  });

  test('cache key follows the effective set', () async {
    final r = fake(ok);
    writeAB();
    await r.renderDefault(scad, remembered: 'A');
    await r.renderDefault(scad, remembered: 'B');
    expect(File(log).readAsLinesSync(), hasLength(2));
    await r.renderDefault(scad, remembered: 'A');
    expect(File(log).readAsLinesSync(), hasLength(2));
  });

  test('saving a non-effective set is a cache hit', () async {
    final r = fake(ok);
    writeAB();
    await r.renderDefault(scad, remembered: 'A');
    ParamSets()
      ..put('A', {'w': '1'})
      ..put('B', {'w': '99'})
      ..write(sidecarPathFor(scad));
    await r.renderDefault(scad, remembered: 'A');
    expect(File(log).readAsLinesSync(), hasLength(1));
  });

  test('unparsable sidecar renders with file values', () async {
    File(sidecarPathFor(scad)).writeAsStringSync('{ nope');
    final r = fake(ok);
    expect(await r.renderDefault(scad), isA<ScadOk>());
    expect(File(log).readAsStringSync(), isNot(contains('-P')));
    expect(r.sidecarStamp(scad), greaterThan(0));
  });

  test('renderValues passes a PrintManager set', () async {
    final r = fake(ok);
    expect(await r.renderValues(scad, {'w': '42'}), isA<ScadOk>());
    expect(File(log).readAsStringSync(), contains('-P PrintManager'));
  });

  test('same-key concurrent renderDefault spawns one process', () async {
    final r = fake('sleep 0.3; $ok');
    final res = await Future.wait([
      r.renderDefault(scad),
      r.renderDefault(scad),
    ]);
    expect(res, everyElement(isA<ScadOk>()));
    expect(File(log).readAsLinesSync(), hasLength(1));
    final names = Directory('${tmp.path}/cache/default')
        .listSync()
        .map((e) => e.path.split('/').last);
    expect(names.where((n) => n.contains('.tmp.')), isEmpty);
  });

  test('a truncated temp output is never returned as a hit', () async {
    final r = fake('head -c 200 /dev/zero > "\$out"; sleep 5');
    final res = await r.renderDefault(
      scad,
      timeout: const Duration(milliseconds: 200),
    );
    expect(res, isA<ScadError>());
    final ok2 = await fake(ok).renderDefault(scad);
    expect(ok2, isA<ScadOk>());
  });

  test('OPENSCADPATH is not passed to the child', () async {
    final exe = File('${tmp.path}/env.sh')
      ..writeAsStringSync(
        '#!/bin/sh\necho "OSP=[\$OPENSCADPATH]" >> "$log"\n'
        'out=""; prev=""\nfor a in "\$@"; do '
        'if [ "\$prev" = "-o" ]; then out="\$a"; fi; prev="\$a"; done\n'
        'head -c 200 /dev/zero > "\$out"\n',
      );
    Process.runSync('chmod', ['+x', exe.path]);
    final r = OpenScadRenderer(
      executable: exe.path,
      cacheDir: '${tmp.path}/cache',
      environment: {'OPENSCADPATH': '/somewhere', 'PATH': '/usr/bin:/bin'},
    );
    expect(await r.renderDefault(scad), isA<ScadOk>());
    expect(File(log).readAsStringSync(), contains('OSP=[]'));
  });

  test('sidecarStamp is 0 when missing', () {
    expect(fake(ok).sidecarStamp(scad), 0);
  });

  test('writing a set that is not effective still hits the default render '
      'cache', () async {
    final r = fake(ok);
    ParamSets()
      ..put('A', {'w': '1'})
      ..write(sidecarPathFor(scad));
    final a = await r.renderDefault(scad);
    ParamSets.read(sidecarPathFor(scad))!
      ..put('B', {'w': '5'})
      ..write(sidecarPathFor(scad));
    File(sidecarPathFor(scad))
        .setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    final b = await r.renderDefault(scad);
    expect((b as ScadOk).stlPath, (a as ScadOk).stlPath);
    expect(File(log).readAsLinesSync(), hasLength(1));
  });

  group('create prunes the cache', () {
    late String cache;
    File put(String rel, {int ageDays = 0}) {
      final f = File('$cache/$rel')
        ..createSync(recursive: true)
        ..writeAsStringSync('x');
      f.setLastModifiedSync(
        DateTime.now().subtract(Duration(days: ageDays, minutes: 1)),
      );
      return f;
    }

    setUp(() => cache = '${tmp.path}/cache');

    test('drops generated files, temp files and stale renders', () async {
      final gen = put('generated/1-0.stl');
      final out = put('generated/out/1-0/box.stl');
      final tmpStl = put('default/abc.3.tmp.stl');
      final stale = put('default/old.stl', ageDays: 31);
      final fresh = put('default/new.stl', ageDays: 29);
      await OpenScadRenderer.create(cacheDir: cache);
      expect(gen.existsSync(), isFalse);
      expect(out.existsSync(), isFalse);
      expect(Directory('$cache/generated').existsSync(), isFalse);
      expect(tmpStl.existsSync(), isFalse);
      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });

    test('a missing cache dir is fine', () async {
      final r = await OpenScadRenderer.create(cacheDir: cache);
      expect(r, isA<OpenScadRenderer>());
    });

    test('IO errors are ignored', () async {
      put('default/old.stl', ageDays: 31);
      Process.runSync('chmod', ['555', '$cache/default']);
      addTearDown(() => Process.runSync('chmod', ['755', '$cache/default']));
      final r = await OpenScadRenderer.create(cacheDir: cache);
      expect(r, isA<OpenScadRenderer>());
    });
  });
}
