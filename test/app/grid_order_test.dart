import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/library/project_detection.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('grid_order'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('grid lists folders, then projects, then files', () async {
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
      'Mid',
      'Zed',
      'Alpha',
      'Beta',
      'a.png',
      'b.stl',
    ]);
  });
}
