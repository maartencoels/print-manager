import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';

import '../fixtures/fakes.dart';

void main() {
  late AppState state;
  late IndexDb db;
  late Directory tmp;
  const ordered = ['/r/a.stl', '/r/note.txt', '/r/b.3mf', '/r/c.stl'];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('viewer_state_test');
    db = IndexDb.memory(root: '/r');
    db.upsert(rec('/r/Cat', FileKind.folder));
    db.upsert(rec('/r/a.stl', FileKind.stl));
    db.upsert(rec('/r/note.txt', FileKind.text));
    db.upsert(rec('/r/b.3mf', FileKind.threeMf));
    db.upsert(rec('/r/c.stl', FileKind.stl));
    final indexer = FakeIndexer();
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
    );
    await state.chooseRoot('/r');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('closed by default', () {
    expect(state.viewerOpen, isFalse);
    expect(state.viewerPath, isNull);
    expect(state.viewerList, isEmpty);
  });

  test('open keeps only models and selects the path', () {
    state.openViewer('/r/b.3mf', ordered);
    expect(state.viewerOpen, isTrue);
    expect(state.viewerPath, '/r/b.3mf');
    expect(state.viewerList, ['/r/a.stl', '/r/b.3mf', '/r/c.stl']);
    expect(state.viewerIndex, 1);
    expect(state.selection, {'/r/b.3mf'});
  });

  test('step clamps at both ends and selection follows', () {
    state.openViewer('/r/b.3mf', ordered);
    state.viewerStep(1);
    expect(state.viewerPath, '/r/c.stl');
    expect(state.selection, {'/r/c.stl'});
    state.viewerStep(1);
    expect(state.viewerPath, '/r/c.stl');
    state.viewerStep(-5);
    expect(state.viewerPath, '/r/a.stl');
    expect(state.viewerIndex, 0);
    expect(state.selection, {'/r/a.stl'});
  });

  test('close keeps the selection on the shown model', () {
    state.openViewer('/r/a.stl', ordered);
    state.closeViewer();
    expect(state.viewerOpen, isFalse);
    expect(state.viewerList, isEmpty);
    expect(state.selection, {'/r/a.stl'});
  });

  test('openFolder closes the viewer', () {
    state.openViewer('/r/a.stl', ordered);
    state.openFolder('/r/Cat');
    expect(state.viewerOpen, isFalse);
  });

  test('a vanished model closes the viewer and clears the selection', () async {
    state.openViewer('/r/a.stl', ordered);
    db.deleteTree('/r/a.stl');
    await state.refreshAll();
    expect(state.viewerOpen, isFalse);
    expect(state.selection, isEmpty);
  });

  test('a vanished neighbour is dropped from the list', () async {
    state.openViewer('/r/b.3mf', ordered);
    db.deleteTree('/r/a.stl');
    await state.refreshAll();
    expect(state.viewerList, ['/r/b.3mf', '/r/c.stl']);
    expect(state.viewerPath, '/r/b.3mf');
    expect(state.viewerIndex, 0);
  });

  test('the list is a snapshot: changing the query does not alter it', () {
    state.openViewer('/r/b.3mf', ordered);
    state.setQuery('c');
    expect(state.viewerList, ['/r/a.stl', '/r/b.3mf', '/r/c.stl']);
    expect(state.viewerPath, '/r/b.3mf');
  });

  test('changing the query keeps the shown model selected', () {
    state.openViewer('/r/b.3mf', ordered);
    state.setQuery('c');
    expect(state.selection, {'/r/b.3mf'});
    state.closeViewer();
    expect(state.selection, {'/r/b.3mf'});
  });

  test('a refresh while open keeps the shown model selected', () async {
    state.openViewer('/r/b.3mf', ordered);
    state.clearSelection();
    await state.refreshAll();
    expect(state.selection, {'/r/b.3mf'});
  });
}
