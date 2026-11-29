import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

typedef ProcessRunner = Future<ProcessResult> Function(
  String exe,
  List<String> args,
);

class FileActionException implements Exception {
  FileActionException(this.message);
  final String message;
  @override
  String toString() => 'FileActionException: $message';
}

class FileActions {
  FileActions({ProcessRunner? run}) : _run = run ?? Process.run;

  final ProcessRunner _run;

  Future<void> open(String path) => _openWith([path], 'open');

  Future<void> reveal(String path) => _openWith(['-R', path], 'reveal');

  Future<void> _openWith(List<String> args, String what) async {
    final result = await _run('/usr/bin/open', args);
    if (result.exitCode != 0) {
      throw FileActionException(
        'Could not $what ${args.last} (exit code ${result.exitCode}): '
        '${result.stderr}',
      );
    }
  }

  /// Zips [folder] into `<destDir>/<name>.zip` (` 2`, ` 3`... if taken).
  /// Entries are relative to the folder's parent. Hidden names (and their
  /// subtrees) are skipped and symlinks are not followed. Files are streamed
  /// from disk by archive's [ZipFileEncoder], so only one file at a time is
  /// open and nothing is held fully in memory. Never writes into [folder]
  /// unless the caller picked it as [destDir].
  Future<String> zipFolder(String folder, String destDir) async {
    if (p.equals(p.canonicalize(destDir), p.canonicalize(folder)) ||
        p.isWithin(p.canonicalize(folder), p.canonicalize(destDir))) {
      throw FileActionException(
        'Destination $destDir is inside the folder being zipped',
      );
    }
    final name = p.basename(p.normalize(folder));
    final parent = p.dirname(p.normalize(folder));
    var zipPath = p.join(destDir, '$name.zip');
    for (var n = 2; await _exists(zipPath); n++) {
      zipPath = p.join(destDir, '$name $n.zip');
    }
    // Deflating is CPU-bound; keep it off the UI isolate (paths only).
    await Isolate.run(() => _zipToFile(folder, parent, zipPath));
    return zipPath;
  }

  Future<bool> _exists(String path) async =>
      await FileSystemEntity.type(path, followLinks: false) !=
      FileSystemEntityType.notFound;
}

Future<void> _zipToFile(String folder, String parent, String zipPath) async {
  final encoder = ZipFileEncoder()..create(zipPath);
  try {
    await _addDir(encoder, Directory(folder), parent);
  } catch (_) {
    try {
      await encoder.close();
      await File(zipPath).delete();
    } catch (_) {
      // Keep the original error.
    }
    rethrow;
  }
  await encoder.close();
}

Future<void> _addDir(
  ZipFileEncoder encoder,
  Directory dir,
  String parent,
) async {
  final entries = await dir.list(followLinks: false).toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final e in entries) {
    if (p.basename(e.path).startsWith('.')) continue;
    if (e is Link) continue;
    if (e is Directory) {
      await _addDir(encoder, e, parent);
    } else if (e is File) {
      await encoder.addFile(e, p.relative(e.path, from: parent));
    }
  }
}
