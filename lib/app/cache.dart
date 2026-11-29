import 'dart:io';

import 'package:path/path.dart' as p;

/// Deletes the index database (and SQLite side files) in [cacheDir] when the
/// root changed, since its rows describe the old collection. `thumbs/` is
/// content-keyed and is kept. Returns true if anything was deleted.
bool prepareCacheForRoot(Directory cacheDir, String? oldRoot, String newRoot) {
  if (oldRoot == newRoot) return false;
  var deleted = false;
  for (final suffix in ['', '-wal', '-shm', '-journal']) {
    final f = File(p.join(cacheDir.path, 'index.db$suffix'));
    if (f.existsSync()) {
      f.deleteSync();
      deleted = true;
    }
  }
  return deleted;
}
