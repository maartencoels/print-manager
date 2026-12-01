import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/organize/operation_queue.dart';
import 'package:print_browser/ui/folder_tree.dart';

import '../fixtures/fixtures.dart';

/// The folder tree after organizer operations, with the real [Indexer]
/// (roles and caches as in the app, not the fake indexer of the other tests).
void main() {
  late Directory tree, thumbs, support;
  late String r;
  late AppState state;
  late OperationQueue queue;

  Future<void> setUpState(Map<String, Object> files) async {
    tree = await makeTree(files);
    thumbs = await Directory.systemTemp.createTemp('pb_thumbs');
    support = await Directory.systemTemp.createTemp('pb_support');
    r = tree.resolveSymbolicLinksSync();
    queue = OperationQueue();
    state = AppState(
      settings: Settings(),
      settingsFile: File('${support.path}/settings.json'),
      openIndex: (root, {previousRoot}) {
        final db = IndexDb.memory(root: root);
        return (
          db: db,
          indexer: Indexer(
            root: root,
            db: db,
            thumbsDir: '${thumbs.path}/t',
            pdfText: (_) async => '',
          ),
        );
      },
      fileOpsFor: (root) => FileOperations(
        root: root,
        trash: (paths) async {
          for (final x in paths) {
            FileSystemEntity.isDirectorySync(x)
                ? Directory(x).deleteSync(recursive: true)
                : File(x).deleteSync();
          }
        },
      ),
      queue: queue,
    );
    await state.chooseRoot(r);
    while (state.indexing) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  tearDown(() async {
    state.dispose();
    queue.dispose();
    for (final d in [tree, thumbs, support]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  List<String> kids(String folder) => [
    for (final e in state.treeChildren(folder)) e.name,
  ];

  final stl = binaryStl(unitTetra);

  testWidgets('New Folder in a leaf folder gives its row an expand arrow', (
    t,
  ) async {
    await t.runAsync(
      () => setUpState({'Cat/P/a.stl': stl, 'Empty/readme.txt': 'x'}),
    );
    t.view.physicalSize = const Size(300, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FolderTree(state: state)),
      ),
    );
    await t.pump();
    Finder arrow(String path) => find.descendant(
      of: find.byKey(ValueKey('tree:$path')),
      matching: find.byIcon(Icons.chevron_right),
    );
    expect(arrow('$r/Empty'), findsNothing);
    await t.runAsync(() async {
      await state.newFolder(inFolder: '$r/Empty');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pump();
    expect(arrow('$r/Empty'), findsOneWidget);
  });

  group('tree children follow operations', () {
    test('new folder, rename, trash of the only subfolder', () async {
      await setUpState({'Cat/P/a.stl': stl, 'Empty/readme.txt': 'x'});
      expect(kids('$r/Empty'), isEmpty);
      final made = await state.newFolder(inFolder: '$r/Empty');
      expect(kids('$r/Empty'), ['untitled folder']);
      expect(await state.renameItem(made!, 'Renamed'), isNull);
      expect(kids('$r/Empty'), ['Renamed']);
      await state.trashPaths(['$r/Empty/Renamed']);
      expect(kids('$r/Empty'), isEmpty);
    });

    test('moving the last subfolder updates source and destination', () async {
      await setUpState({'A/Sub/readme.txt': 'x', 'B/readme.txt': 'y'});
      expect(kids('$r/A'), ['Sub']);
      expect(kids('$r/B'), isEmpty);
      await state.moveOrCopy(['$r/A/Sub'], '$r/B', copy: false);
      expect(kids('$r/A'), isEmpty);
      expect(kids('$r/B'), ['Sub']);
    });

    test('copying a project into a leaf folder makes it a category', () async {
      await setUpState({'Cat/P/a.stl': stl, 'Empty/readme.txt': 'x'});
      expect(state.roleOf('$r/Empty'), FolderRole.plain);
      await state.moveOrCopy(['$r/Cat/P'], '$r/Empty', copy: true);
      expect(kids('$r/Empty'), ['P']);
      expect(state.roleOf('$r/Empty'), FolderRole.category);
      expect(state.roleOf('$r/Empty/P'), FolderRole.project);
    });

    test(
      'models moved into a new subfolder of a project: roles follow',
      () async {
        await setUpState({'Cat/P/a.stl': stl, 'Cat/Q/b.stl': stl});
        expect(state.roleOf('$r/Cat/P'), FolderRole.project);
        final made = await state.newFolder(inFolder: '$r/Cat/P');
        // A subfolder without models inside a project is a part of it (not
        // shown in the tree; projects have no expand arrow).
        expect(state.roleOf(made!), FolderRole.part);
        expect(kids('$r/Cat/P'), isEmpty);
        await state.moveOrCopy(['$r/Cat/P/a.stl'], made, copy: false);
        expect(state.roleOf('$r/Cat/P'), FolderRole.category);
        expect(state.roleOf(made), FolderRole.project);
        expect(kids('$r/Cat/P'), ['untitled folder']);
      },
    );
  });
}
