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

  test(
    'save is atomic: no temp file left behind, content round-trips',
    () async {
      final f = File('${dir.path}/a/settings.json');
      await Settings(rootPath: '/old').save(f);
      await Settings(
        rootPath: '/new',
        projectOverrides: {'/new/p': true},
      ).save(f);
      expect(f.parent.listSync().map((e) => e.path.split('/').last), [
        'settings.json',
      ]);
      final s = await Settings.load(f);
      expect(s.rootPath, '/new');
      expect(s.projectOverrides, {'/new/p': true});
    },
  );

  test('gridSort round-trips', () async {
    final f = File('${dir.path}/s.json');
    await Settings(gridSort: GridSort.modifiedNewest).save(f);
    expect((await Settings.load(f)).gridSort, GridSort.modifiedNewest);
  });

  test('unknown gridSort falls back', () async {
    final f = File('${dir.path}/s.json')
      ..writeAsStringSync('{"gridSort":"bogus"}');
    expect((await Settings.load(f)).gridSort, GridSort.nameAsc);
  });

  test('missing gridSort defaults', () async {
    final f = File('${dir.path}/s.json')..writeAsStringSync('{}');
    expect((await Settings.load(f)).gridSort, GridSort.nameAsc);
  });

  group('rekeyOverrides', () {
    const o = {'/r/P': true, '/r/P/sub': false, '/r/PX': true, '/r/Q': false};

    test('exact and nested keys follow a move; unrelated keys stay', () {
      expect(rekeyOverrides(o, {'/r/P': '/r/D/P2'}, const []), {
        '/r/D/P2': true,
        '/r/D/P2/sub': false,
        '/r/PX': true,
        '/r/Q': false,
      });
    });

    test('trashed subtrees are dropped', () {
      expect(rekeyOverrides(o, const {}, ['/r/P']), {
        '/r/PX': true,
        '/r/Q': false,
      });
    });

    test(
      'a key trashed by Replace is dropped, the moved one takes its place',
      () {
        expect(rekeyOverrides(o, {'/r/P': '/r/Q'}, ['/r/Q']), {
          '/r/Q': true,
          '/r/Q/sub': false,
          '/r/PX': true,
        });
      },
    );
  });
}
