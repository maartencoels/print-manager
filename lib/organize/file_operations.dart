import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart' as p;

import '../core/file_kind.dart';
import 'names.dart';

enum ClashAction { keepBoth, replace, skip }

/// Asks what to do about an existing item called [name]. [more] is true when
/// further items remain (show "Apply to all").
typedef ClashResolver =
    Future<({ClashAction action, bool applyToAll})> Function(
      String name, {
      required bool isFolder,
      required bool more,
    });

typedef Trasher = Future<void> Function(List<String> paths);

class CancelToken {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class OpProgress {
  const OpProgress(this.done, this.total, this.current);
  final int done, total;
  final String? current;
}

class OpResult {
  /// Parent folders whose direct children changed.
  final Set<String> touched = {};

  /// Old path -> new path for moves and renames.
  final Map<String, String> moved = {};

  /// New top-level paths (copies, new folder).
  final List<String> created = [];

  /// Items sent to the Trash (including Replace resolutions).
  final List<String> trashed = [];
  final List<({String path, String message})> errors = [];

  bool get ok => errors.isEmpty;
}

class _Cancelled implements Exception {}

/// [paths] without duplicates and without paths inside another of them (the
/// outer item already carries them), in their original order.
List<String> withoutNested(List<String> paths) {
  final normalized = [for (final s in paths) p.normalize(s)];
  final all = normalized.toSet();
  final seen = <String>{};
  final out = <String>[];
  for (var i = 0; i < paths.length; i++) {
    final n = normalized[i];
    if (!seen.add(n)) continue; // duplicate of an earlier path
    var inside = false;
    for (var d = p.dirname(n); ; d = p.dirname(d)) {
      if (all.contains(d)) {
        inside = true;
        break;
      }
      if (p.dirname(d) == d) break;
    }
    if (!inside) out.add(paths[i]);
  }
  return out;
}

class FileOperations {
  FileOperations({required String root, required this.trash})
    : root = p.normalize(root);

  final String root;
  final Trasher trash;

  bool _inRoot(String path) => p.equals(root, path) || p.isWithin(root, path);

  String _msg(Object e) {
    if (e is FileSystemException) {
      final os = e.osError?.message;
      return os == null || os.isEmpty ? e.message : os;
    }
    if (e is PlatformException) return e.message ?? e.code;
    return e.toString();
  }

  /// Lowercased name -> actual name of the visible children of [dir].
  Future<Map<String, String>> _listing(
    String dir, {
    bool includeHidden = false,
  }) async {
    final out = <String, String>{};
    await for (final e in Directory(dir).list(followLinks: false)) {
      final name = p.basename(e.path);
      if (!includeHidden && isHiddenName(name)) continue;
      out[name.toLowerCase()] = name;
    }
    return out;
  }

  Future<OpResult> copy(
    List<String> sources,
    String destDir, {
    required ClashResolver onClash,
    CancelToken? cancel,
    void Function(OpProgress)? onProgress,
  }) => _transfer(
    sources,
    destDir,
    move: false,
    onClash: onClash,
    cancel: cancel,
    onProgress: onProgress,
  );

  Future<OpResult> move(
    List<String> sources,
    String destDir, {
    required ClashResolver onClash,
    CancelToken? cancel,
    void Function(OpProgress)? onProgress,
  }) => _transfer(
    sources,
    destDir,
    move: true,
    onClash: onClash,
    cancel: cancel,
    onProgress: onProgress,
  );

