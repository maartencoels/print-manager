import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/folder_info.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/library/project_detection.dart';

import '../fixtures/fakes.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('grid_order'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('grid lists folders and projects together, then files', () async {
    final db = IndexDb.memory(root: '/r');
    for (final r in [
      rec('/r/b.stl', FileKind.stl),
      rec('/r/Zed', FileKind.folder),
      rec('/r/Alpha', FileKind.folder),
      rec('/r/Mid', FileKind.folder),
      rec('/r/Beta', FileKind.folder),
      rec('/r/a.png', FileKind.image),
    ]) {
      db.upsert(r);
    }
    db.setRoles({
      '/r/Zed': FolderRole.plain,
      '/r/Alpha': FolderRole.project,
      '/r/Mid': FolderRole.category,
      '/r/Beta': FolderRole.project,
    });
    final state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: FakeIndexer()),
    );
    await state.chooseRoot('/r');
    expect(state.gridEntries.map((e) => e.name), [
      'Alpha',
      'Beta',
      'Mid',
      'Zed',
      'a.png',
      'b.stl',
    ]);
  });

  Future<AppState> open(
    IndexDb db, {
    GridSort sort = GridSort.nameAsc,
    FakeIndexer? indexer,
  }) async {
    final state = AppState(
      settings: Settings()..gridSort = sort,
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) =>
          (db: db, indexer: indexer ?? FakeIndexer()),
    );
    await state.chooseRoot('/r');
    return state;
  }

  List<String> names(AppState s) => s.gridEntries.map((e) => e.name).toList();

  IndexDb mixed() {
    final db = IndexDb.memory(root: '/r');
    for (final r in [
      rec('/r/F1', FileKind.folder),
      rec('/r/F2', FileKind.folder),
      rec('/r/P1', FileKind.folder),
      rec('/r/P2', FileKind.folder),
      rec('/r/x.stl', FileKind.stl, mtimeMs: 1),
      rec('/r/y.stl', FileKind.stl, mtimeMs: 7),
    ]) {
      db.upsert(r);
    }
    db.setRoles({'/r/P1': FolderRole.project, '/r/P2': FolderRole.project});
    db.putFolderInfos({
      '/r/F1': const FolderInfo(newestMs: 5),
      '/r/F2': const FolderInfo(newestMs: 9),
      '/r/P1': const FolderInfo(newestMs: 2),
      '/r/P2': const FolderInfo(newestMs: 8),
    }, const []);
    return db;
  }

  test('name descending', () async {
    final db = IndexDb.memory(root: '/r');
    for (final n in ['a.stl', 'B.stl', 'c.stl']) {
      db.upsert(rec('/r/$n', FileKind.stl));
    }
    final s = await open(db, sort: GridSort.nameDesc);
    expect(names(s), ['c.stl', 'B.stl', 'a.stl']);
  });

  test('modified newest first per group', () async {
    final s = await open(mixed(), sort: GridSort.modifiedNewest);
    expect(names(s), ['F2', 'P2', 'F1', 'P1', 'y.stl', 'x.stl']);
  });

  test('modified oldest first per group', () async {
    final s = await open(mixed(), sort: GridSort.modifiedOldest);
    expect(names(s), ['P1', 'F1', 'P2', 'F2', 'x.stl', 'y.stl']);
  });

  test('folder without info uses its own mtime', () async {
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/A', FileKind.folder, mtimeMs: 3));
    db.upsert(rec('/r/B', FileKind.folder, mtimeMs: 4));
    db.putFolderInfos({'/r/A': const FolderInfo(newestMs: 3)}, const []);
    final s = await open(db, sort: GridSort.modifiedNewest);
    expect(names(s), ['B', 'A']);
  });

  test('ties fall back to name', () async {
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/b.stl', FileKind.stl, mtimeMs: 5));
    db.upsert(rec('/r/a.stl', FileKind.stl, mtimeMs: 5));
    final s = await open(db, sort: GridSort.modifiedNewest);
    expect(names(s), ['a.stl', 'b.stl']);
  });

  test('include subfolders uses the sort', () async {
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/Sub', FileKind.folder));
    db.upsert(rec('/r/a.stl', FileKind.stl, mtimeMs: 1));
    db.upsert(rec('/r/Sub/b.stl', FileKind.stl, mtimeMs: 9));
    db.upsert(rec('/r/Sub/c.stl', FileKind.stl, mtimeMs: 4));
    final s = await open(db, sort: GridSort.modifiedNewest);
    s.setIncludeSubfolders(true);
    expect(names(s), ['b.stl', 'c.stl', 'a.stl']);
  });

  test('changing sort keeps selection', () async {
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/a.stl', FileKind.stl));
    db.upsert(rec('/r/b.stl', FileKind.stl));
    final s = await open(db);
    s.select('/r/a.stl');
    expect(names(s), ['a.stl', 'b.stl']);
    await s.setGridSort(GridSort.nameDesc);
    expect(s.isSelected('/r/a.stl'), isTrue);
    expect(s.gridSort, GridSort.nameDesc);
    expect(names(s), ['b.stl', 'a.stl']);
    expect(
      File('${tmp.path}/settings.json').readAsStringSync(),
      contains('"gridSort":"nameDesc"'),
    );
  });

  test('re-sorts after an index change', () async {
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/a.stl', FileKind.stl, mtimeMs: 5));
    db.upsert(rec('/r/b.stl', FileKind.stl, mtimeMs: 3));
    final s = await open(db, sort: GridSort.modifiedNewest);
    expect(names(s), ['a.stl', 'b.stl']);
    db.upsert(rec('/r/b.stl', FileKind.stl, mtimeMs: 9));
    await s.refreshAll();
    expect(names(s), ['b.stl', 'a.stl']);
  });

  test('tree children stay A→Z whatever the grid sort', () async {
    final s = await open(mixed(), sort: GridSort.modifiedNewest);
    expect(s.treeChildren('/r').map((e) => e.name).toList(), [
      'F1',
      'F2',
      'P1',
      'P2',
    ]);
  });
}
