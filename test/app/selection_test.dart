import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';

import '../fixtures/fakes.dart';

void main() {
  late AppState state;
  late Directory tmp;
  const ordered = ['/r/a', '/r/b', '/r/c', '/r/d'];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('selection_test');
    final db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/Cat', FileKind.folder));
    final indexer = FakeIndexer();
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
    );
    await state.chooseRoot('/r');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('toggle adds and removes', () {
    state.toggleSelect('/r/a');
    state.toggleSelect('/r/b');
    expect(state.selection, {'/r/a', '/r/b'});
    expect(state.selectedPath, isNull);
    state.toggleSelect('/r/a');
    expect(state.selection, {'/r/b'});
    expect(state.selectedPath, '/r/b');
  });

  test('range forward and backward from the anchor', () {
    state.select('/r/b');
    state.selectRange('/r/d', ordered);
    expect(state.selection.toList(), ['/r/b', '/r/c', '/r/d']);
    state.select('/r/c');
    state.selectRange('/r/a', ordered);
    expect(state.selection, {'/r/a', '/r/b', '/r/c'});
  });

  test('range without anchor selects just the path', () {
    state.selectRange('/r/c', ordered);
    expect(state.selection, {'/r/c'});
    expect(state.selectedPath, '/r/c');
  });

  test('selectAll and clearSelection', () {
    state.selectAll(ordered);
    expect(state.selection.length, 4);
    state.clearSelection();
    expect(state.selection, isEmpty);
  });

  test('selection is unmodifiable', () {
    state.select('/r/a');
    expect(() => state.selection.add('/r/x'), throwsUnsupportedError);
  });

  test('openFolder and setQuery clear the selection', () {
    state.selectAll(ordered);
    state.openFolder('/r/Cat');
    expect(state.selection, isEmpty);
    state.selectAll(ordered);
    state.setQuery('x');
    expect(state.selection, isEmpty);
  });

  test('actionTargets falls back to the current folder', () {
    expect(state.actionTargets, ['/r']);
    state.toggleSelect('/r/a');
    state.toggleSelect('/r/b');
    expect(state.actionTargets, ['/r/a', '/r/b']);
  });

  test('filter and include-subfolders changes clear the selection', () {
    state.selectAll(ordered);
    state.setFilter(GridFilter.images);
    expect(state.selection, isEmpty);
    state.selectAll(ordered);
    state.setIncludeSubfolders(true);
    expect(state.selection, isEmpty);
  });

  test('index changes drop vanished paths and a dropped anchor', () async {
    state.toggleSelect('/r/Cat');
    state.toggleSelect('/r/gone'); // anchor is the vanished path
    await state.refreshAll();
    expect(state.selection, {'/r/Cat'});
    // Anchor was dropped, so a range falls back to a single selection.
    state.selectRange('/r/c', ordered);
    expect(state.selection, {'/r/c'});
  });
}
