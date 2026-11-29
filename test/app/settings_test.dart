import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/settings.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('settings_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('round-trips root and overrides', () async {
    final f = File('${dir.path}/sub/settings.json');
    await Settings(
      rootPath: '/r',
      projectOverrides: {'/r/a': true, '/r/b': false},
    ).save(f);
    final s = await Settings.load(f);
    expect(s.rootPath, '/r');
    expect(s.projectOverrides, {'/r/a': true, '/r/b': false});
  });

  test('missing file gives defaults', () async {
    final s = await Settings.load(File('${dir.path}/nope.json'));
    expect(s.rootPath, isNull);
    expect(s.projectOverrides, isEmpty);
  });

  test('corrupt JSON gives defaults without throwing', () async {
    final f = File('${dir.path}/s.json')..writeAsStringSync('{not json');
    final s = await Settings.load(f);
    expect(s.rootPath, isNull);
    expect(s.projectOverrides, isEmpty);
    f.writeAsStringSync('[1,2]');
    expect((await Settings.load(f)).rootPath, isNull);
  });

  test('pane widths round-trip and default', () async {
    final f = File('${dir.path}/w.json');
    await (Settings()
          ..treeWidth = 200
          ..detailsWidth = 400)
        .save(f);
    final s = await Settings.load(f);
    expect(s.treeWidth, 200);
    expect(s.detailsWidth, 400);
    f.writeAsStringSync('{}');
    final d = await Settings.load(f);
    expect(d.treeWidth, 240);
    expect(d.detailsWidth, 320);
    f.writeAsStringSync('{"treeWidth":"x"}');
    expect((await Settings.load(f)).treeWidth, 240);
  });
}
