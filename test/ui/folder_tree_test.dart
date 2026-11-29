import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/ui/folder_tree.dart';

import '../fixtures/fakes.dart';

void main() {
  late IndexDb db;
  late AppState state;
  late Directory tmp;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tree_test');
    db = IndexDb.memory(root: '/r');
    for (final r in [
      rec('/r/Cat', FileKind.folder),
      rec('/r/Cat/Sub', FileKind.folder),
      rec('/r/Cat/Sub/Proj', FileKind.folder),
      rec('/r/Cat/Proj', FileKind.folder),
      rec('/r/Cat/Proj/files', FileKind.folder),
      rec('/r/Cat/Proj/files/part', FileKind.folder),
      rec('/r/Other', FileKind.folder),
      for (var i = 0; i < 60; i++)
        rec('/r/Z/F${i.toString().padLeft(2, '0')}', FileKind.folder),
      rec('/r/Z', FileKind.folder),
    ]) {
      db.upsert(r);
    }
    db.setRoles({
      '/r/Cat': FolderRole.category,
      '/r/Cat/Sub': FolderRole.category,
      '/r/Cat/Sub/Proj': FolderRole.project,
      '/r/Cat/Proj': FolderRole.project,
      '/r/Cat/Proj/files': FolderRole.plain,
      '/r/Cat/Proj/files/part': FolderRole.part,
      '/r/Other': FolderRole.plain,
      '/r/Z': FolderRole.category,
    });
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: FakeIndexer()),
    );
    await state.chooseRoot('/r');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpTree(WidgetTester t) async {
    t.view.physicalSize = const Size(300, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FolderTree(state: state)),
      ),
    );
    await t.pump();
  }

  Finder row(String path) => find.byKey(ValueKey('tree:$path'));

  Color? rowColor(WidgetTester t, String path) => t
      .widget<Container>(
        find.descendant(of: row(path), matching: find.byType(Container)).first,
      )
      .color;

  Color selectedColor(WidgetTester t) =>
      Theme.of(t.element(row('/r/Cat'))).colorScheme.secondaryContainer;

  testWidgets('opening a deep folder expands its ancestors', (t) async {
    await pumpTree(t);
    expect(row('/r/Cat/Sub/Proj'), findsNothing);
    state.openFolder('/r/Cat/Sub/Proj');
    await t.pump();
    expect(row('/r/Cat/Sub/Proj'), findsOneWidget);
    expect(rowColor(t, '/r/Cat/Sub/Proj'), selectedColor(t));
  });

  testWidgets('part folder highlights its project', (t) async {
    state.openFolder('/r/Cat/Proj/files/part');
    await pumpTree(t);
    expect(row('/r/Cat/Proj'), findsOneWidget);
    expect(rowColor(t, '/r/Cat/Proj'), selectedColor(t));
    expect(rowColor(t, '/r/Cat'), isNull);
    expect(row('/r/Cat/Proj/files/part'), findsNothing);
  });

  testWidgets('manual collapse sticks until next navigation', (t) async {
    await pumpTree(t);
    state.openFolder('/r/Cat/Sub/Proj');
    await t.pump();
    await t.tap(
      find.descendant(
        of: row('/r/Cat'),
        matching: find.byIcon(Icons.expand_more),
      ),
    );
    await t.pump();
    expect(row('/r/Cat/Sub'), findsNothing);
    state.selectedPath = '/r/Cat/Sub/Proj';
    state.notifyListeners();
    await t.pump();
    expect(row('/r/Cat/Sub'), findsNothing);
    state.openFolder('/r/Cat/Proj');
    await t.pump();
    expect(row('/r/Cat/Sub'), findsOneWidget);
  });

  testWidgets('selected row is scrolled into view', (t) async {
    await pumpTree(t);
    state.openFolder('/r/Z/F55');
    await t.pumpAndSettle();
    expect(row('/r/Z/F55'), findsOneWidget);
    final y = t.getCenter(row('/r/Z/F55')).dy;
    expect(y, inInclusiveRange(0, 400));
  });
}
