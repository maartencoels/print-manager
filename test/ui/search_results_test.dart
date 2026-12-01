import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/ui/browser_screen.dart';

class _FakeIndexer implements Indexer {
  final _c = const Stream<void>.empty();
  @override
  Future<ScanStats> scan() async => const ScanStats();
  @override
  Future<ScanStats> refreshFolder(String folder) async => const ScanStats();
  @override
  Stream<void> get changes => _c;
  @override
  void setOverrides(Map<String, bool> o) {}
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

EntryRecord _rec(String path, FileKind kind, {String text = ''}) {
  final i = path.lastIndexOf('/');
  return EntryRecord(
    path: path,
    parent: path.substring(0, i),
    name: path.substring(i + 1),
    kind: kind,
    size: 1,
    mtimeMs: 1,
    text: text,
  );
}

void main() {
  late IndexDb db;
  late AppState state;
  late Directory tmp;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('search_test');
    db = IndexDb.memory(root: '/r');
    for (final r in [
      _rec('/r/Cat', FileKind.folder),
      _rec('/r/Cat/Proj', FileKind.folder),
      _rec('/r/Cat/Proj/m1.stl', FileKind.stl),
      _rec('/r/Cat/Proj/README.txt', FileKind.text, text: 'a phone holder'),
      _rec('/r/Other', FileKind.folder),
      _rec('/r/Other/holder_clip.stl', FileKind.stl),
      _rec('/r/loose.stl', FileKind.stl),
      _rec('/r/Big', FileKind.folder),
      for (var i = 1; i <= 5; i++)
        _rec('/r/Big/note$i.txt', FileKind.text, text: 'zebrafish $i'),
      _rec('/r/Other/Widgets', FileKind.folder),
      _rec('/r/Other/Widgets/w.stl', FileKind.stl),
    ]) {
      db.upsert(r);
    }
    db.setRoles({
      '/r/Cat': FolderRole.category,
      '/r/Cat/Proj': FolderRole.project,
      '/r/Other': FolderRole.plain,
      '/r/Big': FolderRole.project,
      '/r/Other/Widgets': FolderRole.plain,
    });
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: _FakeIndexer()),
    );
    await state.chooseRoot('/r');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpScreen(WidgetTester t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: BrowserScreen(state: state)));
    await t.pump();
  }

  Future<void> type(WidgetTester t, String s) async {
    await t.enterText(find.byType(TextField), s);
    await t.pump(const Duration(milliseconds: 200));
    await t.pump();
  }

  testWidgets('typing is debounced then replaces the grid with results', (
    t,
  ) async {
    await pumpScreen(t);
    expect(find.byKey(const ValueKey('card:/r/Cat')), findsOneWidget);
    await t.enterText(find.byType(TextField), 'holder');
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('card:/r/Cat')), findsOneWidget);
    await t.pump(const Duration(milliseconds: 100));
    await t.pump();
    expect(find.byKey(const ValueKey('card:/r/Cat')), findsNothing);
    expect(find.byKey(const ValueKey('result:/r/Cat/Proj')), findsOneWidget);
  });

  testWidgets('project hit shows matched-in lines; loose file shows folder', (
    t,
  ) async {
    await pumpScreen(t);
    await type(t, 'holder');
    expect(find.text('matched in README.txt'), findsOneWidget);
    expect(find.text('Proj'), findsOneWidget);
    // The loose file's row shows its folder path.
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('result:/r/Other/holder_clip.stl')),
        matching: find.text('Other'),
      ),
      findsOneWidget,
    );
    expect(find.text('holder_clip.stl'), findsOneWidget);
  });

  testWidgets('tapping a result selects it', (t) async {
    await pumpScreen(t);
    await type(t, 'holder');
    await t.tap(find.byKey(const ValueKey('result:/r/Other/holder_clip.stl')));
    await t.pump(kDoubleTapTimeout); // a model row also waits for a double tap
    expect(state.selectedPath, '/r/Other/holder_clip.stl');
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('details-slot')),
        matching: find.text('holder_clip.stl'),
      ),
      findsWidgets,
    );
  });

  testWidgets('double tap on a project opens it and clears the query', (
    t,
  ) async {
    await pumpScreen(t);
    await type(t, 'holder');
    final f = find.byKey(const ValueKey('result:/r/Cat/Proj'));
    await t.tap(f);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(f);
    await t.pump(const Duration(milliseconds: 400));
    expect(state.currentFolder, '/r/Cat/Proj');
    expect(state.query, '');
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
  });

  testWidgets('clearing the field restores the unchanged grid', (t) async {
    await pumpScreen(t);
    state.openFolder('/r/Other');
    state.setIncludeSubfolders(true);
    state.setFilter(GridFilter.all);
    await t.pump();
    await type(t, 'holder');
    await type(t, '');
    expect(
      find.byKey(const ValueKey('card:/r/Other/holder_clip.stl')),
      findsOneWidget,
    );
    expect(state.currentFolder, '/r/Other');
    expect(state.includeSubfolders, isTrue);
    expect(state.filter, GridFilter.all);
  });

  testWidgets('Esc clears the search', (t) async {
    await pumpScreen(t);
    state.openFolder('/r/Other');
    state.setIncludeSubfolders(true);
    state.setFilter(GridFilter.all);
    await t.pump();
    await type(t, 'holder');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(state.query, '');
    expect(
      find.byKey(const ValueKey('card:/r/Other/holder_clip.stl')),
      findsOneWidget,
    );
    expect(state.currentFolder, '/r/Other');
    expect(state.includeSubfolders, isTrue);
    expect(state.filter, GridFilter.all);
    expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '');
  });

  testWidgets('no hits shows No matches', (t) async {
    await pumpScreen(t);
    await type(t, 'zzzzqqq');
    expect(find.text('No matches'), findsOneWidget);
  });

  testWidgets('Cmd+F focuses the search field', (t) async {
    await pumpScreen(t);
    final tf = t.widget<TextField>(find.byType(TextField));
    expect(tf.focusNode!.hasFocus, isFalse);
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(tf.focusNode!.hasFocus, isTrue);
  });

  testWidgets('search results are cached per query', (t) async {
    await pumpScreen(t);
    await type(t, 'holder');
    expect(identical(state.searchResults, state.searchResults), isTrue);
  });

  testWidgets('shortcuts still work after focus left the field', (t) async {
    await pumpScreen(t);
    final tf = t.widget<TextField>(find.byType(TextField));
    await t.tap(find.byType(TextField));
    await t.pump();
    await type(t, 'holder');
    expect(tf.focusNode!.hasFocus, isTrue);
    // Click on empty area (details pane slot) -> field loses focus.
    await t.tapAt(const Offset(1000, 900));
    await t.pump();
    await t.pump();
    expect(tf.focusNode!.hasFocus, isFalse);
    // Esc still clears the active query.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    expect(state.query, '');
    // Cmd+F still focuses the field.
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(tf.focusNode!.hasFocus, isTrue);
  });

  testWidgets('project row shows +K more beyond three matched files', (
    t,
  ) async {
    await pumpScreen(t);
    await type(t, 'zebrafish');
    final row = find.byKey(const ValueKey('result:/r/Big'));
    expect(
      find.descendant(of: row, matching: find.textContaining('matched in')),
      findsNWidgets(3),
    );
    expect(
      find.descendant(of: row, matching: find.text('+2 more')),
      findsOneWidget,
    );
  });

  testWidgets('non-project folder hit shows the folder with its path', (
    t,
  ) async {
    await pumpScreen(t);
    await type(t, 'widgets');
    final row = find.byKey(const ValueKey('result:/r/Other/Widgets'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text('Widgets')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('Other/Widgets')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.textContaining('matched in')),
      findsNothing,
    );
  });
}