  Future<OpResult> _transfer(
    List<String> rawSources,
    String rawDest, {
    required bool move,
    required ClashResolver onClash,
    CancelToken? cancel,
    void Function(OpProgress)? onProgress,
  }) async {
    final dest = p.normalize(rawDest);
    if (!_inRoot(dest)) {
      throw ArgumentError.value(rawDest, 'destDir', 'is outside the root');
    }
    final res = OpResult();
    final sources = withoutNested([
      for (final s in rawSources.map(p.normalize))
        if (!isHiddenName(p.basename(s))) s,
    ]);
    // Items that will be copied (all for copy, outside-root for move).
    bool copies(String s) => !move || !_inRoot(s);

    var total = 0;
    var done = 0;
    for (final s in sources.where(copies)) {
      total += await _countFiles(s);
    }

    final taken = await _listing(dest);
    ClashAction? sticky;
    for (var i = 0; i < sources.length; i++) {
      if (cancel?.cancelled ?? false) break;
      final src = sources[i];
      final name = p.basename(src);
      try {
        if (p.equals(src, root)) {
          throw const FileSystemException('The root folder can’t be changed');
        }
        final type = FileSystemEntity.typeSync(src, followLinks: false);
        if (type == FileSystemEntityType.notFound) {
          throw const FileSystemException('Item no longer exists');
        }
        final isFolder = type == FileSystemEntityType.directory;
        final sameFolder = p.equals(p.dirname(src), dest);
        if (isFolder && (p.equals(src, dest) || p.isWithin(src, dest))) {
          throw const FileSystemException(
            'A folder can’t be placed inside itself',
          );
        }
        if (move && sameFolder) continue; // onto current parent: no-op

        String targetName;
        String? replaceOld;
        final existing = taken[name.toLowerCase()];
        if (sameFolder) {
          // Copy into the item's own folder: Finder-style "copy" names.
          var n = 1;
          do {
            targetName = copyName(name, n++, isFolder: isFolder);
          } while (taken.containsKey(targetName.toLowerCase()));
        } else if (existing == null) {
          targetName = name;
        } else {
          final ClashAction action;
          if (sticky != null) {
            action = sticky;
          } else {
            final r = await onClash(
              name,
              isFolder: isFolder,
              more: i < sources.length - 1,
            );
            action = r.action;
            if (r.applyToAll) sticky = r.action;
          }
          if (action == ClashAction.skip) continue;
          if (action == ClashAction.replace) {
            final old = p.join(dest, existing);
            if (p.equals(old, src) || p.isWithin(old, src)) {
              throw const FileSystemException(
                'Can’t replace an item with its own contents',
              );
            }
            targetName = name;
            if (copies(src)) {
              // Copy first (to a temp name); trash the old item only once the
              // new one is complete.
              replaceOld = old;
            } else {
              await trash([old]);
              res.trashed.add(old);
              res.touched.add(dest);
              taken.remove(existing.toLowerCase());
            }
          } else {
            var n = 2;
            do {
              targetName = numberedName(name, n++, isFolder: isFolder);
            } while (taken.containsKey(targetName.toLowerCase()));
          }
        }

        final target = p.join(dest, targetName);
        if (copies(src)) {
          final tmp = replaceOld == null
              ? target
              : p.join(dest, '.pb-tmp-${_rand()}');
          await _copyItem(
            src,
            tmp,
            () {
              if (cancel?.cancelled ?? false) throw _Cancelled();
            },
            (path) {
              done++;
              onProgress?.call(OpProgress(done, total, path));
            },
          );
          if (replaceOld != null) {
            try {
              await trash([replaceOld]);
            } catch (_) {
              await _removeQuietly(tmp);
              rethrow;
            }
            res.trashed.add(replaceOld);
            res.touched.add(dest);
            taken.remove(replaceOld.split('/').last.toLowerCase());
            await _moveItem(tmp, target);
          }
          res.created.add(target);
        } else {
          await _moveItem(src, target);
          res.moved[src] = target;
          res.touched.add(p.dirname(src));
        }
        taken[targetName.toLowerCase()] = targetName;
        res.touched.add(dest);
      } on _Cancelled {
        break;
      } catch (e) {
        res.errors.add((
          path: e is FileSystemException && e.path?.isNotEmpty == true
              ? e.path!
              : src,
          message: _msg(e),
        ));
      }
    }
    return res;
  }

  static final _random = Random();
  String _rand() => _random.nextInt(1 << 32).toRadixString(36);

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  Future<void> _moveItem(
    String src,
    String target, {
    bool checkTarget = true,
  }) async {
    if (checkTarget && _exists(target)) {
      throw FileSystemException(
        '“${p.basename(target)}” already exists',
        target,
      );
    }
    final type = FileSystemEntity.typeSync(src, followLinks: false);
    switch (type) {
      case FileSystemEntityType.directory:
        await Directory(src).rename(target);
      case FileSystemEntityType.link:
        await Link(src).rename(target);
      default:
        await File(src).rename(target);
    }
  }

