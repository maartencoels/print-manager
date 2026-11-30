import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/organize/operation_queue.dart';
import 'package:print_browser/ui/browser_screen.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late Directory tree, support, trashDir;
  late String r;
  late IndexDb db;
  late FakeIndexer indexer;
  late AppState state;
  late OperationQueue queue;
  var booted = false;
  late List<String> pasteboard;
  late List<List<String>> written;

  void mirror(String folder) {
    final d = Directory(folder);
    if (!d.existsSync()) return;
    for (final e in d.listSync()) {
      db.upsert(rec(e.path, e is Directory ? FileKind.folder : FileKind.stl));
    }
  }

  Future<void> fakeTrash(List<String> paths) async {
    for (final path in paths) {
      final dest = p.join(trashDir.path, '${trashDir.listSync().length}');
      FileSystemEntity.isDirectorySync(path)
          ? Directory(path).renameSync(dest)
          : File(path).renameSync(dest);
    }
  }

  Future<void> boot(WidgetTester t) async {
    booted = true;
    await t.runAsync(() async {
      tree = await makeTree({
        'a.stl': 'a',
        'b.stl': 'b',
        'Sub/c.stl': 'c',
        'Other/Inner/d.stl': 'd',
      });
      support = await Directory.systemTemp.createTemp('pb_support');
      trashDir = await Directory.systemTemp.createTemp('pb_trash');
      r = tree.resolveSymbolicLinksSync();
      db = IndexDb.memory(root: r);
      indexer = FakeIndexer()..onRefresh = mirror;
      queue = OperationQueue();
      pasteboard = [];
      written = [];
      state = AppState(
        settings: Settings(),
        settingsFile: File('${support.path}/settings.json'),
        openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
        fileOpsFor: (root) => FileOperations(root: root, trash: fakeTrash),
        queue: queue,
        readPasteboard: () async => pasteboard,
        writePasteboard: (ps) async => written.add(ps),
      );
      await state.chooseRoot(r);
      mirror(r);
      mirror('$r/Sub');
      mirror('$r/Other');
      await pumpEventQueue();
    });
    state.openFolder(r);
    await t.binding.setSurfaceSize(const Size(1400, 900));
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(state: state, fileActions: FakeActions()),
      ),
    );
    await t.pump();
    await t.pump();
  }

  setUp(() => booted = false);

  tearDown(() async {
    if (!booted) return;
    state.dispose();
    queue.dispose();
    for (final d in [tree, support, trashDir]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  Future<void> drag(
    WidgetTester t,
    Finder from,
    Finder to, {
    bool drop = true,
    Duration hold = Duration.zero,
  }) async {
    final g = await t.startGesture(t.getCenter(from));
    await t.pump(const Duration(milliseconds: 600));
    final end = t.getCenter(to);
    await g.moveTo((t.getCenter(from) + end) / 2);
    await t.pump();
    await g.moveTo(end);
    await t.pump();
    if (hold > Duration.zero) await t.pump(hold);
    if (drop) {
      await g.up();
    } else {
      await g.cancel();
    }
    await t.pump();
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  Finder card(String rel) => find.byKey(ValueKey('card:$r/$rel'));
  Finder row(String rel) => find.byKey(ValueKey('tree:$r/$rel'));

  testWidgets('dropping a card on a folder card moves it', (t) async {
    await boot(t);
    await drag(t, card('a.stl'), card('Sub'));
    await settle(t);
    expect(File('$r/a.stl').existsSync(), isFalse);
    expect(File('$r/Sub/a.stl').existsSync(), isTrue);
  });

  testWidgets('holding Option at drop copies', (t) async {
    await boot(t);
    await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await drag(t, card('a.stl'), card('Sub'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(t);
    expect(File('$r/a.stl').existsSync(), isTrue);
    expect(File('$r/Sub/a.stl').existsSync(), isTrue);
  });

  testWidgets('dragging a selected card drags the whole selection', (t) async {
    await boot(t);
    state.selectAll(['$r/a.stl', '$r/b.stl']);
    await t.pump();
    await drag(t, card('a.stl'), card('Sub'));
    await settle(t);
    expect(File('$r/Sub/a.stl').existsSync(), isTrue);
    expect(File('$r/Sub/b.stl').existsSync(), isTrue);
  });

  testWidgets('dragging an unselected card drags only it', (t) async {
    await boot(t);
    state.select('$r/b.stl');
    await t.pump();
    await drag(t, card('a.stl'), card('Sub'));
    await settle(t);
    expect(File('$r/Sub/a.stl').existsSync(), isTrue);
    expect(File('$r/b.stl').existsSync(), isTrue);
  });

  testWidgets('a folder is not accepted by itself or its descendants', (
    t,
  ) async {
    await boot(t);
    final highlight = find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.color ==
              Theme.of(t.element(find.byType(Scaffold).first))
                  .colorScheme
                  .primaryContainer,
    );
    await drag(t, card('Other'), card('Other'), drop: false);
    final g = await t.startGesture(t.getCenter(card('Other')));
    await t.pump(const Duration(milliseconds: 600));
    await g.moveTo(t.getCenter(card('Other')) + const Offset(1, 1));
    await g.moveTo(t.getCenter(row('Other')));
    await t.pump();
    expect(highlight, findsNothing);
    await g.up();
    await settle(t);
    expect(Directory('$r/Other/Inner').existsSync(), isTrue);
    expect(Directory('$r/Other/Other').existsSync(), isFalse);
  });

  testWidgets('dropping onto the current parent does nothing', (t) async {
    await boot(t);
    state.openFolder('$r/Other');
    await t.pump();
    await t.pump();
    await drag(t, card('Other/Inner'), row('Other'));
    await settle(t);
    expect(Directory('$r/Other/Inner').existsSync(), isTrue);
    expect(queue.busy, isFalse);
  });

  testWidgets('a search result drops onto a tree row', (t) async {
    await boot(t);
    state.setQuery('a.stl');
    await t.pump();
    await t.pump();
    await drag(t, find.byKey(ValueKey('result:$r/a.stl')), row('Sub'));
    await settle(t);
    expect(File('$r/Sub/a.stl').existsSync(), isTrue);
  });

  testWidgets('a tree row drags only itself', (t) async {
    await boot(t);
    state.selectAll(['$r/a.stl', '$r/b.stl']);
    await t.pump();
    await drag(t, row('Sub'), row('Other'));
    await settle(t);
    expect(Directory('$r/Other/Sub').existsSync(), isTrue);
    expect(File('$r/a.stl').existsSync(), isTrue);
  });

  testWidgets('hovering a collapsed tree row for 1s expands it', (t) async {
    await boot(t);
    expect(row('Other/Inner'), findsNothing);
    await drag(t, card('a.stl'), row('Other'), drop: false);
    expect(row('Other/Inner'), findsNothing);
    final g = await t.startGesture(t.getCenter(card('a.stl')));
    await t.pump(const Duration(milliseconds: 600));
    await g.moveTo(t.getCenter(card('a.stl')) + const Offset(1, 1));
    await g.moveTo(t.getCenter(row('Other')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(row('Other/Inner'), findsOneWidget);
    await g.up();
    await t.pump();
  });

  testWidgets('leaving a tree row cancels the expand timer', (t) async {
    await boot(t);
    final g = await t.startGesture(t.getCenter(card('a.stl')));
    await t.pump(const Duration(milliseconds: 600));
    await g.moveTo(t.getCenter(card('a.stl')) + const Offset(1, 1));
    await g.moveTo(t.getCenter(row('Other')));
    await t.pump(const Duration(milliseconds: 500));
    await g.moveTo(t.getCenter(card('b.stl')));
    await t.pump(const Duration(seconds: 2));
    expect(row('Other/Inner'), findsNothing);
    await g.up();
    await t.pump();
  });
}
