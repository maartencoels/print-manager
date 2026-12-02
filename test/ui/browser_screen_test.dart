import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/cache.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/folder_info.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:flutter/services.dart';
import 'package:print_browser/ui/browser_screen.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late IndexDb db;
  late FakeIndexer indexer;
  late AppState state;
  late Directory tmp;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('browser_test');
    db = IndexDb.memory(root: '/r');
    indexer = FakeIndexer();
    for (final r in [
      rec('/r/Cat', FileKind.folder),
      rec('/r/Cat/Proj', FileKind.folder, thumb: '/nonexistent/thumb.png'),
      for (var i = 1; i <= 4; i++) rec('/r/Cat/Proj/m$i.stl', FileKind.stl),
      rec('/r/Cat/Proj/preview_featured.png', FileKind.image),
      rec('/r/Cat/Proj/files', FileKind.folder),
      rec('/r/Cat/Proj/files/part', FileKind.folder),
      rec('/r/Other', FileKind.folder),
      rec('/r/Other/deep.stl', FileKind.stl),
      rec('/r/loose.stl', FileKind.stl),
      rec('/r/pic.png', FileKind.image),
      rec('/r/.DS_Store', FileKind.other),
    ]) {
      db.upsert(r);
    }
    db.setRoles({
      '/r/Cat': FolderRole.category,
      '/r/Cat/Proj': FolderRole.project,
      '/r/Cat/Proj/files': FolderRole.plain,
      '/r/Cat/Proj/files/part': FolderRole.part,
      '/r/Other': FolderRole.plain,
    });
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
    );
    await state.chooseRoot('/r');
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  Future<void> pumpScreen(WidgetTester t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: BrowserScreen(state: state)));
    await t.pump();
  }

  testWidgets('dragging the tree divider resizes and persists', (t) async {
    await pumpScreen(t);
    await t.drag(
      find.byKey(const ValueKey('divider-tree')),
      const Offset(60, 0),
    );
    await t.pumpAndSettle();
    expect(t.getSize(find.byKey(const ValueKey('tree-slot'))).width, 300);
    expect(state.settings.treeWidth, 300);
  });

  testWidgets('widths clamp to minimums and to the window', (t) async {
    state.settings.treeWidth = 1200;
    state.settings.detailsWidth = 1200;
    await pumpScreen(t);
    final tree = t.getSize(find.byKey(const ValueKey('tree-slot'))).width;
    final details = t.getSize(find.byKey(const ValueKey('details-slot'))).width;
    expect(tree >= 160 && details >= 260, isTrue);
    expect(1600 - tree - details - 12, greaterThanOrEqualTo(300));
    await t.drag(
      find.byKey(const ValueKey('divider-tree')),
      const Offset(-1000, 0),
    );
    await t.pumpAndSettle();
    expect(t.getSize(find.byKey(const ValueKey('tree-slot'))).width, 160);
  });

  testWidgets('drag starts from the clamped width, not the saved one', (
    t,
  ) async {
    state.settings.treeWidth = 900;
    state.settings.detailsWidth = 600;
    await pumpScreen(t);
    final tree = find.byKey(const ValueKey('tree-slot'));
    // 1600 - 12 - 300 (middle) - 600 (details) = 688 < 900 saved, > 160 min.
    expect(t.getSize(tree).width, 688);
    expect(state.settings.treeWidth, 900); // layout alone does not rewrite
    await t.drag(
      find.byKey(const ValueKey('divider-tree')),
      const Offset(-100, 0),
    );
    await t.pumpAndSettle();
    expect(t.getSize(tree).width, 588);
    expect(state.settings.treeWidth, 588);
  });

  testWidgets('dragging the details divider right narrows details', (t) async {
    await pumpScreen(t);
    final details = find.byKey(const ValueKey('details-slot'));
    expect(t.getSize(details).width, 320);
    await t.drag(
      find.byKey(const ValueKey('divider-details')),
      const Offset(50, 0),
    );
    await t.pumpAndSettle();
    expect(t.getSize(details).width, 270);
    expect(state.settings.detailsWidth, 270);
  });

  testWidgets('toolbar in grid view opens the current folder', (t) async {
    final actions = FakeActions();
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(state: state, fileActions: actions),
      ),
    );
    await t.pump();
    expect(find.byKey(const ValueKey('action-open')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('action-open')));
    await t.pump();
    expect(actions.calls, ['open:/r']);
  });

  testWidgets('toolbar in search view acts on the selected result', (t) async {
    final actions = FakeActions();
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(state: state, fileActions: actions),
      ),
    );
    await t.pump();
    await t.enterText(find.byType(TextField), 'deep');
    await t.pump(const Duration(milliseconds: 200));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('result:/r/Other/deep.stl')));
    await t.pump();
    expect(find.byKey(const ValueKey('action-open')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('action-open')));
    await t.pump();
    expect(actions.calls, ['open:/r/Other/deep.stl']);
  });

  testWidgets('chooseRoot persists and scans', (t) async {
    expect(indexer.calls, ['scan']);
    expect(state.currentFolder, '/r');
    expect(
      (await t.runAsync(() => Settings.load(state.settingsFile)))!.rootPath,
      '/r',
    );
  });

  testWidgets('grid shows folders and loose files, not hidden', (t) async {
    await pumpScreen(t);
    expect(find.byKey(const ValueKey('card:/r/Cat')), findsOneWidget);
    expect(find.byKey(const ValueKey('card:/r/Other')), findsOneWidget);
    expect(find.byKey(const ValueKey('card:/r/loose.stl')), findsOneWidget);
    expect(find.byKey(const ValueKey('card:/r/pic.png')), findsOneWidget);
    expect(find.text('.DS_Store'), findsNothing);
  });

  testWidgets('sort menu changes the order', (t) async {
    await pumpScreen(t);
    double x(String path) =>
        t.getTopLeft(find.byKey(ValueKey('card:$path'))).dx;
    expect(x('/r/loose.stl') < x('/r/pic.png'), isTrue);
    await t.tap(find.byKey(const ValueKey('grid-sort')));
    await t.pumpAndSettle();
    await t.tap(find.text('Name Z→A'));
    await t.pumpAndSettle();
    expect(state.gridSort, GridSort.nameDesc);
    expect(x('/r/pic.png') < x('/r/loose.stl'), isTrue);
  });

  testWidgets('re-sorting scrolls to the selected card', (t) async {
    for (var i = 0; i < 60; i++) {
      db.upsert(rec('/r/f${i.toString().padLeft(2, '0')}.stl', FileKind.stl));
    }
    await state.refreshAll();
    await pumpScreen(t);
    const target = '/r/f59.stl';
    state.select(target);
    await t.pumpAndSettle();
    final scroll = t.state<ScrollableState>(
      find.descendant(
        of: find.byType(GridView),
        matching: find.byType(Scrollable),
      ),
    );
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('card:$target')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('grid-sort')));
    await t.pumpAndSettle();
    await t.tap(find.text('Name Z→A'));
    await t.pumpAndSettle();
    expect(state.isSelected(target), isTrue);
    final finder = find.byKey(const ValueKey('card:$target'));
    expect(finder, findsOneWidget);
    final r = t.getRect(finder);
    expect(r.top >= 0 && r.bottom <= 1000, isTrue);
  });

  testWidgets('include subfolders uses Models filter until All', (t) async {
    await pumpScreen(t);
    await t.tap(find.byType(Checkbox));
    await t.pump();
    expect(
      find.byKey(const ValueKey('card:/r/Other/deep.stl')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('card:/r/Cat/Proj/m1.stl')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('card:/r/pic.png')), findsNothing);
    await t.tap(find.widgetWithText(ChoiceChip, 'All'));
    await t.pump();
    expect(find.byKey(const ValueKey('card:/r/pic.png')), findsOneWidget);
  });

  testWidgets('project card shows thumbnail and file count', (t) async {
    await pumpScreen(t);
    state.openFolder('/r/Cat');
    await t.pump();
    final card = find.byKey(const ValueKey('card:/r/Cat/Proj'));
    expect(
      find.descendant(of: card, matching: find.text('5 files')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('face:project')),
      ),
      findsOneWidget,
    );
  });

  testWidgets('category card shows project count', (t) async {
    db.putFolderInfos({
      '/r/Cat': const FolderInfo(mosaic: [], newestMs: 1, projectCount: 1),
    }, []);
    await pumpScreen(t);
    final card = find.byKey(const ValueKey('card:/r/Cat'));
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('face:folder')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('1 project')),
      findsOneWidget,
    );
  });

  testWidgets('file card shows size and tag', (t) async {
    await pumpScreen(t);
    final card = find.byKey(const ValueKey('card:/r/loose.stl'));
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const ValueKey('face:file')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('STL')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: card, matching: find.text('1 B')),
      findsOneWidget,
    );
  });

  testWidgets('rename field shows on folder, project and file cards', (
    t,
  ) async {
    await pumpScreen(t);
    state.openFolder('/r/Cat');
    await t.pump();
    state.startRename('/r/Cat/Proj');
    await t.pump();
    expect(find.byKey(const ValueKey('rename:/r/Cat/Proj')), findsOneWidget);
    state.endRename();
    state.openFolder('/r');
    await t.pump();
    for (final path in ['/r/Other', '/r/loose.stl']) {
      state.startRename(path);
      await t.pump();
      expect(find.byKey(ValueKey('rename:$path')), findsOneWidget);
      state.endRename();
      await t.pump();
    }
  });

  testWidgets('tap selects, double-tap opens folder and refreshes', (t) async {
    await pumpScreen(t);
    final cat = find.byKey(const ValueKey('card:/r/Cat'));
    await t.tap(cat);
    await t.pump(const Duration(milliseconds: 500));
    expect(state.selectedPath, '/r/Cat');
    await t.tap(cat);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(cat);
    await t.pump(const Duration(milliseconds: 500));
    expect(state.currentFolder, '/r/Cat');
    expect(state.selectedPath, isNull);
    expect(indexer.calls, contains('refresh:/r/Cat'));
  });

  testWidgets('cmd-click toggles, shift-click ranges, empty space clears', (
    t,
  ) async {
    await pumpScreen(t);
    state.openFolder('/r/Cat/Proj');
    await t.pump();
    Finder card(String n) => find.byKey(ValueKey('card:/r/Cat/Proj/$n'));
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tap(card('m1.stl'));
    await t.tap(card('m3.stl'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump(const Duration(milliseconds: 500));
    expect(state.selection, {'/r/Cat/Proj/m1.stl', '/r/Cat/Proj/m3.stl'});
    expect(find.text('2 items selected'), findsOneWidget);
    for (final n in ['m1.stl', 'm3.stl']) {
      expect(_hasRing(card(n)), findsOneWidget);
    }
    expect(_hasRing(card('m2.stl')), findsNothing);

    await t.tap(card('m1.stl'));
    await t.pump(const Duration(milliseconds: 500));
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.tap(card('m3.stl'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump(const Duration(milliseconds: 500));
    expect(state.selection, {
      '/r/Cat/Proj/m1.stl',
      '/r/Cat/Proj/m2.stl',
      '/r/Cat/Proj/m3.stl',
    });
    expect(find.text('3 items selected'), findsOneWidget);

    await t.tapAt(t.getBottomRight(find.byType(GridView)) - const Offset(5, 5));
    await t.pump(const Duration(milliseconds: 500));
    expect(state.selection, isEmpty);
  });

  testWidgets('cmd-A selects everything visible', (t) async {
    await pumpScreen(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyA);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(state.selection, state.gridEntries.map((e) => e.path).toSet());
    expect(state.selection.length, greaterThan(1));
  });

  testWidgets('refresh button scans', (t) async {
    await pumpScreen(t);
    await t.tap(find.byTooltip('Refresh everything'));
    await t.pump();
    expect(indexer.calls.where((c) => c == 'scan').length, 2);
  });

  testWidgets('tree shows root folders, hides part folders', (t) async {
    await pumpScreen(t);
    expect(find.byKey(const ValueKey('tree:/r/Cat')), findsOneWidget);
    expect(find.byKey(const ValueKey('tree:/r/Other')), findsOneWidget);
    expect(state.treeChildren('/r/Cat/Proj').map((e) => e.name), ['files']);
    expect(state.treeChildren('/r/Cat/Proj/files'), isEmpty);
  });

  test('setProjectOverride persists and informs indexer', () async {
    await state.setProjectOverride('/r/Other', true);
    expect(indexer.calls.last, 'overrides:{/r/Other: true}');
    expect((await Settings.load(state.settingsFile)).projectOverrides, {
      '/r/Other': true,
    });
    await state.setProjectOverride('/r/Other', null);
    expect((await Settings.load(state.settingsFile)).projectOverrides, isEmpty);
  });

  testWidgets('scan failure is shown and dismissible', (t) async {
    await pumpScreen(t);
    indexer.scanError = StateError('boom');
    await t.tap(find.byTooltip('Refresh everything'));
    await t.pump();
    await t.pump();
    expect(find.textContaining('boom'), findsOneWidget);
    await t.tap(find.byTooltip('Dismiss'));
    await t.pump();
    expect(find.textContaining('boom'), findsNothing);
  });

  test(
    'failing openIndex does not throw and keeps the old root usable',
    () async {
      var calls = 0;
      final s = AppState(
        settings: Settings(),
        settingsFile: File('${tmp.path}/s2.json'),
        openIndex: (root, {previousRoot}) {
          calls++;
          if (root == '/bad') throw StateError('cannot open');
          return (db: IndexDb.memory(root: root), indexer: FakeIndexer());
        },
      );
      await s.chooseRoot('/ok');
      await s.chooseRoot('/bad');
      expect(s.lastError.toString(), contains('cannot open'));
      expect(s.root, '/ok');
      expect(s.settings.rootPath, '/ok');
      expect(s.gridEntries, isEmpty); // db still open and queryable
      expect(calls, greaterThanOrEqualTo(3)); // /ok, /bad, rollback to /ok
      await s.refreshAll();
      s.dispose();
    },
  );

  test('failing openIndex at startup is captured', () async {
    final s = AppState(
      settings: Settings(rootPath: '/bad'),
      settingsFile: File('${tmp.path}/s3.json'),
      openIndex: (root, {previousRoot}) => throw StateError('nope'),
    );
    await s.start();
    expect(s.root, isNull);
    expect(s.lastError.toString(), contains('nope'));
    await s.chooseRoot('/x');
    expect(s.root, isNull);
    s.dispose();
  });

  test('openIndex gets previousRoot', () async {
    final seen = <String?>[];
    final s = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/s4.json'),
      openIndex: (root, {previousRoot}) {
        seen.add(previousRoot);
        return (db: IndexDb.memory(root: root), indexer: FakeIndexer());
      },
    );
    await s.chooseRoot('/a');
    await s.chooseRoot('/b');
    expect(seen, [null, '/a']);
    s.dispose();
  });

  test('prepareCacheForRoot deletes index.db only when the root changed', () {
    final cache = Directory('${tmp.path}/cache')..createSync();
    for (final n in ['index.db', 'index.db-wal', 'index.db-shm']) {
      File('${cache.path}/$n').writeAsStringSync('x');
    }
    Directory('${cache.path}/thumbs').createSync();
    File('${cache.path}/thumbs/a.png').writeAsStringSync('x');
    expect(prepareCacheForRoot(cache, '/a', '/a'), isFalse);
    expect(File('${cache.path}/index.db').existsSync(), isTrue);
    expect(prepareCacheForRoot(cache, '/a', '/b'), isTrue);
    expect(cache.listSync().map((e) => e.path.split('/').last), ['thumbs']);
    expect(File('${cache.path}/thumbs/a.png').existsSync(), isTrue);
  });

  testWidgets('Change folder button picks another root', (t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/s6.json'),
      openIndex: (root, {previousRoot}) =>
          (db: IndexDb.memory(root: root), indexer: FakeIndexer()),
    );
    await t.runAsync(() => s.chooseRoot('/r'));
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(state: s, pickDirectory: () async => '/r2'),
      ),
    );
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.byTooltip('Change folder…'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pump();
    expect(s.root, '/r2');
    expect(s.settings.rootPath, '/r2');
    await t.pumpWidget(const SizedBox());
    s.dispose();
  });

  test(
    'changing root during a scan does not surface a closed-db error',
    () async {
      final a = await makeTree({
        for (var i = 0; i < 90; i++) 'p/m$i.stl': binaryStl(unitTetra),
      });
      final b = await makeTree({'q/x.stl': binaryStl(unitTetra)});
      final thumbs = Directory('${tmp.path}/thumbs');
      final s = AppState(
        settings: Settings(rootPath: a.path),
        settingsFile: File('${tmp.path}/s5.json'),
        openIndex: (root, {previousRoot}) {
          final d = IndexDb.memory(root: root);
          return (
            db: d,
            indexer: Indexer(
              root: root,
              db: d,
              thumbsDir: thumbs.path,
              pdfText: (_) async => '',
            ),
          );
        },
      );
      await s.start(); // scan of `a` runs in the background
      await s.chooseRoot(b.path);
      while (s.indexing) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(s.lastError, isNull);
      expect(s.root, b.path);
      s.dispose();
      await a.delete(recursive: true);
      await b.delete(recursive: true);
    },
  );
}

Finder _hasRing(Finder card) => find.descendant(
  of: card,
  matching: find.byKey(const ValueKey('selection-ring')),
);
