import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/ui/browser_screen.dart';

class FakeIndexer implements Indexer {
  final calls = <String>[];
  final _c = Stream<void>.empty();
  @override
  Future<ScanStats> scan() async {
    calls.add('scan');
    return const ScanStats();
  }

  @override
  Future<ScanStats> refreshFolder(String folder) async {
    calls.add('refresh:$folder');
    return const ScanStats();
  }

  @override
  Stream<void> get changes => _c;
  @override
  void setOverrides(Map<String, bool> o) => calls.add('overrides:$o');
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

EntryRecord rec(String path, FileKind kind, {String? thumb}) {
  final i = path.lastIndexOf('/');
  return EntryRecord(
    path: path,
    parent: path.substring(0, i),
    name: path.substring(i + 1),
    kind: kind,
    size: 1,
    mtimeMs: 1,
    thumbPath: thumb,
  );
}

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
      openIndex: (root) => (db: db, indexer: indexer),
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
    expect(find.text('5 files'), findsOneWidget);
    final card = find.byKey(const ValueKey('card:/r/Cat/Proj'));
    expect(
      find.descendant(of: card, matching: find.byType(Image)),
      findsOneWidget,
    );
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
}
