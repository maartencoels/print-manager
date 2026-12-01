import 'dart:io';

import 'package:flutter/gestures.dart';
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
    await t.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  /// Folder and model cards have a double-tap recognizer, which leaves a
  /// timer after a pointer down and holds a tap until the double-tap
  /// timeout; let both expire.
  Future<void> flushTapTimers(WidgetTester t) =>
      t.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));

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

  // A drop target is highlighted with primaryContainer: a tree row's
  // Container or a grid Card.
  Finder highlights(WidgetTester t) {
    final c = Theme.of(t.element(find.byType(Scaffold).first)).colorScheme;
    return find.byWidgetPredicate(
      (w) =>
          (w is Container && w.color == c.primaryContainer) ||
          (w is Card && w.color == c.primaryContainer),
    );
  }

  /// Starts a drag of [from] and hovers [to], leaving the pointer down.
  Future<TestGesture> hover(WidgetTester t, Finder from, Finder to) async {
    final start = t.getCenter(from);
    final g = await t.startGesture(start);
    await g.moveTo(start + const Offset(24, 0));
    await g.moveTo(t.getCenter(to));
    await t.pump();
    return g;
  }

  testWidgets('a valid hover highlights exactly the tree row or card', (
    t,
  ) async {
    await boot(t);
    expect(highlights(t), findsNothing);
    var g = await hover(t, card('a.stl'), row('Sub'));
    expect(highlights(t), findsOneWidget);
    expect(
      find.descendant(of: row('Sub'), matching: highlights(t)),
      findsOneWidget,
    );
    await g.cancel();
    await t.pump();
    expect(highlights(t), findsNothing);
    g = await hover(t, card('a.stl'), card('Sub'));
    expect(highlights(t), findsOneWidget);
    expect(
      find.descendant(of: card('Sub'), matching: highlights(t)),
      findsOneWidget,
    );
    await g.cancel();
    await flushTapTimers(t);
  });

  testWidgets('a folder hovering itself or its descendant is not highlighted', (
    t,
  ) async {
    await boot(t);
    var g = await hover(t, card('Other'), row('Other'));
    expect(highlights(t), findsNothing);
    await g.cancel();
    await t.pump();
    g = await hover(t, card('Other'), card('Other'));
    expect(highlights(t), findsNothing);
    await g.cancel();
    await t.pump();
    await t.tap(
      find.descendant(
        of: row('Other'),
        matching: find.byIcon(Icons.chevron_right),
      ),
    );
    await t.pump();
    expect(row('Other/Inner'), findsOneWidget);
    g = await hover(t, card('Other'), row('Other/Inner'));
    expect(highlights(t), findsNothing);
    await g.up();
    await settle(t);
    expect(Directory('$r/Other/Inner').existsSync(), isTrue);
    await flushTapTimers(t);
  });

  testWidgets('the current parent is not highlighted', (t) async {
    await boot(t);
    state.openFolder('$r/Other');
    await t.pump();
    await t.pump();
    final g = await hover(t, card('Other/Inner'), row('Other'));
    expect(highlights(t), findsNothing);
    await g.cancel();
    await t.pump();
    // Sanity: the same drag over a different folder does highlight.
    final g2 = await hover(t, card('Other/Inner'), row('Sub'));
    expect(highlights(t), findsOneWidget);
    await g2.cancel();
    await flushTapTimers(t);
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
    final g = await t.startGesture(t.getCenter(card('a.stl')));
    await g.moveTo(t.getCenter(card('a.stl')) + const Offset(24, 0));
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
    await g.moveTo(t.getCenter(card('a.stl')) + const Offset(24, 0));
    await g.moveTo(t.getCenter(row('Other')));
    await t.pump(const Duration(milliseconds: 500));
    await g.moveTo(t.getCenter(card('b.stl')));
    await t.pump(const Duration(seconds: 2));
    expect(row('Other/Inner'), findsNothing);
    await g.up();
    await t.pump();
  });

  group('mouse drag slop', () {
    Future<TestGesture> mouseDown(WidgetTester t, Finder f) =>
        t.startGesture(t.getCenter(f), kind: PointerDeviceKind.mouse);

    testWidgets('a 2 px wobble is a tap, not a drag', (t) async {
      await boot(t);
      final g = await mouseDown(t, card('a.stl'));
      await g.moveBy(const Offset(2, 0));
      await t.pump();
      await g.up();
      await t.pump();
      await flushTapTimers(t);
      expect(state.selection, {'$r/a.stl'});
      expect(File('$r/a.stl').existsSync(), isTrue);
    });

    testWidgets('a wobbly double-tap still opens a folder', (t) async {
      await boot(t);
      for (var i = 0; i < 2; i++) {
        final g = await mouseDown(t, card('Sub'));
        await g.moveBy(const Offset(2, 1));
        await g.up();
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(milliseconds: 400));
      expect(state.currentFolder, '$r/Sub');
    });

    testWidgets('moving past the slop starts a drag that can drop', (t) async {
      await boot(t);
      final start = t.getCenter(card('a.stl'));
      final g = await t.startGesture(start, kind: PointerDeviceKind.mouse);
      await g.moveBy(const Offset(3, 0));
      await t.pump();
      expect(find.text('a.stl'), findsOneWidget); // no feedback yet
      await g.moveBy(const Offset(3, 0));
      await t.pump();
      expect(find.text('a.stl'), findsNWidgets(2)); // feedback is up
      await g.moveTo(t.getCenter(card('Sub')));
      await t.pump();
      await g.up();
      await t.pump();
      await settle(t);
      await flushTapTimers(t);
      expect(File('$r/Sub/a.stl').existsSync(), isTrue);
    });
  });
}
