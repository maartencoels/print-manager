import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/folder_info.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:sqlite3/sqlite3.dart';

EntryRecord rec(
  String path,
  FileKind kind, {
  String text = '',
  int size = 1,
  int mtimeMs = 2,
  String? thumb,
}) {
  final i = path.lastIndexOf('/');
  return EntryRecord(
    path: path,
    parent: i <= 0 ? '/' : path.substring(0, i),
    name: path.substring(i + 1),
    kind: kind,
    size: size,
    mtimeMs: mtimeMs,
    text: text,
    thumbPath: thumb,
  );
}

void main() {
  late IndexDb db;
  setUp(() => db = IndexDb.memory(root: '/r'));
  tearDown(() => db.close());

  test('FTS5 is available', () {
    final raw = sqlite3.openInMemory();
    raw.execute(
      "CREATE VIRTUAL TABLE t USING fts5(a, tokenize='unicode61 remove_diacritics 2')",
    );
    raw.execute("INSERT INTO t(a) VALUES ('hello')");
    expect(raw.select("SELECT * FROM t WHERE t MATCH 'hel*'").length, 1);
    raw.close();
  });

  test('upsert/get round-trip with odd characters', () {
    for (final path in [
      '/r/20° +x & y/a.stl',
      '/r/trailing /b.stl',
      '/r/100%_done/c.stl',
    ]) {
      final e = rec(path, FileKind.stl, size: 5, mtimeMs: 7, thumb: '/t/x.png');
      db.upsert(e);
      final g = db.get(path)!;
      expect(g.path, path);
      expect(g.parent, e.parent);
      expect(g.name, e.name);
      expect(g.kind, FileKind.stl);
      expect(g.size, 5);
      expect(g.mtimeMs, 7);
      expect(g.thumbPath, '/t/x.png');
    }
    expect(db.get('/r/nope'), isNull);
    expect(db.fingerprints()['/r/trailing /b.stl'], (5, 7));
  });

  test('children are direct only; descendants filter by kind', () {
    db.upsert(rec('/r/a', FileKind.folder));
    db.upsert(rec('/r/a/x.stl', FileKind.stl));
    db.upsert(rec('/r/a/n.txt', FileKind.text));
    db.upsert(rec('/r/a/b', FileKind.folder));
    db.upsert(rec('/r/a/b/y.stl', FileKind.stl));
    db.upsert(rec('/r/ab.stl', FileKind.stl));
    expect(db.children('/r/a').map((e) => e.path).toSet(), {
      '/r/a/x.stl',
      '/r/a/n.txt',
      '/r/a/b',
    });
    expect(
      db.descendants('/r/a', kinds: {FileKind.stl}).map((e) => e.path).toSet(),
      {'/r/a/x.stl', '/r/a/b/y.stl'},
    );
    expect(db.descendants('/r/a').length, 4);
  });

  test('deleteTree removes subtree only, with odd names', () {
    db.upsert(rec('/r/a', FileKind.folder));
    db.upsert(rec('/r/a/b/c.stl', FileKind.stl));
    db.upsert(rec('/r/ab.stl', FileKind.stl));
    db.upsert(rec('/r/50%', FileKind.folder));
    db.upsert(rec('/r/50%/k.stl', FileKind.stl));
    db.upsert(rec('/r/500/k.stl', FileKind.stl));
    db.deleteTree('/r/a');
    db.deleteTree('/r/50%');
    expect(db.get('/r/a'), isNull);
    expect(db.get('/r/a/b/c.stl'), isNull);
    expect(db.get('/r/ab.stl'), isNotNull);
    expect(db.get('/r/50%/k.stl'), isNull);
    expect(db.get('/r/500/k.stl'), isNotNull);
    expect(db.search('c'), isEmpty);
  });

  test('scad_sets round trip, null clears, deleteTree removes subtree', () {
    db.setScadSet('/r/a.scad', 'Wide');
    expect(db.scadSet('/r/a.scad'), 'Wide');
    db.setScadSet('/r/a.scad', null);
    expect(db.scadSet('/r/a.scad'), isNull);
    db.setScadSet('/r/d/x.scad', 'A');
    db.deleteTree('/r/d');
    expect(db.scadSet('/r/d/x.scad'), isNull);
  });

  test('search by name', () {
    db.upsert(rec('/r/Benchy & Bed Leveling/3DBenchy.stl', FileKind.stl));
    final hits = db.search('benchy');
    expect(hits.single.path, '/r/Benchy & Bed Leveling/3DBenchy.stl');
  });

  test('search by text groups under project', () {
    db.upsert(rec('/r/Ender 3 mods/43371439', FileKind.folder));
    db.upsert(
      rec(
        '/r/Ender 3 mods/43371439/README.txt',
        FileKind.text,
        text: 'a filament holder for spools',
      ),
    );
    db.upsert(rec('/r/Ender 3 mods/43371439/a.stl', FileKind.stl));
    db.setRoles({
      '/r/Ender 3 mods': FolderRole.category,
      '/r/Ender 3 mods/43371439': FolderRole.project,
    });
    final hits = db.search('filament holder');
    expect(hits.length, 1);
    expect(hits.single.path, '/r/Ender 3 mods/43371439');
    expect(hits.single.matchedPaths, ['/r/Ender 3 mods/43371439/README.txt']);
  });

  test('upsert after setRoles fills project; setRoles recomputes', () {
    db.setRoles({'/r/p': FolderRole.project});
    db.upsert(rec('/r/p/notes.txt', FileKind.text, text: 'zebra'));
    expect(db.search('zebra').single.path, '/r/p');
    expect(db.roleOf('/r/p'), FolderRole.project);
    expect(db.roleOf('/r/other'), FolderRole.plain);
    db.setRoles({});
    expect(db.search('zebra').single.path, '/r/p/notes.txt');
  });

  test('search by folder name matches files below', () {
    db.upsert(rec('/r/zwembad', FileKind.folder));
    db.upsert(rec('/r/zwembad/x.stl', FileKind.stl));
    final hits = db.search('zwembad');
    expect(hits.map((h) => h.path).toSet(), {'/r/zwembad', '/r/zwembad/x.stl'});
  });

  test('root ancestors do not match', () {
    final d = IndexDb.memory(root: '/Users/me/Documents/r');
    addTearDown(d.close);
    d.upsert(rec('/Users/me/Documents/r/a.stl', FileKind.stl));
    expect(d.search('documents'), isEmpty);
    expect(d.search('a'), isNotEmpty);
  });

  test('diacritics and prefix', () {
    db.upsert(
      rec(
        '/r/Articulated Tree/k.txt',
        FileKind.text,
        text: 'kerstboom décoration',
      ),
    );
    expect(db.search('decoration'), isNotEmpty);
    expect(db.search('artic'), isNotEmpty);
  });

  test('re-upsert does not duplicate FTS rows', () {
    db.upsert(rec('/r/q.txt', FileKind.text, text: 'one'));
    db.upsert(rec('/r/q.txt', FileKind.text, text: 'two'));
    expect(db.search('one'), isEmpty);
    expect(db.search('two').single.matchedPaths, ['/r/q.txt']);
  });

  test('FTS syntax in input does not throw; empty input returns []', () {
    db.upsert(rec('/r/a.stl', FileKind.stl));
    for (final q in ['"', 'a*', '-a', '(', 'a"b', 'AND', 'NEAR(', '  ', '*-']) {
      expect(() => db.search(q), returnsNormally, reason: q);
    }
    expect(db.search('*-"'), isEmpty);
  });

  test('ranking orders groups and respects limit', () {
    db.upsert(rec('/r/one.txt', FileKind.text, text: 'cat'));
    db.upsert(rec('/r/two.txt', FileKind.text, text: 'cat cat cat dog'));
    expect(db.search('cat').length, 2);
    expect(db.search('cat', limit: 1).length, 1);
  });

  group('folder info', () {
    const info = FolderInfo(mosaic: ['t1', 't2'], newestMs: 7, projectCount: 2);

    test('folder info round-trips', () {
      db.putFolderInfos({'/r/a': info}, []);
      expect(db.folderInfo('/r/a'), info);
      expect(db.folderInfos().length, 1);
    });

    test('putFolderInfos removes', () {
      db.putFolderInfos({'/r/a': info}, []);
      db.putFolderInfos({}, ['/r/a']);
      expect(db.folderInfo('/r/a'), isNull);
    });

    test('deleteTree drops folder info below', () {
      db.putFolderInfos({'/r/a': info, '/r/a/b': info, '/r/ab': info}, []);
      db.deleteTree('/r/a');
      expect(db.folderInfo('/r/a'), isNull);
      expect(db.folderInfo('/r/a/b'), isNull);
      expect(db.folderInfo('/r/ab'), info);
    });

    test('reopening keeps folder info', () {
      final dir = Directory.systemTemp.createTempSync('index_db_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = '${dir.path}/index.db';
      final first = IndexDb.open(file);
      first.putFolderInfos({'/r/a': info}, []);
      first.close();
      final second = IndexDb.open(file);
      addTearDown(second.close);
      expect(second.folderInfo('/r/a'), info);
    });
  });
}
