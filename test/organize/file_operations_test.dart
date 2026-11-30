import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/organize/file_operations.dart';

import '../fixtures/fixtures.dart';

void main() {
  late Directory tree;
  late Directory trashDir;
  late List<List<String>> trashCalls;
  late FileOperations ops;
  late String r;

  Future<void> fakeTrash(List<String> paths) async {
    trashCalls.add(List.of(paths));
    for (final p in paths) {
      final dest = '${trashDir.path}/${trashCalls.length}_${p.split('/').last}';
      await FileSystemEntity.isDirectory(p)
          ? await Directory(p).rename(dest)
          : await File(p).rename(dest);
    }
  }

  Future<void> setUpTree(Map<String, Object> files) async {
    tree = await makeTree(files);
    trashDir = await Directory.systemTemp.createTemp('pb_trash');
    trashCalls = [];
    r = tree.resolveSymbolicLinksSync();
    ops = FileOperations(root: r, trash: fakeTrash);
  }

  tearDown(() async {
    if (tree.existsSync()) {
      await Process.run('chmod', ['-R', 'u+rwx', tree.path]);
      await tree.delete(recursive: true);
    }
    if (trashDir.existsSync()) await trashDir.delete(recursive: true);
  });

  ClashResolver always(ClashAction a, {bool all = false, List<String>? log}) =>
      (name, {required isFolder, required more}) async {
        log?.add(name);
        return (action: a, applyToAll: all);
      };

  Future<({ClashAction action, bool applyToAll})> noClash(
    String name, {
    required bool isFolder,
    required bool more,
  }) async => fail('unexpected clash on $name');

  bool exists(String rel) =>
      FileSystemEntity.typeSync('$r/$rel') != FileSystemEntityType.notFound;
  String read(String rel) => File('$r/$rel').readAsStringSync();

  group('copy', () {
    test('file and folder incl. hidden entries', () async {
      await setUpTree({
        'a.stl': 'A',
        'src/x.stl': 'X',
        'src/.DS_Store': 'D',
        'dest/': '',
      });
      final res = await ops.copy(
        ['$r/a.stl', '$r/src'],
        '$r/dest',
        onClash: noClash,
      );
      expect(res.ok, isTrue);
      expect(read('dest/a.stl'), 'A');
      expect(read('dest/src/x.stl'), 'X');
      expect(read('dest/src/.DS_Store'), 'D');
      expect(exists('a.stl'), isTrue);
      expect(res.created, ['$r/dest/a.stl', '$r/dest/src']);
      expect(res.touched, {'$r/dest'});
    });

    test(
      'hidden top-level sources are skipped; hidden dest never clashes',
      () async {
        await setUpTree({'.h': 'H', 'dest/.h': 'old', 'dest/': ''});
        final res = await ops.copy(['$r/.h'], '$r/dest', onClash: noClash);
        expect(res.created, isEmpty);
        expect(read('dest/.h'), 'old');
      },
    );

    test('clash keepBoth', () async {
      await setUpTree({'a.stl': 'new', 'dest/a.stl': 'old'});
      final res = await ops.copy(
        ['$r/a.stl'],
        '$r/dest',
        onClash: always(ClashAction.keepBoth),
      );
      expect(read('dest/a.stl'), 'old');
      expect(read('dest/a 2.stl'), 'new');
      expect(res.created, ['$r/dest/a 2.stl']);
    });

    test('clash is case-insensitive', () async {
      await setUpTree({'a.stl': 'new', 'dest/A.stl': 'old'});
      final log = <String>[];
      await ops.copy(
        ['$r/a.stl'],
        '$r/dest',
        onClash: always(ClashAction.skip, log: log),
      );
      expect(log, ['a.stl']);
    });

    test('clash replace trashes the old item', () async {
      await setUpTree({'a.stl': 'new', 'dest/a.stl': 'old'});
      final res = await ops.copy(
        ['$r/a.stl'],
        '$r/dest',
        onClash: always(ClashAction.replace),
      );
      expect(trashCalls, [
        ['$r/dest/a.stl'],
      ]);
      expect(read('dest/a.stl'), 'new');
      expect(res.trashed, ['$r/dest/a.stl']);
      expect(res.ok, isTrue);
    });

    test('clash skip', () async {
      await setUpTree({'a.stl': 'new', 'dest/a.stl': 'old'});
      final res = await ops.copy(
        ['$r/a.stl'],
        '$r/dest',
        onClash: always(ClashAction.skip),
      );
      expect(read('dest/a.stl'), 'old');
      expect(res.created, isEmpty);
      expect(res.ok, isTrue);
    });

    test('applyToAll asks once for three clashes', () async {
      await setUpTree({
        'a': '1',
        'b': '2',
        'c': '3',
        'dest/a': 'x',
        'dest/b': 'x',
        'dest/c': 'x',
      });
      final log = <String>[];
      await ops.copy(
        ['$r/a', '$r/b', '$r/c'],
        '$r/dest',
        onClash: always(ClashAction.keepBoth, all: true, log: log),
      );
      expect(log, ['a']);
      expect(exists('dest/a 2'), isTrue);
      expect(exists('dest/b 2'), isTrue);
      expect(exists('dest/c 2'), isTrue);
    });

    test('more flag reflects remaining items', () async {
      await setUpTree({'a': '1', 'b': '2', 'dest/a': 'x', 'dest/b': 'x'});
      final moreLog = <bool>[];
      await ops.copy(
        ['$r/a', '$r/b'],
        '$r/dest',
        onClash: (n, {required isFolder, required more}) async {
          moreLog.add(more);
          return (action: ClashAction.skip, applyToAll: false);
        },
      );
      expect(moreLog, [true, false]);
    });

    test('paste into own folder makes "copy" names without asking', () async {
      await setUpTree({'a.stl': 'A', 'd/x': '1'});
      var res = await ops.copy(['$r/a.stl'], r, onClash: noClash);
      expect(read('a copy.stl'), 'A');
      expect(res.created, ['$r/a copy.stl']);
      res = await ops.copy(['$r/a.stl'], r, onClash: noClash);
      expect(read('a copy 2.stl'), 'A');
      await ops.copy(['$r/d'], r, onClash: noClash);
      expect(read('d copy/x'), '1');
    });

    test('into own descendant is an error and writes nothing', () async {
      await setUpTree({'p/q/': ''});
      final res = await ops.copy(['$r/p'], '$r/p/q', onClash: noClash);
      expect(res.ok, isFalse);
      expect(res.errors.single.path, '$r/p');
      expect(Directory('$r/p/q').listSync(), isEmpty);
      final self = await ops.copy(['$r/p'], '$r/p', onClash: noClash);
      // own folder as destination = paste into itself
      expect(self.ok, isFalse);
    });

    test('destDir outside root throws ArgumentError', () async {
      await setUpTree({'a': '1'});
      final other = await Directory.systemTemp.createTemp('pb_other');
      addTearDown(() => other.delete(recursive: true));
      expect(
        () => ops.copy(['$r/a'], other.path, onClash: noClash),
        throwsArgumentError,
      );
    });

    test('progress per file with total', () async {
      await setUpTree({'a': '1', 'd/x': '1', 'd/y': '2', 'dest/': ''});
      final seen = <OpProgress>[];
      await ops.copy(
        ['$r/a', '$r/d'],
        '$r/dest',
        onClash: noClash,
        onProgress: seen.add,
      );
      expect(seen.map((e) => e.total).toSet(), {3});
      expect(seen.map((e) => e.done).last, 3);
      expect(seen.length, 3);
    });

    test('cancel after first file keeps it and removes partial', () async {
      await setUpTree({'a': '1', 'b/x': '1', 'b/y': '2', 'dest/': ''});
      final cancel = CancelToken();
      final res = await ops.copy(
        ['$r/a', '$r/b'],
        '$r/dest',
        onClash: noClash,
        cancel: cancel,
        onProgress: (p) {
          if (p.done == 1) cancel.cancel();
        },
      );
      expect(exists('dest/a'), isTrue);
      expect(exists('dest/b'), isFalse);
      expect(res.created, ['$r/dest/a']);
    });

    test('cancel mid-folder removes partial folder', () async {
      await setUpTree({'b/x': '1', 'b/y': '2', 'dest/': ''});
      final cancel = CancelToken();
      await ops.copy(
        ['$r/b'],
        '$r/dest',
        onClash: noClash,
        cancel: cancel,
        onProgress: (p) {
          if (p.done == 1) cancel.cancel();
        },
      );
      expect(exists('dest/b'), isFalse);
      expect(exists('b/x'), isTrue);
    });

    test('unreadable file removes that folder target, continues', () async {
      await setUpTree({
        'bad/ok': '1',
        'bad/secret': '2',
        'good': 'G',
        'dest/': '',
      });
      await Process.run('chmod', ['000', '$r/bad/secret']);
      final res = await ops.copy(
        ['$r/bad', '$r/good'],
        '$r/dest',
        onClash: noClash,
      );
      expect(exists('dest/bad'), isFalse);
      expect(read('dest/good'), 'G');
      expect(res.errors.length, 1);
      expect(res.errors.single.path, contains('secret'));
      expect(res.created, ['$r/dest/good']);
    });

    test('symlinks are copied as links', () async {
      await setUpTree({'t': 'T', 'dest/': ''});
      Link('$r/l').createSync('t');
      await ops.copy(['$r/l'], '$r/dest', onClash: noClash);
      expect(FileSystemEntity.isLinkSync('$r/dest/l'), isTrue);
    });
  });

  group('move', () {
    test('inside root renames (inode unchanged)', () async {
      await setUpTree({'a.stl': 'A', 'd/x': '1', 'dest/': ''});
      String ino(String path) =>
          Process.runSync('stat', ['-f', '%i', path]).stdout.toString().trim();
      final inode = ino('$r/a.stl');
      final res = await ops.move(
        ['$r/a.stl', '$r/d'],
        '$r/dest',
        onClash: noClash,
      );
      expect(res.ok, isTrue);
      expect(exists('a.stl'), isFalse);
      expect(read('dest/a.stl'), 'A');
      expect(read('dest/d/x'), '1');
      expect(ino('$r/dest/a.stl'), inode);
      expect(res.moved, {'$r/a.stl': '$r/dest/a.stl', '$r/d': '$r/dest/d'});
      expect(res.touched, {r, '$r/dest'});
    });

    test('source outside root is copied, original stays', () async {
      await setUpTree({'dest/': ''});
      final other = await Directory.systemTemp.createTemp('pb_other');
      addTearDown(() => other.delete(recursive: true));
      File('${other.path}/o.stl').writeAsStringSync('O');
      final res = await ops.move(
        ['${other.path}/o.stl'],
        '$r/dest',
        onClash: noClash,
      );
      expect(read('dest/o.stl'), 'O');
      expect(File('${other.path}/o.stl').existsSync(), isTrue);
      expect(res.created, ['$r/dest/o.stl']);
      expect(res.moved, isEmpty);
    });

    test('onto current parent is a no-op', () async {
      await setUpTree({'d/a': '1'});
      final res = await ops.move(['$r/d/a'], '$r/d', onClash: noClash);
      expect(res.ok, isTrue);
      expect(res.touched, isEmpty);
      expect(res.moved, isEmpty);
      expect(exists('d/a'), isTrue);
    });

    test('folder into itself or descendant is an error', () async {
      await setUpTree({'p/q/': ''});
      var res = await ops.move(['$r/p'], '$r/p', onClash: noClash);
      expect(res.errors.length, 1);
      res = await ops.move(['$r/p'], '$r/p/q', onClash: noClash);
      expect(res.errors.length, 1);
      expect(exists('p/q'), isTrue);
    });

    test(
      'file vs folder same name clash goes through onClash, replace trashes',
      () async {
        await setUpTree({'Proj': 'file', 'dest/Proj/x': '1'});
        final log = <String>[];
        bool? folder;
        final res = await ops.move(
          ['$r/Proj'],
          '$r/dest',
          onClash: (n, {required isFolder, required more}) async {
            log.add(n);
            folder = isFolder;
            return (action: ClashAction.replace, applyToAll: false);
          },
        );
        expect(log, ['Proj']);
        expect(folder, isFalse); // isFolder describes the incoming item
        expect(read('dest/Proj'), 'file');
        expect(res.trashed, ['$r/dest/Proj']);
        expect(res.moved, {'$r/Proj': '$r/dest/Proj'});
      },
    );

    test('keepBoth numbers the name', () async {
      await setUpTree({'a.stl': 'n', 'dest/a.stl': 'o'});
      final res = await ops.move(
        ['$r/a.stl'],
        '$r/dest',
        onClash: always(ClashAction.keepBoth),
      );
      expect(res.moved, {'$r/a.stl': '$r/dest/a 2.stl'});
    });

    test('root cannot be moved', () async {
      await setUpTree({'dest/': ''});
      final res = await ops.move([r], '$r/dest', onClash: noClash);
      expect(res.errors.length, 1);
    });
  });

  group('error handling and safe replace', () {
    test(
      'non-filesystem trasher error is recorded, next item continues',
      () async {
        await setUpTree({'a': 'new', 'b': 'B', 'dest/a': 'old'});
        final bad = FileOperations(
          root: r,
          trash: (_) async => throw StateError('boom'),
        );
        final res = await bad.copy(
          ['$r/a', '$r/b'],
          '$r/dest',
          onClash: always(ClashAction.replace),
        );
        expect(res.errors.length, 1);
        expect(read('dest/a'), 'old');
        expect(read('dest/b'), 'B');
        expect(res.created, ['$r/dest/b']);
        expect(
          Directory('$r/dest').listSync().map((e) => e.path.split('/').last),
          isNot(contains(startsWith('.pb-tmp'))),
        );
      },
    );

    test(
      'replace whose copy fails leaves old item and skips the trasher',
      () async {
        await setUpTree({
          'bad/ok': '1',
          'bad/secret': '2',
          'dest/bad/old': 'O',
        });
        await Process.run('chmod', ['000', '$r/bad/secret']);
        final res = await ops.copy(
          ['$r/bad'],
          '$r/dest',
          onClash: always(ClashAction.replace),
        );
        expect(res.errors.length, 1);
        expect(trashCalls, isEmpty);
        expect(read('dest/bad/old'), 'O');
        expect(Directory('$r/dest').listSync().length, 1);
      },
    );

    test('successful copy replace trashes old after copying', () async {
      await setUpTree({'d/x': 'new', 'dest/d/y': 'old'});
      final res = await ops.copy(
        ['$r/d'],
        '$r/dest',
        onClash: always(ClashAction.replace),
      );
      expect(res.ok, isTrue);
      expect(read('dest/d/x'), 'new');
      expect(exists('dest/d/y'), isFalse);
      expect(res.trashed, ['$r/dest/d']);
      expect(Directory('$r/dest').listSync().length, 1);
    });

    test('move with replace trashes old then renames', () async {
      await setUpTree({'a': 'new', 'dest/a': 'old'});
      final res = await ops.move(
        ['$r/a'],
        '$r/dest',
        onClash: always(ClashAction.replace),
      );
      expect(res.ok, isTrue); // replace trashed old, then moved
      expect(read('dest/a'), 'new');
    });

    test('rename rejects trimmed hidden name and outside-root path', () async {
      await setUpTree({'a': '1'});
      expect((await ops.rename('$r/a', ' .x')).ok, isFalse);
      final other = await Directory.systemTemp.createTemp('pb_other');
      addTearDown(() => other.delete(recursive: true));
      File('${other.path}/o').writeAsStringSync('o');
      final res = await ops.rename('${other.path}/o', 'z');
      expect(res.errors.single.message, startsWith('Items outside'));
      expect(File('${other.path}/o').existsSync(), isTrue);
    });
  });

  group('rename', () {
    test('ok', () async {
      await setUpTree({'a.stl': 'A'});
      final res = await ops.rename('$r/a.stl', 'b.stl');
      expect(res.ok, isTrue);
      expect(res.moved, {'$r/a.stl': '$r/b.stl'});
      expect(res.touched, {r});
      expect(read('b.stl'), 'A');
    });

    test('existing sibling', () async {
      await setUpTree({'a.stl': 'A', 'b.stl': 'B'});
      final res = await ops.rename('$r/a.stl', 'b.stl');
      expect(res.errors.single.message, '“b.stl” already exists');
      expect(exists('a.stl'), isTrue);
    });

    test('case-only rename', () async {
      await setUpTree({'foo.stl': 'F'});
      final res = await ops.rename('$r/foo.stl', 'Foo.stl');
      expect(res.ok, isTrue);
      expect(Directory(r).listSync().map((e) => e.path.split('/').last), [
        'Foo.stl',
      ]);
    });

    test('invalid names and root', () async {
      await setUpTree({'a': '1'});
      expect((await ops.rename('$r/a', '')).ok, isFalse);
      expect((await ops.rename('$r/a', 'x/y')).ok, isFalse);
      expect((await ops.rename('$r/a', '.x')).ok, isFalse);
      expect((await ops.rename(r, 'z')).ok, isFalse);
      expect(exists('a'), isTrue);
    });
  });

  group('newFolder', () {
    test('untitled folder, then 2', () async {
      await setUpTree({'d/': ''});
      var res = await ops.newFolder('$r/d');
      expect(res.created, ['$r/d/untitled folder']);
      expect(res.touched, {'$r/d'});
      res = await ops.newFolder('$r/d');
      expect(res.created, ['$r/d/untitled folder 2']);
      expect(Directory('$r/d/untitled folder 2').existsSync(), isTrue);
    });
  });

  group('trashItems', () {
    test('one trasher call with all paths', () async {
      await setUpTree({'a': '1', 'd/b': '2'});
      final res = await ops.trashItems(['$r/a', '$r/d/b']);
      expect(trashCalls, [
        ['$r/a', '$r/d/b'],
      ]);
      expect(res.trashed, ['$r/a', '$r/d/b']);
      expect(res.touched, {r, '$r/d'});
      expect(res.ok, isTrue);
    });

    test('root is refused', () async {
      await setUpTree({'a': '1'});
      final res = await ops.trashItems([r]);
      expect(res.ok, isFalse);
      expect(trashCalls, isEmpty);
    });

    test('trasher failure goes to errors, parents still refresh', () async {
      await setUpTree({'a': '1', 'Sub/b': '2'});
      final bad = FileOperations(
        root: r,
        trash: (_) async => throw const FileSystemException('no'),
      );
      final res = await bad.trashItems(['$r/a', '$r/Sub/b']);
      expect(res.ok, isFalse);
      expect(res.trashed, isEmpty);
      expect(res.errors.map((e) => e.path), ['$r/a', '$r/Sub/b']);
      expect(res.errors.first.message, 'no');
      expect(res.touched, {r, '$r/Sub'});
    });

    test('partial native failure counts the others as trashed', () async {
      await setUpTree({'a': '1', 'b': '2', 'Sub/c': '3'});
      final partial = FileOperations(
        root: r,
        trash: (paths) async {
          for (final p in paths.where((p) => !p.endsWith('/b'))) {
            await File(p).delete();
          }
          throw PlatformException(
            code: 'trash',
            message: 'Permission denied',
            details: ['$r/b'],
          );
        },
      );
      final res = await partial.trashItems(['$r/a', '$r/b', '$r/Sub/c']);
      expect(res.trashed, ['$r/a', '$r/Sub/c']);
      expect(res.errors, [(path: '$r/b', message: 'Permission denied')]);
      expect(res.touched, {r, '$r/Sub'});
    });

    test('items inside another trashed item are dropped', () async {
      await setUpTree({'Sub/c': '3', 'd': '4'});
      final res = await ops.trashItems(['$r/Sub/c', '$r/Sub', '$r/d', '$r/d']);
      expect(res.ok, isTrue);
      expect(trashCalls, [
        ['$r/Sub', '$r/d'],
      ]);
      expect(res.trashed, ['$r/Sub', '$r/d']);
    });
  });

  group('nested sources', () {
    test('copy drops sources inside another source', () async {
      await setUpTree({'Sub/c.stl': 'C', 'dest/': ''});
      final res = await ops.copy(
        ['$r/Sub/c.stl', '$r/Sub'],
        '$r/dest',
        onClash: noClash,
      );
      expect(res.ok, isTrue);
      expect(res.created, ['$r/dest/Sub']);
      expect(exists('dest/c.stl'), isFalse);
      expect(read('dest/Sub/c.stl'), 'C');
    });

    test('move drops sources inside another source', () async {
      await setUpTree({'Sub/c.stl': 'C', 'dest/': ''});
      final res = await ops.move(
        ['$r/Sub', '$r/Sub/c.stl'],
        '$r/dest',
        onClash: noClash,
      );
      expect(res.ok, isTrue);
      expect(res.moved, {'$r/Sub': '$r/dest/Sub'});
      expect(read('dest/Sub/c.stl'), 'C');
    });
  });
}
