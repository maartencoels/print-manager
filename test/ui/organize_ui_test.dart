import 'dart:async';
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
import 'package:print_browser/ui/organize/clash_dialog.dart';
import 'package:print_browser/ui/organize/operation_bar.dart';
import 'package:print_browser/ui/organize/rename_field.dart';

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
      tree = await makeTree({'a.stl': 'a', 'b.stl': 'b', 'Sub/c.stl': 'c'});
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
        writePasteboard: (ps) async {
          written.add(ps);
          pasteboard = ps;
        },
      );
      await state.chooseRoot(r);
      mirror(r);
      mirror('$r/Sub');
      await pumpEventQueue();
    });
    state.openFolder(r);
    await t.binding.setSurfaceSize(const Size(1400, 900));
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(
          state: state,
          fileActions: FakeActions(),
          previewBuilder: (uri, {onKey}) => Text('WEB $uri'),
        ),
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

  Future<void> chord(
    WidgetTester t,
    LogicalKeyboardKey key, {
    bool meta = false,
    bool alt = false,
    bool shift = false,
  }) async {
    if (meta) await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    if (shift) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyDownEvent(key);
    await t.sendKeyUpEvent(key);
    if (shift) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    if (meta) await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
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

  group('shortcuts', () {
    testWidgets('Cmd+C copies the selection to the pasteboard', (t) async {
      await boot(t);
      state.select('$r/a.stl');
      await t.pump();
      await t.runAsync(() => chord(t, LogicalKeyboardKey.keyC, meta: true));
      await settle(t);
      expect(written, [
        ['$r/a.stl'],
      ]);
    });

    testWidgets('Cmd+V pastes and Opt+Cmd+V moves', (t) async {
      await boot(t);
      late String out;
      await t.runAsync(() async {
        final o = await makeTree({'x.stl': 'x', 'y.stl': 'y'});
        out = o.resolveSymbolicLinksSync();
      });
      pasteboard = ['$out/x.stl'];
      await chord(t, LogicalKeyboardKey.keyV, meta: true);
      await settle(t);
      expect(File('$r/x.stl').existsSync(), isTrue);
      expect(File('$out/x.stl').existsSync(), isTrue);

      pasteboard = ['$r/Sub/c.stl'];
      await chord(t, LogicalKeyboardKey.keyV, meta: true, alt: true);
      await settle(t);
      expect(File('$r/c.stl').existsSync(), isTrue);
      expect(File('$r/Sub/c.stl').existsSync(), isFalse);
    });

    testWidgets('Cmd+Backspace trashes the selection', (t) async {
      await boot(t);
      state.select('$r/a.stl');
      await t.pump();
      await chord(t, LogicalKeyboardKey.backspace, meta: true);
      await settle(t);
      expect(File('$r/a.stl').existsSync(), isFalse);
      expect(trashDir.listSync(), hasLength(1));
    });

    testWidgets('Shift+Cmd+N creates a folder and opens rename', (t) async {
      await boot(t);
      await chord(t, LogicalKeyboardKey.keyN, meta: true, shift: true);
      await settle(t);
      await t.pump();
      expect(Directory('$r/untitled folder').existsSync(), isTrue);
      final field = find.byType(RenameField);
      expect(field, findsOneWidget);
      expect(
        t
            .widget<TextField>(
              find.descendant(of: field, matching: find.byType(TextField)),
            )
            .controller!
            .text,
        'untitled folder',
      );
    });

    testWidgets('Enter renames only a single selection', (t) async {
      await boot(t);
      state.selectAll(['$r/a.stl', '$r/b.stl']);
      await t.pump();
      await chord(t, LogicalKeyboardKey.enter);
      expect(find.byType(RenameField), findsNothing);
      state.select('$r/a.stl');
      await t.pump();
      await chord(t, LogicalKeyboardKey.enter);
      expect(find.byType(RenameField), findsOneWidget);
    });

    testWidgets('shortcuts are ignored while the search field has focus', (
      t,
    ) async {
      await boot(t);
      state.select('$r/a.stl');
      await t.tap(find.byType(TextField).first);
      await t.pump();
      await chord(t, LogicalKeyboardKey.enter);
      expect(find.byType(RenameField), findsNothing);
      await t.runAsync(
        () => chord(t, LogicalKeyboardKey.backspace, meta: true),
      );
      await settle(t);
      expect(File('$r/a.stl').existsSync(), isTrue);
    });

    Finder renameInput() => find.descendant(
      of: find.byType(RenameField),
      matching: find.byType(TextField),
    );

    Future<void> startRenaming(WidgetTester t) async {
      state.select('$r/a.stl');
      state.startRename('$r/a.stl');
      await t.pump();
      await t.pump();
      expect(renameInput(), findsOneWidget);
    }

    testWidgets('Enter in the rename field is left to the text field', (
      t,
    ) async {
      await boot(t);
      await startRenaming(t);
      expect(await t.sendKeyEvent(LogicalKeyboardKey.enter), isFalse);
      await t.pump();
      expect(find.byType(RenameField), findsOneWidget);
    });

    testWidgets('Cmd+V in the rename field pastes text, not files', (t) async {
      await boot(t);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'pasted'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      pasteboard = ['$r/Sub/c.stl'];
      await startRenaming(t);
      await chord(t, LogicalKeyboardKey.keyV, meta: true);
      await settle(t);
      expect(
        t.widget<TextField>(renameInput()).controller!.text,
        startsWith('pasted'),
      );
      expect(File('$r/c.stl').existsSync(), isFalse);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('Cmd+Backspace while renaming does not trash', (t) async {
      await boot(t);
      await startRenaming(t);
      await t.runAsync(
        () => chord(t, LogicalKeyboardKey.backspace, meta: true),
      );
      await settle(t);
      expect(File('$r/a.stl').existsSync(), isTrue);
      expect(trashDir.listSync(), isEmpty);
    });

    testWidgets('Cmd+A in the search field selects its text', (t) async {
      await boot(t);
      final search = find.byType(TextField).first;
      await t.tap(search);
      await t.pump();
      await t.enterText(search, 'hello');
      final c = t.widget<TextField>(search).controller!;
      c.selection = const TextSelection.collapsed(offset: 2);
      await t.pump();
      await chord(t, LogicalKeyboardKey.keyA, meta: true);
      expect(c.selection, const TextSelection(baseOffset: 0, extentOffset: 5));
      expect(state.selection, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('viewer', () {
    testWidgets('paste, move here and new folder keys do nothing', (t) async {
      await boot(t);
      late String out;
      await t.runAsync(() async {
        final o = await makeTree({'x.stl': 'x'});
        out = o.resolveSymbolicLinksSync();
      });
      state.openViewer('$r/a.stl', ['$r/a.stl', '$r/b.stl']);
      await t.pump();

      pasteboard = ['$out/x.stl'];
      await chord(t, LogicalKeyboardKey.keyV, meta: true);
      await settle(t);
      expect(File('$r/x.stl').existsSync(), isFalse);

      pasteboard = ['$r/Sub/c.stl'];
      await chord(t, LogicalKeyboardKey.keyV, meta: true, alt: true);
      await settle(t);
      expect(File('$r/Sub/c.stl').existsSync(), isTrue);

      await chord(t, LogicalKeyboardKey.keyN, meta: true, shift: true);
      await settle(t);
      expect(Directory('$r/untitled folder').existsSync(), isFalse);
      expect(state.viewerPath, '$r/a.stl');
      expect(state.selection, {'$r/a.stl'});
    });

    testWidgets('Cmd+V in the search field still pastes text', (t) async {
      await boot(t);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => {'text': 'pasted'},
          'Clipboard.hasStrings' => {'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      state.openViewer('$r/a.stl', ['$r/a.stl', '$r/b.stl']);
      await t.pump();
      final search = find.byType(TextField).first;
      await t.tap(search);
      await t.pump();
      await chord(t, LogicalKeyboardKey.keyV, meta: true);
      await settle(t);
      expect(t.widget<TextField>(search).controller!.text, 'pasted');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  });

  group('rename', () {
    testWidgets('selects the name without extension; Enter commits', (t) async {
      await boot(t);
      state.select('$r/a.stl');
      state.startRename('$r/a.stl');
      await t.pump();
      await t.pump();
      final tf = t.widget<TextField>(
        find.descendant(
          of: find.byType(RenameField),
          matching: find.byType(TextField),
        ),
      );
      expect(
        tf.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      await t.enterText(
        find.byType(RenameField).evaluate().isEmpty
            ? find.byType(TextField)
            : find.descendant(
                of: find.byType(RenameField),
                matching: find.byType(TextField),
              ),
        'z.stl',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      await t.pump();
      expect(File('$r/z.stl').existsSync(), isTrue);
      expect(File('$r/a.stl').existsSync(), isFalse);
      expect(state.renamingPath, isNull);
    });

    testWidgets('Esc cancels', (t) async {
      await boot(t);
      state.select('$r/a.stl');
      state.startRename('$r/a.stl');
      await t.pump();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(find.byType(RenameField), findsNothing);
      expect(File('$r/a.stl').existsSync(), isTrue);
    });

    testWidgets('invalid and clashing names show a message and stay open', (
      t,
    ) async {
      await boot(t);
      state.select('$r/a.stl');
      state.startRename('$r/a.stl');
      await t.pump();
      await t.pump();
      final input = find.descendant(
        of: find.byType(RenameField),
        matching: find.byType(TextField),
      );
      await t.enterText(input, 'x/y');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      expect(find.text('Name can’t contain “/”'), findsOneWidget);
      await t.enterText(input, 'b.stl');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await settle(t);
      await t.pump();
      expect(find.byType(RenameField), findsOneWidget);
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(state.lastError, isNull);
      expect(File('$r/a.stl').existsSync(), isTrue);
    });
  });

  group('clash dialog', () {
    Future<void> open(
      WidgetTester t,
      void Function(({ClashAction action, bool applyToAll})) done, {
      bool more = true,
    }) async {
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () async => done(
                await showClashDialog(c, 'a.stl', isFolder: false, more: more),
              ),
              child: const Text('go'),
            ),
          ),
        ),
      );
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
    }

    testWidgets('returns the tapped choice and apply-to-all', (t) async {
      ({ClashAction action, bool applyToAll})? got;
      await open(t, (v) => got = v);
      expect(
        find.text('An item named “a.stl” already exists in this location.'),
        findsOneWidget,
      );
      await t.tap(find.byKey(const ValueKey('clash-all')));
      await t.tap(find.byKey(const ValueKey('clash-replace')));
      await t.pumpAndSettle();
      expect(got, (action: ClashAction.replace, applyToAll: true));
    });

    testWidgets('no checkbox without more; Keep Both and Skip', (t) async {
      ({ClashAction action, bool applyToAll})? got;
      await open(t, (v) => got = v, more: false);
      expect(find.byKey(const ValueKey('clash-all')), findsNothing);
      await t.tap(find.byKey(const ValueKey('clash-keep')));
      await t.pumpAndSettle();
      expect(got, (action: ClashAction.keepBoth, applyToAll: false));
      await open(t, (v) => got = v, more: false);
      await t.tap(find.byKey(const ValueKey('clash-skip')));
      await t.pumpAndSettle();
      expect(got!.action, ClashAction.skip);
    });
  });

  group('operation bar', () {
    testWidgets('shows label, progress, waiting and Cancel when cancellable', (
      t,
    ) async {
      final q = OperationQueue();
      final st = AppState(
        settings: Settings(),
        settingsFile: File('/nonexistent/s.json'),
        openIndex: (root, {previousRoot}) => throw UnimplementedError(),
        queue: q,
      );
      addTearDown(() {
        st.dispose();
        q.dispose();
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: OperationBar(state: st)),
        ),
      );
      expect(find.byKey(const ValueKey('op-cancel')), findsNothing);

      late void Function(OpProgress) report;
      final gate = Completer<OpResult>();
      q.run('Copying', (c, onP) {
        report = onP;
        return gate.future;
      }, cancellable: true);
      q.run('Moving', (c, onP) async => OpResult());
      await t.pump();
      report(const OpProgress(3, 12, '/x/name.stl'));
      await t.pump();
      expect(find.text('Copying 3 of 12 — name.stl'), findsOneWidget);
      expect(find.text('+1 waiting'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('op-cancel')));
      // cancelCurrent flips the token of the running job.
      gate.complete(OpResult());
      await t.pump();
      await t.pump();
    });

    testWidgets('no Cancel for non-cancellable operations', (t) async {
      final q = OperationQueue();
      final st = AppState(
        settings: Settings(),
        settingsFile: File('/nonexistent/s.json'),
        openIndex: (root, {previousRoot}) => throw UnimplementedError(),
        queue: q,
      );
      addTearDown(() {
        st.dispose();
        q.dispose();
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: OperationBar(state: st)),
        ),
      );
      final gate = Completer<OpResult>();
      q.run('Moving to Trash', (c, onP) => gate.future);
      await t.pump();
      expect(find.text('Moving to Trash…'), findsOneWidget);
      expect(find.byKey(const ValueKey('op-cancel')), findsNothing);
      gate.complete(OpResult());
      await t.pump();
    });
  });

  group('toolbar', () {
    testWidgets(
      'paste follows pasteboard and search view; others follow selection',
      (t) async {
        await boot(t);
        bool enabled(String k) =>
            t.widget<IconButton>(find.byKey(ValueKey(k))).onPressed != null;
        expect(enabled('action-paste'), isFalse);
        expect(enabled('action-move-here'), isFalse);
        expect(enabled('action-new-folder'), isTrue);
        expect(enabled('action-rename'), isFalse);
        expect(enabled('action-trash'), isFalse);

        pasteboard = ['$r/a.stl'];
        await t.runAsync(state.refreshPasteboard);
        await t.pump();
        expect(enabled('action-paste'), isTrue);
        expect(enabled('action-move-here'), isTrue);

        state.select('$r/a.stl');
        await t.pump();
        expect(enabled('action-rename'), isTrue);
        expect(enabled('action-trash'), isTrue);
        state.selectAll(['$r/a.stl', '$r/b.stl']);
        await t.pump();
        expect(enabled('action-rename'), isFalse);
        expect(enabled('action-trash'), isTrue);

        state.setQuery('a');
        await t.pump();
        expect(enabled('action-paste'), isFalse);
        expect(enabled('action-move-here'), isFalse);
        expect(enabled('action-new-folder'), isFalse);
        expect(enabled('action-rename'), isFalse);
      },
    );

    testWidgets('Copy needs a selection and enables Paste', (t) async {
      await boot(t);
      bool enabled(String k) =>
          t.widget<IconButton>(find.byKey(ValueKey(k))).onPressed != null;
      expect(enabled('action-copy'), isFalse);
      state.select('$r/a.stl');
      await t.pump();
      expect(enabled('action-paste'), isFalse);
      await t.tap(find.byKey(const ValueKey('action-copy')));
      await settle(t);
      expect(written, [
        ['$r/a.stl'],
      ]);
      expect(enabled('action-paste'), isTrue);
    });

    testWidgets('Move here moves root items and copies outside ones', (
      t,
    ) async {
      await boot(t);
      expect(find.byTooltip('Move here'), findsOneWidget);
      late String out;
      await t.runAsync(() async {
        out = (await makeTree({'x.stl': 'x'})).resolveSymbolicLinksSync();
      });
      pasteboard = ['$r/Sub/c.stl', '$out/x.stl'];
      await t.runAsync(state.refreshPasteboard);
      await t.pump();
      await t.tap(find.byKey(const ValueKey('action-move-here')));
      await settle(t);
      expect(File('$r/c.stl').existsSync(), isTrue);
      expect(File('$r/Sub/c.stl').existsSync(), isFalse);
      expect(File('$r/x.stl').existsSync(), isTrue);
      expect(File('$out/x.stl').existsSync(), isTrue);
    });

    testWidgets('Cancel calls cancelCurrent via the screen bar', (t) async {
      await boot(t);
      late CancelToken token;
      final gate = Completer<OpResult>();
      queue.run('Copying', (c, onP) {
        token = c;
        return gate.future;
      }, cancellable: true);
      await settle(t);
      await t.tap(find.byKey(const ValueKey('op-cancel')));
      expect(token.cancelled, isTrue);
      gate.complete(OpResult());
      await t.pump();
      await t.pump();
    });
  });

  group('context menus', () {
    Future<void> rightClick(WidgetTester t, Finder f) async {
      await t.tap(f, buttons: kSecondaryButton, warnIfMissed: false);
      await t.pump();
      await t.pump();
    }

    List<String> menuLabels(WidgetTester t) => [
      for (final w in t.widgetList<PopupMenuItem<Object?>>(
        find.byWidgetPredicate((w) => w is PopupMenuItem),
      ))
        ((w.child! as Text).data!),
    ];

    bool menuEnabled(WidgetTester t, String label) => t
        .widget<PopupMenuItem<Object?>>(
          find.ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate((w) => w is PopupMenuItem),
          ),
        )
        .enabled;

    testWidgets('card menu lists the items in order', (t) async {
      await boot(t);
      await rightClick(t, find.byKey(ValueKey('card:$r/a.stl')));
      expect(menuLabels(t), [
        'Open',
        'Show in Finder',
        'Copy',
        'Rename',
        'Move to Trash',
      ]);
    });

    testWidgets('folder card menu adds Paste', (t) async {
      await boot(t);
      await rightClick(t, find.byKey(ValueKey('card:$r/Sub')));
      expect(menuLabels(t), [
        'Open',
        'Show in Finder',
        'Copy',
        'Paste',
        'Move here',
        'Rename',
        'Move to Trash',
      ]);
      expect(menuEnabled(t, 'Paste'), isFalse);
      expect(menuEnabled(t, 'Move here'), isFalse);
    });

    testWidgets('empty grid space offers Paste, Move here and New Folder', (
      t,
    ) async {
      await boot(t);
      final grid = find.byType(GridView);
      await t.tapAt(
        t.getRect(grid).bottomCenter - const Offset(0, 20),
        buttons: kSecondaryButton,
      );
      await t.pump();
      await t.pump();
      expect(menuLabels(t), ['Paste', 'Move here', 'New Folder']);
    });

    testWidgets('search result menu has no Paste, Move here or New Folder', (
      t,
    ) async {
      await boot(t);
      state.setQuery('a');
      await t.pump();
      await t.pump();
      await rightClick(t, find.byKey(ValueKey('result:$r/a.stl')));
      expect(menuLabels(t), [
        'Open',
        'Show in Finder',
        'Copy',
        'Rename',
        'Move to Trash',
      ]);
    });

    testWidgets('right-click selection rules', (t) async {
      await boot(t);
      state.selectAll(['$r/a.stl', '$r/b.stl']);
      await t.pump();
      await rightClick(t, find.byKey(ValueKey('card:$r/a.stl')));
      expect(state.selection, {'$r/a.stl', '$r/b.stl'});
      expect(menuLabels(t), isNot(contains('Rename')));
      await t.tapAt(const Offset(2, 2));
      await t.pump();
      await rightClick(t, find.byKey(ValueKey('card:$r/Sub')));
      expect(state.selection, {'$r/Sub'});
    });

    testWidgets('Move to Trash trashes the selection', (t) async {
      await boot(t);
      await rightClick(t, find.byKey(ValueKey('card:$r/a.stl')));
      await t.pumpAndSettle();
      await t.tap(find.text('Move to Trash'));
      await settle(t);
      expect(File('$r/a.stl').existsSync(), isFalse);
      expect(trashDir.listSync(), hasLength(1));
    });

    testWidgets('Paste on a folder card pastes into that folder', (t) async {
      await boot(t);
      late String out;
      await t.runAsync(() async {
        out = (await makeTree({'x.stl': 'x'})).resolveSymbolicLinksSync();
      });
      pasteboard = ['$out/x.stl'];
      await rightClick(t, find.byKey(ValueKey('card:$r/Sub')));
      expect(menuEnabled(t, 'Paste'), isTrue);
      await t.pumpAndSettle();
      await t.tap(find.text('Paste'));
      await settle(t);
      expect(File('$r/Sub/x.stl').existsSync(), isTrue);
    });

    testWidgets('Move here on a folder card moves into that folder', (t) async {
      await boot(t);
      pasteboard = ['$r/a.stl'];
      await rightClick(t, find.byKey(ValueKey('card:$r/Sub')));
      expect(menuEnabled(t, 'Move here'), isTrue);
      await t.pumpAndSettle();
      await t.tap(find.text('Move here'));
      await settle(t);
      expect(File('$r/Sub/a.stl').existsSync(), isTrue);
      expect(File('$r/a.stl').existsSync(), isFalse);
    });

    testWidgets('Move here on empty grid space moves into the open folder', (
      t,
    ) async {
      await boot(t);
      pasteboard = ['$r/Sub/c.stl'];
      final grid = find.byType(GridView);
      await t.tapAt(
        t.getRect(grid).bottomCenter - const Offset(0, 20),
        buttons: kSecondaryButton,
      );
      await t.pump();
      await t.pump();
      await t.pumpAndSettle();
      await t.tap(find.text('Move here'));
      await settle(t);
      expect(File('$r/c.stl').existsSync(), isTrue);
      expect(File('$r/Sub/c.stl').existsSync(), isFalse);
    });

    testWidgets('tree row Move here copies sources outside the root', (
      t,
    ) async {
      await boot(t);
      late String out;
      await t.runAsync(() async {
        out = (await makeTree({'x.stl': 'x'})).resolveSymbolicLinksSync();
      });
      pasteboard = ['$out/x.stl'];
      await rightClick(t, find.byKey(ValueKey('tree:$r/Sub')));
      await t.pumpAndSettle();
      await t.tap(find.text('Move here'));
      await settle(t);
      expect(File('$r/Sub/x.stl').existsSync(), isTrue);
      expect(File('$out/x.stl').existsSync(), isTrue);
    });

    testWidgets('tree row New Folder creates inside that folder', (t) async {
      await boot(t);
      await rightClick(t, find.byKey(ValueKey('tree:$r/Sub')));
      expect(menuLabels(t), [
        'Open',
        'Show in Finder',
        'Copy',
        'Paste',
        'Move here',
        'Rename',
        'New Folder',
        'Move to Trash',
      ]);
      await t.pumpAndSettle();
      await t.tap(find.text('New Folder'));
      await settle(t);
      expect(Directory('$r/Sub/untitled folder').existsSync(), isTrue);
      expect(state.renamingPath, isNull);
    });

    testWidgets('tree menu leaves the selection alone when dismissed', (
      t,
    ) async {
      await boot(t);
      state.selectAll(['$r/a.stl', '$r/b.stl']);
      await t.pump();
      await rightClick(t, find.byKey(ValueKey('tree:$r/Sub')));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(700, 600));
      await t.pumpAndSettle();
      expect(state.selection, {'$r/a.stl', '$r/b.stl'});
    });

    testWidgets('tree Move to Trash trashes only that folder', (t) async {
      await boot(t);
      state.selectAll(['$r/a.stl', '$r/b.stl']);
      await t.pump();
      await rightClick(t, find.byKey(ValueKey('tree:$r/Sub')));
      await t.pumpAndSettle();
      await t.tap(find.text('Move to Trash'));
      await settle(t);
      expect(Directory('$r/Sub').existsSync(), isFalse);
      expect(File('$r/a.stl').existsSync(), isTrue);
      expect(File('$r/b.stl').existsSync(), isTrue);
    });

    testWidgets('tree row Rename opens a dialog', (t) async {
      await boot(t);
      await rightClick(t, find.byKey(ValueKey('tree:$r/Sub')));
      await t.pumpAndSettle();
      await t.tap(find.text('Rename'));
      await t.pumpAndSettle();
      await t.enterText(
        find.byKey(const ValueKey('rename-dialog-field')),
        'Renamed',
      );
      await t.tap(find.widgetWithText(FilledButton, 'Rename'));
      await settle(t);
      expect(Directory('$r/Renamed').existsSync(), isTrue);
    });
  });
}