  Future<int> _countFiles(String path) async {
    try {
      if (FileSystemEntity.typeSync(path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return 1;
      }
      var n = 0;
      await for (final e in Directory(
        path,
      ).list(recursive: true, followLinks: false)) {
        if (e is! Directory) n++;
      }
      return n;
    } on FileSystemException {
      return 0;
    }
  }

  /// Copies [src] to the not-yet-existing [target]. On any failure or cancel
  /// everything created here (the whole [target]) is removed again.
  Future<void> _copyItem(
    String src,
    String target,
    void Function() checkCancel,
    void Function(String) onFile,
  ) async {
    // Never touch (or clean up) a target that already exists.
    if (_exists(target)) {
      throw FileSystemException(
        '“${p.basename(target)}” already exists',
        target,
      );
    }
    try {
      checkCancel();
      await _copyEntity(src, target, checkCancel, onFile);
    } catch (_) {
      await _removeQuietly(target);
      rethrow;
    }
  }

  Future<void> _copyEntity(
    String src,
    String target,
    void Function() checkCancel,
    void Function(String) onFile,
  ) async {
    checkCancel();
    switch (FileSystemEntity.typeSync(src, followLinks: false)) {
      case FileSystemEntityType.directory:
        await Directory(target).create();
        await for (final e in Directory(src).list(followLinks: false)) {
          await _copyEntity(
            e.path,
            p.join(target, p.basename(e.path)),
            checkCancel,
            onFile,
          );
        }
      case FileSystemEntityType.link:
        await Link(target).create(await Link(src).target());
        onFile(src);
      default:
        await File(src).copy(target);
        onFile(src);
    }
  }

  Future<void> _removeQuietly(String path) async {
    try {
      switch (FileSystemEntity.typeSync(path, followLinks: false)) {
        case FileSystemEntityType.directory:
          await Directory(path).delete(recursive: true);
        case FileSystemEntityType.notFound:
          break;
        default:
          await File(path).delete();
      }
    } on FileSystemException {
      // Best effort.
    }
  }

  Future<OpResult> rename(String path, String newName) async {
    final res = OpResult();
    final src = p.normalize(path);
    void fail(String m) => res.errors.add((path: src, message: m));
    final name = newName.trim();
    final invalid = validateNewName(name);
    if (invalid != null) {
      fail(invalid);
      return res;
    }
    if (p.equals(src, root)) {
      fail('The root folder can’t be renamed');
      return res;
    }
    if (!_inRoot(src)) {
      fail('Items outside the root folder can’t be renamed');
      return res;
    }
    final oldName = p.basename(src);
    if (name == oldName) return res;
    final parent = p.dirname(src);
    try {
      final siblings = await _listing(parent, includeHidden: true);
      final clash = siblings.values.any(
        (n) => n != oldName && n.toLowerCase() == name.toLowerCase(),
      );
      if (clash) {
        fail('“$name” already exists');
        return res;
      }
      final target = p.join(parent, name);
      await _moveItem(
        src,
        target,
        checkTarget: name.toLowerCase() != oldName.toLowerCase(),
      );
      res.moved[src] = target;
      res.touched.add(parent);
    } catch (e) {
      fail(_msg(e));
    }
    return res;
  }

  Future<OpResult> newFolder(String parent) async {
    final res = OpResult();
    final dir = p.normalize(parent);
    if (!_inRoot(dir)) {
      res.errors.add((path: dir, message: 'Outside the root folder'));
      return res;
    }
    try {
      final taken = await _listing(dir, includeHidden: true);
      var n = 1;
      String name;
      do {
        name = n == 1 ? 'untitled folder' : 'untitled folder $n';
        n++;
      } while (taken.containsKey(name));
      final path = p.join(dir, name);
      await Directory(path).create();
      res.created.add(path);
      res.touched.add(dir);
    } on FileSystemException catch (e) {
      res.errors.add((path: dir, message: _msg(e)));
    }
    return res;
  }

  Future<OpResult> trashItems(List<String> paths) async {
    final res = OpResult();
    final ok = <String>[];
    for (final raw in paths) {
      final path = p.normalize(raw);
      if (p.equals(path, root)) {
        res.errors.add((
          path: path,
          message: 'The root folder can’t be trashed',
        ));
      } else if (!_inRoot(path)) {
        res.errors.add((path: path, message: 'Outside the root folder'));
      } else {
        ok.add(path);
      }
    }
    if (ok.isEmpty) return res;
    final targets = withoutNested(ok);
    // Parents are refreshed whatever happened: some items may be gone.
    for (final path in targets) {
      res.touched.add(p.dirname(path));
    }
    try {
      await trash(targets);
      res.trashed.addAll(targets);
    } catch (e) {
      // The native bridge lists the paths that failed; the others are gone.
      final details = e is PlatformException ? e.details : null;
      final failed = details is List
          ? {
              for (final d in details)
                if (d is String) p.normalize(d),
            }
          : const <String>{};
      for (final path in targets) {
        // An exception without a usable list means every item failed.
        if (failed.isEmpty || failed.contains(path)) {
          res.errors.add((path: path, message: _msg(e)));
        } else {
          res.trashed.add(path);
        }
      }
    }
    return res;
  }
}
