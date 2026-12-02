import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/organize/operation_queue.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late Directory tree, outside, trashDir, support;
  late String r, out;
  late IndexDb db;
  late FakeIndexer indexer;
  late AppState state;
  late File settingsFile;
  late List<String> pasteboard;
  late List<List<String>> written;
  late OperationQueue queue;
  Object? trashError;
  late Set<String> trashRefuses;

  /// Mirrors a folder's direct children into the test index (what a real
  /// refresh would do), so selection pruning sees created paths.
  void mirror(String folder) {
    final d = Directory(folder);
    if (!d.existsSync()) return;
    for (final e in d.listSync()) {
      db.upsert(rec(e.path, e is Directory ? FileKind.folder : FileKind.stl));
    }
  }

  Future<void> fakeTrash(List<String> paths) async {
    if (trashError != null) throw trashError!;
    for (final path in paths) {
      if (trashRefuses.contains(path)) continue;
      final dest = p.join(trashDir.path, '${trashDir.listSync().length}');
      FileSystemEntity.isDirectorySync(path)
          ? Directory(path).renameSync(dest)
          : File(path).renameSync(dest);
    }
    final refused = paths.where(trashRefuses.contains).toList();
    if (refused.isNotEmpty) {
      throw PlatformException(
        code: 'trash',
        message: 'Permission denied',
        details: refused,
      );
    }
  }

  Future<void> setUpState(
    Map<String, Object> files, {
    Map<String, bool>? overrides,
    bool choose = true,
  }) async {
    tree = await makeTree(files);
    outside = await makeTree({'x.stl': 'X', '.DS_Store': 'h', 'y.stl': 'Y'});
    trashDir = await Directory.systemTemp.createTemp('pb_trash');
    support = await Directory.systemTemp.createTemp('pb_support');
    r = tree.resolveSymbolicLinksSync();
    out = outside.resolveSymbolicLinksSync();
    settingsFile = File('${support.path}/settings.json');
    pasteboard = [];
    written = [];
    trashError = null;
    trashRefuses = {};
    db = IndexDb.memory(root: r);
    indexer = FakeIndexer()..onRefresh = mirror;
    queue = OperationQueue();
    state = AppState(
      settings: Settings(projectOverrides: overrides),
      settingsFile: settingsFile,
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
      fileOpsFor: (root) => FileOperations(root: root, trash: fakeTrash),
      queue: queue,
      readPasteboard: () async => pasteboard,
      writePasteboard: (paths) async => written.add(paths),
    );
    if (choose) {
      await state.chooseRoot(r);
      // Index everything currently on disk.
      for (final e in tree.listSync(recursive: true)) {
        db.upsert(
          rec(
            p.join(r, p.relative(e.path, from: tree.path)),
            e is Directory ? FileKind.folder : FileKind.stl,
          ),
        );
      }
      await pumpEventQueue();
      indexer.calls.clear();
    }
  }

  tearDown(() async {
    state.dispose();
    queue.dispose();
    for (final d in [tree, outside, trashDir, support]) {
      if (d.existsSync()) await d.delete(recursive: true);
    }
  });

  bool exists(String path) =>
      FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

  List<String> refreshes() => [
    for (final c in indexer.calls)
      if (c.startsWith('refresh:')) c.substring('refresh:'.length),
  ];

  test('paste copies into the current folder, refreshes it, selects', () async {
    await setUpState({'A/a.stl': 'a'});
    state.openFolder('$r/A');
    await pumpEventQueue();
    indexer.calls.clear();
    pasteboard = ['$out/x.stl', '$out/.DS_Store'];
    await state.paste();
    expect(File('$r/A/x.stl').readAsStringSync(), 'X');
    expect(exists('$r/A/.DS_Store'), isFalse);
    expect(refreshes(), ['$r/A']);
    expect(state.selection, {'$r/A/x.stl'});
    expect(state.lastError, isNull);
    expect(state.indexing, isFalse);
  });

  test(
    'paste-move of an outside source copies it; no refresh outside root',
    () async {
      await setUpState({'A/': ''});
      state.openFolder('$r/A');
      await pumpEventQueue();
      indexer.calls.clear();
      pasteboard = ['$out/x.stl'];
      await state.paste(move: true);
      expect(exists('$r/A/x.stl'), isTrue);
      expect(exists('$out/x.stl'), isTrue);
      expect(refreshes(), ['$r/A']);
      expect(refreshes().every((f) => f == r || f.startsWith('$r/')), isTrue);
    },
  );

  test('paste-move inside the root moves and refreshes both folders', () async {
    await setUpState({'A/a.stl': 'a', 'B/': ''});
    state.openFolder('$r/B');
    await pumpEventQueue();
    indexer.calls.clear();
    pasteboard = ['$r/A/a.stl'];
    await state.paste(move: true);
    expect(exists('$r/A/a.stl'), isFalse);
    expect(exists('$r/B/a.stl'), isTrue);
    expect(refreshes().toSet(), {'$r/A', '$r/B'});
    expect(state.selection, {'$r/B/a.stl'});
  });

  test('empty or hidden-only pasteboard does nothing, no error', () async {
    await setUpState({'A/': ''});
    pasteboard = ['$out/.DS_Store'];
    await state.paste();
    pasteboard = [];
    await state.paste();
    expect(exists('$r/.DS_Store'), isFalse);
    expect(refreshes(), isEmpty);
    expect(state.lastError, isNull);
  });

  test('moving the open folder rewrites currentFolder', () async {
    await setUpState({'A/B/C/f.stl': 'f', 'D/': ''});
    state.openFolder('$r/A/B/C');
    await pumpEventQueue();
    await state.moveOrCopy(['$r/A'], '$r/D', copy: false);
    expect(state.currentFolder, '$r/D/A/B/C');
    expect(exists('$r/D/A/B/C/f.stl'), isTrue);

    await state.moveOrCopy(['$r/D/A/B/C'], r, copy: false);
    expect(state.currentFolder, '$r/C');
    expect(state.lastError, isNull);
  });

  test('renaming the open folder follows it', () async {
    await setUpState({'A/B/': ''});
    state.openFolder('$r/A/B');
    await pumpEventQueue();
    expect(await state.renameItem('$r/A', 'Z'), isNull);
    expect(state.currentFolder, '$r/Z/B');
  });

  test(
    'trashing the open folder goes to the nearest existing ancestor',
    () async {
      await setUpState({'A/B/C/f.stl': 'f'});
      state.openFolder('$r/A/B/C');
      await pumpEventQueue();
      state.select('$r/A/B');
      await state.trashSelection();
      expect(exists('$r/A/B'), isFalse);
      expect(state.currentFolder, '$r/A');
      expect(refreshes(), contains('$r/A'));
    },
  );

  test(
    'trashSelection never trashes the current folder via the fallback',
    () async {
      await setUpState({'A/a.stl': 'a'});
      state.openFolder('$r/A');
      await pumpEventQueue();
      await state.trashSelection();
      expect(exists('$r/A'), isTrue);
      expect(state.currentFolder, '$r/A');
    },
  );

  test('trashing the open folder itself goes to its parent', () async {
    await setUpState({'A/B/f.stl': 'f'});
    state.openFolder('$r/A/B');
    await pumpEventQueue();
    await state.trashPaths(['$r/A/B']);
    expect(exists('$r/A/B'), isFalse);
    expect(state.currentFolder, '$r/A');
    expect(state.lastError, isNull);
  });

  test('a partly failed trash refreshes and drops trashed overrides', () async {
    await setUpState({'P/': '', 'Q/': ''});
    await state.setProjectOverride('$r/P', true);
    await state.setProjectOverride('$r/Q', true);
    trashRefuses = {'$r/Q'};
    state.selectAll(['$r/P', '$r/Q']);
    await state.trashSelection();
    expect(exists('$r/P'), isFalse);
    expect(exists('$r/Q'), isTrue);
    expect(refreshes(), [r]);
    expect(state.settings.projectOverrides, {'$r/Q': true});
    expect(state.lastError, 'Couldn’t trash 1 item: Permission denied');
  });

  test('a nested selection is trashed once, without errors', () async {
    await setUpState({'A/a.stl': 'a'});
    state.selectAll(['$r/A/a.stl', '$r/A']);
    await state.trashSelection();
    expect(exists('$r/A'), isFalse);
    expect(trashDir.listSync(), hasLength(1));
    expect(state.lastError, isNull);
  });

  test('trashSelection trashes the selection and clears it', () async {
    await setUpState({'a.stl': 'a', 'b.stl': 'b', 'c.stl': 'c'});
    state.toggleSelect('$r/a.stl');
    state.toggleSelect('$r/b.stl');
    await state.trashSelection();
    expect(exists('$r/a.stl'), isFalse);
    expect(exists('$r/b.stl'), isFalse);
    expect(exists('$r/c.stl'), isTrue);
    expect(state.selection, isEmpty);
  });

  test('overrides follow a renamed project and are saved', () async {
    await setUpState({'P/sub/': '', 'Q/': ''});
    await state.setProjectOverride('$r/P', true);
    await state.setProjectOverride('$r/P/sub', false);
    await state.setProjectOverride('$r/Q', true);
    indexer.overrides.clear();

    expect(await state.renameItem('$r/P', 'P2'), isNull);
    final expected = {'$r/P2': true, '$r/P2/sub': false, '$r/Q': true};
    expect(state.settings.projectOverrides, expected);
    expect((await Settings.load(settingsFile)).projectOverrides, expected);
    expect(indexer.overrides.last, expected);

    state.select('$r/Q');
    await state.trashSelection();
    expect(state.settings.projectOverrides, {
      '$r/P2': true,
      '$r/P2/sub': false,
    });
    expect((await Settings.load(settingsFile)).projectOverrides, {
      '$r/P2': true,
      '$r/P2/sub': false,
    });
  });

  test('errors land in lastError', () async {
    await setUpState({'a.stl': 'a', 'b.stl': 'b'});
    final msg = await state.renameItem('$r/a.stl', 'b.stl');
    expect(msg, '“b.stl” already exists');
    expect(state.lastError, isNull); // rename shows its message inline
    expect(exists('$r/a.stl'), isTrue);

    state.dismissError();
    trashError = const FileSystemException('Permission denied');
    state.selectAll(['$r/a.stl', '$r/b.stl']);
    await state.trashSelection();
    expect(state.lastError, 'Couldn’t trash 2 items: Permission denied');
  });

  test('a destination outside the root is refused without throwing', () async {
    await setUpState({'a.stl': 'a'});
    await state.moveOrCopy(['$r/a.stl'], out, copy: true);
    expect(exists('$out/a.stl'), isFalse);
    expect(state.lastError, isA<String>());
  });

  test('pasteboard read failure is reported, not thrown', () async {
    await setUpState({'A/': ''});
    state.dispose();
    queue.dispose();
    queue = OperationQueue();
    state = AppState(
      settings: Settings(),
      settingsFile: settingsFile,
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
      fileOpsFor: (root) => FileOperations(root: root, trash: fakeTrash),
      queue: queue,
      readPasteboard: () async => throw StateError('no pasteboard'),
    );
    await state.chooseRoot(r);
    await state.paste();
    expect(state.lastError, isNotNull);
  });

  test('copySelection writes only the explicit selection', () async {
    await setUpState({'A/a.stl': 'a'});
    state.openFolder('$r/A');
    await state.copySelection();
    expect(written, isEmpty);
    state.select('$r/A/a.stl');
    await state.copySelection();
    expect(written.last, ['$r/A/a.stl']);
  });

  test('copyPaths never puts the root on the pasteboard', () async {
    await setUpState({'a.stl': 'a'});
    await state.copyPaths([r]);
    expect(written, isEmpty);
    await state.copyPaths([r, '$r/a.stl']);
    expect(written.last, ['$r/a.stl']);
  });

  test('newFolder creates, refreshes, selects and returns the path', () async {
    await setUpState({'A/': ''});
    state.openFolder('$r/A');
    await pumpEventQueue();
    indexer.calls.clear();
    final made = await state.newFolder();
    expect(made, '$r/A/untitled folder');
    expect(Directory(made!).existsSync(), isTrue);
    expect(refreshes(), ['$r/A']);
    expect(state.selection, {made});
    expect(await state.newFolder(), '$r/A/untitled folder 2');
  });

  group('while the viewer is open', () {
    Future<void> openOn(String name) async {
      await setUpState({'A/m.stl': 'm', 'A/n.stl': 'n'});
      state.openFolder('$r/A');
      await pumpEventQueue();
      state.openViewer('$r/A/$name', ['$r/A/m.stl', '$r/A/n.stl']);
    }

    test('paste keeps the shown model selected', () async {
      await openOn('m.stl');
      pasteboard = ['$out/x.stl'];
      await state.paste();
      expect(File('$r/A/x.stl').existsSync(), isTrue);
      expect(state.viewerPath, '$r/A/m.stl');
      expect(state.selection, {'$r/A/m.stl'});
    });

    test('new folder keeps the shown model selected', () async {
      await openOn('m.stl');
      await state.newFolder();
      expect(Directory('$r/A/untitled folder').existsSync(), isTrue);
      expect(state.selection, {'$r/A/m.stl'});
    });

    test(
      'newFolderAndRename closes the viewer and renames in the grid',
      () async {
        await openOn('m.stl');
        await state.newFolderAndRename();
        final f = '$r/A/untitled folder';
        expect(state.viewerOpen, isFalse);
        expect(state.renamingPath, f);
        expect(state.selection, {f});
      },
    );

    test('newFolderAndRename elsewhere leaves the viewer open', () async {
      await setUpState({'A/m.stl': 'm', 'B/': ''});
      state.openFolder('$r/A');
      await pumpEventQueue();
      state.openViewer('$r/A/m.stl', ['$r/A/m.stl']);
      await state.newFolderAndRename(inFolder: '$r/B');
      expect(state.viewerOpen, isTrue);
      expect(state.renamingPath, isNull);
    });

    test('moving the shown model away closes the viewer', () async {
      await openOn('m.stl');
      db.deleteTree('$r/A/m.stl');
      await state.moveOrCopy(['$r/A/m.stl'], r, copy: false);
      expect(state.viewerOpen, isFalse);
    });
  });

  test('newFolderAndRename renames only a folder shown in the grid', () async {
    await setUpState({'A/': ''});
    state.openFolder('$r/A');
    await pumpEventQueue();
    state.setIncludeSubfolders(true);
    await state.newFolderAndRename();
    expect(Directory('$r/A/untitled folder').existsSync(), isTrue);
    expect(state.renamingPath, isNull);

    state.setIncludeSubfolders(false);
    await state.newFolderAndRename();
    expect(state.renamingPath, '$r/A/untitled folder 2');
  });

  test('selection only holds results visible in the current folder', () async {
    await setUpState({'a.stl': 'a', 'D/': ''});
    state.select('$r/a.stl');
    await state.moveOrCopy(['$r/a.stl'], '$r/D', copy: false);
    expect(state.selection, isEmpty);

    state.setIncludeSubfolders(true);
    await state.moveOrCopy(['$out/x.stl'], '$r/D', copy: true);
    expect(state.selection, {'$r/D/x.stl'});
  });

  test('operations run through the queue and use the clash resolver', () async {
    await setUpState({'x.stl': 'old'});
    final labels = <String?>[];
    state.clashResolver = (name, {required isFolder, required more}) async {
      labels.add(queue.currentLabel);
      return (action: ClashAction.keepBoth, applyToAll: false);
    };
    pasteboard = ['$out/x.stl'];
    await state.paste();
    expect(labels, hasLength(1));
    expect(labels.single, isNotNull);
    expect(exists('$r/x 2.stl'), isTrue);
    expect(state.selection, {'$r/x 2.stl'});
  });

  test('copies and moves of outside items can be cancelled', () async {
    await setUpState({'x.stl': 'old', 'D/x.stl': 'old'});
    final seen = <(String?, bool)>[];
    state.clashResolver = (name, {required isFolder, required more}) async {
      seen.add((queue.currentLabel, queue.currentCancellable));
      return (action: ClashAction.keepBoth, applyToAll: false);
    };
    pasteboard = ['$out/x.stl'];
    await state.paste();
    await state.paste(move: true);
    await state.moveOrCopy(['$r/x.stl'], '$r/D', copy: false);
    expect(seen, [('Copying', true), ('Moving', true), ('Moving', false)]);
  });

  test('entry points are no-ops without a root', () async {
    await setUpState({'a.stl': 'a'}, choose: false);
    pasteboard = ['$out/x.stl'];
    await state.paste();
    await state.copySelection();
    await state.trashSelection();
    await state.moveOrCopy(['$out/x.stl'], r, copy: true);
    expect(await state.newFolder(), isNull);
    expect(await state.renameItem('$r/a.stl', 'b.stl'), isNull);
    expect(exists('$r/x.stl'), isFalse);
    expect(exists('$r/a.stl'), isTrue);
    expect(written, isEmpty);
    expect(state.lastError, isNull);
  });
}
