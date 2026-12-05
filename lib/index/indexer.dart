import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/file_kind.dart';
import '../formats/stl.dart';
import '../formats/three_mf.dart';
import '../library/project_detection.dart';
import '../scad/openscad_renderer.dart';
import '../thumbnails/renderer.dart';
import 'folder_info.dart';
import 'index_db.dart';
import 'records.dart';

typedef PdfTextExtractor = Future<String> Function(String path);

/// What the indexer did for a file; reported through [Indexer]'s `onExtract`.
enum ExtractEvent {
  /// The file's contents were read and parsed (text, metadata and/or a
  /// thumbnail render) in a worker isolate.
  parsed,

  /// A thumbnail with the same cache key already existed, so no render ran.
  thumbnailCacheHit,
}

/// Counts for one scan or refresh. A file that failed to extract is counted
/// in [failed] and also in [added] or [updated]: it is still indexed, just
/// without thumbnail or text.
class ScanStats {
  const ScanStats({
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
    this.failed = 0,
  });

  final int added, updated, removed, failed;

  bool get changedAnything => added + updated + removed > 0;

  @override
  String toString() =>
      'ScanStats(added: $added, updated: $updated, removed: $removed, failed: $failed)';
}

const _textCapBytes = 200 * 1024;
const _workers = 4;
const _batchSize = 40;

class _Found {
  _Found(this.path, this.parent, this.isDir, this.size, this.mtimeMs);
  final String path, parent;
  final bool isDir;
  final int size, mtimeMs;
  String get name => p.basename(path);
}

const _scadLimit = 2;

class _ScadJob {
  _ScadJob(this.file, this.thumb, this.stamp, this.remembered);
  final _Found file;
  final String thumb;
  final int stamp;
  final String? remembered;
}

class _Extracted {
  _Extracted({
    this.text = '',
    this.thumbPath,
    this.failed = false,
    this.pendingScad = false,
    this.retry = false,
  });
  final String text;
  final String? thumbPath;
  final bool failed;

  /// The file could not be handled yet (e.g. OpenSCAD is unavailable); it is
  /// stored with a placeholder mtime of 0 so the next scan tries it again.
  final bool retry;

  /// The file needs a `.scad` render, which runs on the scad lane after this
  /// batch is committed.
  final bool pendingScad;
}

/// Keeps the [IndexDb] in sync with the collection under [root]. Never writes
/// below [root]; thumbnails go to [thumbsDir]. There is no file watcher: the
/// app calls [scan] at startup and on Refresh, and [refreshFolder] when a
/// folder is opened.
class Indexer {
  Indexer({
    required String root,
    required this.db,
    required this.thumbsDir,
    required this.pdfText,
    Map<String, bool> overrides = const {},
    this.onExtract,
    this.scad,
  }) : root = root.length > 1 && root.endsWith('/')
           ? root.substring(0, root.length - 1)
           : root,
       // ignore: prefer_initializing_formals
       _overrides = overrides;

  /// The root path exactly as given (minus a trailing slash); all entry paths
  /// are built from it, symlinks are not resolved.
  final String root;
  final IndexDb db;
  final String thumbsDir;
  final PdfTextExtractor pdfText;

  /// Test/diagnostic hook called once per extraction step per file.
  final void Function(String path, ExtractEvent event)? onExtract;

  /// Renders `.scad` files to STL for their thumbnails. Null, or not
  /// [ScadRenderService.available], leaves `.scad` files unrendered.
  final ScadRenderService? scad;

  final _scadQueue = <String, _ScadJob>{};
  final _scadRunning = <String, _ScadJob>{};
  final _scadWaiters = <Completer<void>>[];
  int _scadActive = 0;

  Map<String, bool> _overrides;
  Map<String, FolderRole>? _lastRoles;
  Map<String, FolderInfo>? _lastInfo;
  final _changes = StreamController<void>.broadcast();
  Future<void> _tail = Future.value();
  bool _disposed = false;
  final Map<String, Future<ScanStats>> _queued = {};

  /// Fires after every scan/refresh/override change that changed the index.
  Stream<void> get changes => _changes.stream;

  /// Replaces the project overrides and recomputes roles (queued behind any
  /// running scan).
  void setOverrides(Map<String, bool> o) {
    _overrides = o;
    _enqueue('roles', () async {
      if (_finish(false)) _changes.add(null);
      return const ScanStats();
    }).ignore();
  }

  /// Syncs the whole tree. Concurrent calls are serialized: while one runs,
  /// further calls share a single queued follow-up.
  Future<ScanStats> scan() => _enqueue('scan', () => _sync(null));

  /// Syncs only [folder]'s direct children. New subfolders are scanned
  /// completely, removed ones deleted with their tree, existing subfolders
  /// are not descended into.
  ///
  /// [folder] must be [root] or inside it (a trailing slash is ignored);
  /// otherwise an [ArgumentError] is thrown.
  Future<ScanStats> refreshFolder(String folder) {
    while (folder.length > 1 && folder.endsWith('/')) {
      folder = folder.substring(0, folder.length - 1);
    }
    if (folder != root && !folder.startsWith('$root/')) {
      throw ArgumentError.value(folder, 'folder', 'is outside the root');
    }
    final normalized = folder;
    return _enqueue('refresh:$normalized', () => _sync(normalized));
  }

  Future<ScanStats> _enqueue(String key, Future<ScanStats> Function() job) {
    final existing = _queued[key];
    if (existing != null) return existing;
    final f = _tail.then((_) {
      _queued.remove(key);
      if (_disposed) return Future.value(const ScanStats());
      return job();
    });
    _queued[key] = f;
    _tail = f.then((_) {}, onError: (_) {});
    return f;
  }

  // ---------------------------------------------------------------- walking

  /// Lists [dir] (non-recursive, async) skipping hidden names and links.
  /// Returns null when the directory cannot be read.
  Future<List<_Found>?> _listDir(String dir) async {
    try {
      final entities = <FileSystemEntity>[];
      await for (final e in Directory(dir).list(followLinks: false)) {
        if (isHiddenName(p.basename(e.path))) continue;
        if (e is File || e is Directory) entities.add(e);
      }
      final stats = await Future.wait([for (final e in entities) e.stat()]);
      return [
        for (var i = 0; i < entities.length; i++)
          if (stats[i].type != FileSystemEntityType.notFound)
            _Found(
              '$dir/${p.basename(entities[i].path)}',
              dir,
              entities[i] is Directory,
              entities[i] is Directory ? 0 : stats[i].size,
              stats[i].modified.millisecondsSinceEpoch,
            ),
      ];
    } on FileSystemException {
      return null;
    }
  }

  /// Walks [dir] recursively. Directories that cannot be read are added to
  /// [unreadable]. Hidden subtrees are never entered.
  Future<void> _walk(
    String dir,
    List<_Found> out,
    Set<String> unreadable,
  ) async {
    final items = await _listDir(dir);
    if (items == null) {
      unreadable.add(dir);
      return;
    }
    for (final f in items) {
      out.add(f);
      if (f.isDir) await _walk(f.path, out, unreadable);
    }
  }

  // ------------------------------------------------------------------- sync

  Future<ScanStats> _sync(String? folder) async {
    final found = <_Found>[];
    final unreadable = <String>{};
    final Map<String, (int, int)> known;
    final Map<String, FileKind> knownKinds;
    final Set<String> knownFolders;
    final isRefresh = folder != null;

    if (!isRefresh) {
      if (!Directory(root).existsSync()) {
        throw FileSystemException('Root folder not found', root);
      }
      await _walk(root, found, unreadable);
      if (_disposed) return const ScanStats();
      known = db.fingerprints();
      knownKinds = db.kinds();
      knownFolders = {
        for (final e in db.descendants(root, kinds: {FileKind.folder})) e.path,
      };
    } else {
      if (folder != root && !Directory(folder).existsSync()) {
        // The folder itself is gone.
        return _removeOnly(folder);
      }
      final direct = await _listDir(folder);
      if (_disposed) return const ScanStats();
      if (direct == null) return const ScanStats(failed: 1);
      final kids = db.children(folder);
      known = {for (final c in kids) c.path: (c.size, c.mtimeMs)};
      knownKinds = {for (final c in kids) c.path: c.kind};
      knownFolders = {
        for (final c in kids)
          if (c.kind == FileKind.folder) c.path,
      };
      if (folder != root && db.get(folder) == null) {
        // Unknown folder: index it like a new subfolder.
        final st = await Directory(folder).stat();
        found.add(
          _Found(
            folder,
            p.dirname(folder),
            true,
            0,
            st.modified.millisecondsSinceEpoch,
          ),
        );
        await _walk(folder, found, unreadable);
      } else {
        for (final f in direct) {
          found.add(f);
          if (f.isDir &&
              (!known.containsKey(f.path) || !knownFolders.contains(f.path))) {
            await _walk(f.path, found, unreadable);
          }
        }
      }
    }

    if (_disposed) return const ScanStats();

    // A path whose kind flipped (file <-> folder) is removed and re-added.
    final replaced = <String>{
      for (final f in found)
        if (known.containsKey(f.path) &&
            f.isDir != knownFolders.contains(f.path))
          f.path,
    };

    // What to remove.
    final foundPaths = {for (final f in found) f.path};
    final gone = <String>{
      for (final path in known.keys)
        if (!foundPaths.contains(path) &&
            !unreadable.any((u) => path.startsWith('$u/')))
          path,
      ...replaced,
    };
    final removeTops = [
      for (final path in gone)
        if (!gone.contains(p.dirname(path))) path,
    ];
    var removed = 0;
    for (final top in removeTops) {
      removed += 1 + db.descendants(top).length;
    }

    // What to (re)extract.
    var added = 0, updated = 0;
    final newDirs = <_Found>[];
    final changedFiles = <(_Found, bool)>[];
    for (final f in found) {
      final fp = replaced.contains(f.path) ? null : known[f.path];
      if (f.isDir) {
        if (fp == null) newDirs.add(f);
      } else if (fp == null) {
        changedFiles.add((f, true));
      } else if (fp.$1 != f.size ||
          fp.$2 != f.mtimeMs ||
          knownKinds[f.path] != kindForPath(f.path)) {
        // A stored kind that no longer matches the extension (e.g. .scad
        // files indexed as "other" by an older version) counts as changed.
        changedFiles.add((f, false));
      }
    }

    // A sidecar that changed or vanished changes its sibling scad's default
    // render, so that scad is extracted again (its thumbnail key includes the
    // sidecar stamp).
    final queuedPaths = {for (final c in changedFiles) c.$1.path};
    final foundByPath = {for (final f in found) f.path: f};
    for (final json in [...queuedPaths, ...gone]) {
      if (!json.endsWith('.json')) continue;
      final scadPath = '${json.substring(0, json.length - 5)}.scad';
      final sibling = foundByPath[scadPath];
      if (sibling != null && !sibling.isDir && queuedPaths.add(scadPath)) {
        changedFiles.add((sibling, false));
      }
    }

    if (_disposed) return const ScanStats();

    var failed = unreadable.length;
    for (final c in changedFiles) {
      c.$2 ? added++ : updated++;
    }
    added += newDirs.length;

    // Phase 1: structure. New folders and new files (without thumbnail or
    // text) are visible right away. A new file gets a placeholder mtime of 0
    // so that, if the app quits before its extraction is committed, the next
    // scan sees a changed fingerprint and extracts it again.
    var foldersChanged = false;
    db.transaction(() {
      for (final top in removeTops) {
        db.deleteTree(top);
      }
      for (final d in newDirs) {
        db.upsert(_record(d, FileKind.folder));
      }
      for (final c in changedFiles) {
        if (c.$2) db.upsert(_record(c.$1, kindForPath(c.$1.path), mtimeMs: 0));
      }
      foldersChanged = _finish(added > 0 || removed > 0 || _lastRoles == null);
    });
    if (added > 0 || removed > 0 || foldersChanged) _changes.add(null);

    // Phase 2: extraction in batches, each committed (and announced) on its
    // own, so thumbnails and text appear progressively.
    for (var start = 0; start < changedFiles.length; start += _batchSize) {
      final batch = changedFiles.sublist(
        start,
        math.min(start + _batchSize, changedFiles.length),
      );
      final results = await _extractAll([for (final c in batch) c.$1]);
      if (_disposed) {
        return ScanStats(
          added: added,
          updated: updated,
          removed: removed,
          failed: failed,
        );
      }
      for (final r in results) {
        if (r.failed) failed++;
      }
      db.transaction(() {
        for (var i = 0; i < batch.length; i++) {
          final f = batch[i].$1;
          final r = results[i];
          db.upsert(
            _record(
              f,
              kindForPath(f.path),
              text: r.text,
              thumb: r.thumbPath,
              mtimeMs: r.retry ? 0 : null,
            ),
          );
        }
        _finish(false);
      });
      _changes.add(null);
      for (var i = 0; i < batch.length; i++) {
        if (results[i].pendingScad) _queueScad(batch[i].$1);
      }
    }

    return ScanStats(
      added: added,
      updated: updated,
      removed: removed,
      failed: failed,
    );
  }

  ScanStats _removeOnly(String folder) {
    var removed = 0;
    if (db.get(folder) != null) {
      removed = 1 + db.descendants(folder).length;
      db.transaction(() {
        db.deleteTree(folder);
        _finish(true);
      });
      _changes.add(null);
    }
    return ScanStats(removed: removed);
  }

  EntryRecord _record(
    _Found f,
    FileKind kind, {
    String text = '',
    String? thumb,
    int? mtimeMs,
  }) => EntryRecord(
    path: f.path,
    parent: f.parent,
    name: f.name,
    kind: kind,
    size: f.size,
    mtimeMs: mtimeMs ?? f.mtimeMs,
    text: text,
    thumbPath: thumb,
  );

  // ------------------------------------------------- roles + folder thumbs

  /// Rebuilds the folder tree from the DB, recomputes roles (when
  /// [rolesDirty] or they differ) and folder thumbnails. Returns whether
  /// roles or any folder thumbnail changed.
  bool _finish(bool rolesDirty) {
    final all = db.descendants(root);
    final byParent = <String, List<FolderNode>>{};
    final folderPaths = <String>[];
    final modelCount = <String, int>{};
    for (final e in all) {
      if (e.kind == FileKind.folder) {
        folderPaths.add(e.path);
      } else if (isModelEntry(e)) {
        modelCount[e.parent] = (modelCount[e.parent] ?? 0) + 1;
      }
    }
    // Build nodes bottom-up so children lists are final before use.
    folderPaths.sort((a, b) => b.length.compareTo(a.length));
    final nodes = <String, FolderNode>{};
    for (final path in [...folderPaths, root]) {
      nodes[path] = FolderNode(
        path,
        children: byParent[path] ?? [],
        directModelCount: modelCount[path] ?? 0,
      );
      byParent.putIfAbsent(p.dirname(path), () => []).add(nodes[path]!);
    }
    final roles = detectRoles(nodes[root]!, overrides: _overrides);

    var changed = false;
    final previous = _lastRoles;
    if (rolesDirty || previous == null || !_sameRoles(previous, roles)) {
      if (previous == null || !_sameRoles(previous, roles)) changed = true;
      db.setRoles(roles);
      _lastRoles = roles;
    }

    // Folder thumbnails. Subtrees are contiguous in path order.
    final entries = [...all]..sort((a, b) => a.path.compareTo(b.path));
    final thumbs = <String, String?>{};
    for (final f in all) {
      if (f.kind != FileKind.folder) continue;
      final role = roles[f.path];
      final want = (role == FolderRole.project || role == FolderRole.category)
          ? _pickThumb(entries, f.path)
          : null;
      thumbs[f.path] = want;
      if (want != f.thumbPath) {
        db.upsert(
          EntryRecord(
            path: f.path,
            parent: f.parent,
            name: f.name,
            kind: f.kind,
            size: f.size,
            mtimeMs: f.mtimeMs,
            thumbPath: want,
          ),
        );
        changed = true;
      }
    }

    // Folder info (mosaic, newest mtime, project count). The root is never
    // shown as a card, so it gets no row.
    final infos = computeFolderInfo(all, roles, thumbs)..remove(root);
    final last = _lastInfo ??= db.folderInfos();
    final changedInfos = <String, FolderInfo>{
      for (final e in infos.entries)
        if (last[e.key] != e.value) e.key: e.value,
    };
    final removedInfos = [
      for (final k in last.keys)
        if (!infos.containsKey(k)) k,
    ];
    if (changedInfos.isNotEmpty || removedInfos.isNotEmpty) {
      db.putFolderInfos(changedInfos, removedInfos);
      _lastInfo = infos;
      changed = true;
    }
    return changed;
  }

  static bool _sameRoles(Map<String, FolderRole> a, Map<String, FolderRole> b) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (b[e.key] != e.value) return false;
    }
    return true;
  }

  /// Thumbnail order: image named *preview_featured*, any other image, first
  /// 3MF thumbnail, first STL render. [sorted] is ordered by path.
  String? _pickThumb(List<EntryRecord> sorted, String folder) {
    final prefix = '$folder/';
    var lo = 0, hi = sorted.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (sorted[mid].path.compareTo(prefix) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    String? best;
    var bestRank = 99;
    for (var i = lo; i < sorted.length; i++) {
      final e = sorted[i];
      if (!e.path.startsWith(prefix)) break;
      final thumb = e.thumbPath;
      if (thumb == null) continue;
      final rank = thumbRank(e);
      if (rank < bestRank) {
        bestRank = rank;
        best = thumb;
        if (rank == 0) break;
      }
    }
    return best;
  }

  // ------------------------------------------------------------- extraction

  String _thumbFile(_Found f) {
    // A scad's render depends on its folder (includes, sidecar), so its key
    // uses the full path; other kinds use the name so a moved file is not
    // rendered again.
    final isScad = kindForPath(f.path) == FileKind.scad && scad != null;
    final id = isScad ? f.path : f.name;
    final stamp = isScad
        ? '|${scad!.sidecarStamp(f.path, remembered: db.scadSet(f.path))}'
        : '';
    final key = sha1
        .convert(utf8.encode('$id|${f.size}|${f.mtimeMs}$stamp'))
        .toString();
    return '$thumbsDir/$key.png';
  }

  Future<List<_Extracted>> _extractAll(List<_Found> files) async {
    final results = List<_Extracted>.filled(files.length, _Extracted());
    if (files.isEmpty) return results;
    Directory(thumbsDir).createSync(recursive: true);
    var next = 0;
    Future<void> worker() async {
      while (next < files.length) {
        final i = next++;
        results[i] = await _extractOne(files[i]);
      }
    }

    await Future.wait([
      for (var i = 0; i < _workers && i < files.length; i++) worker(),
    ]);
    return results;
  }

  Future<_Extracted> _extractOne(_Found f) async {
    final kind = kindForPath(f.path);
    try {
      switch (kind) {
        case FileKind.stl:
        case FileKind.image:
        case FileKind.threeMf:
          final thumb = _thumbFile(f);
          final hit = File(thumb).existsSync();
          if (hit) onExtract?.call(f.path, ExtractEvent.thumbnailCacheHit);
          if (kind != FileKind.threeMf && hit) {
            return _Extracted(thumbPath: thumb);
          }
          onExtract?.call(f.path, ExtractEvent.parsed);
          final path = f.path;
          final render = !hit;
          final r = await Isolate.run(
            () => _extractFile(path, kind, render ? thumb : null),
          );
          return _Extracted(
            text: r.text,
            thumbPath: (hit || r.wroteThumb) ? thumb : null,
          );
        case FileKind.text:
        case FileKind.markdown:
          onExtract?.call(f.path, ExtractEvent.parsed);
          final path = f.path;
          final r = await Isolate.run(() => _extractFile(path, kind, null));
          return _Extracted(text: r.text);
        case FileKind.pdf:
          onExtract?.call(f.path, ExtractEvent.parsed);
          return _Extracted(text: _cap(await pdfText(f.path)));
        case FileKind.scad:
          final renderer = scad;
          if (renderer == null) return _Extracted();
          // OpenSCAD may work on a later run (e.g. after an app update).
          if (!renderer.available) return _Extracted(retry: true);
          final thumb = _thumbFile(f);
          if (File(thumb).existsSync()) {
            onExtract?.call(f.path, ExtractEvent.thumbnailCacheHit);
            return _Extracted(thumbPath: thumb);
          }
          // Not rendered here: a render can take minutes and must not hold
          // the extract workers or the scan queue. The record keeps its
          // current thumbnail until the scad lane replaces it.
          return _Extracted(
            thumbPath: db.get(f.path)?.thumbPath,
            pendingScad: true,
          );
        case FileKind.folder:
        case FileKind.other:
          return _Extracted();
      }
    } catch (_) {
      return _Extracted(failed: true);
    }
  }

  // -------------------------------------------------------------- scad lane

  /// Completes when no `.scad` render is queued or running. Renders run
  /// outside the scan queue, so [scan] and [refreshFolder] do not wait for
  /// them; their results land as separate index changes.
  Future<void> scadIdle() {
    if (_scadIdleNow) return Future.value();
    final c = Completer<void>();
    _scadWaiters.add(c);
    return c.future;
  }

  bool get _scadIdleNow => _scadQueue.isEmpty && _scadActive == 0;

  /// Queues [path]'s default render on the scad lane again (e.g. after an
  /// earlier render timed out). The result is committed under the same rules
  /// as a scan's: only while the record still matches. Does nothing for a
  /// path that is not an indexed `.scad`.
  void requeueScad(String path) {
    final rec = db.get(path);
    if (rec == null || rec.kind != FileKind.scad) return;
    _queueScad(_Found(rec.path, rec.parent, false, rec.size, rec.mtimeMs));
  }

  void _queueScad(_Found f) {
    final renderer = scad;
    if (_disposed || renderer == null || !renderer.available) return;
    final remembered = db.scadSet(f.path);
    final job = _ScadJob(
      f,
      _thumbFile(f),
      renderer.sidecarStamp(f.path, remembered: remembered),
      remembered,
    );
    if (_scadRunning[f.path]?.thumb == job.thumb) return; // already rendering
    _scadQueue[f.path] = job; // a newer fingerprint supersedes a pending one
    _pumpScad();
  }

  void _pumpScad() {
    while (!_disposed && _scadActive < _scadLimit && _scadQueue.isNotEmpty) {
      final path = _scadQueue.keys.first;
      final job = _scadQueue.remove(path)!;
      _scadRunning[path] = job;
      _scadActive++;
      _runScad(job).whenComplete(() {
        if (identical(_scadRunning[path], job)) _scadRunning.remove(path);
        _scadActive--;
        _pumpScad();
      });
    }
    if (_disposed) _scadQueue.clear();
    if (_scadIdleNow) {
      for (final c in _scadWaiters) {
        if (!c.isCompleted) c.complete();
      }
      _scadWaiters.clear();
    }
  }

  Future<void> _runScad(_ScadJob job) async {
    final f = job.file;
    try {
      final result = await scad!.renderDefault(
        f.path,
        remembered: job.remembered,
      );
      if (_disposed) return;
      String? thumb;
      switch (result) {
        case ScadOk(:final stlPath):
          onExtract?.call(f.path, ExtractEvent.parsed);
          final wrote = await _renderStlThumb(stlPath, job.thumb);
          thumb = wrote ? job.thumb : null;
        case ScadEmpty() || ScadError():
          thumb = null; // no geometry: the file is not a model
        case ScadCancelled() || ScadUnavailable():
          return;
      }
      if (_disposed) return;
      // Only commit while the record and sidecar are still what was rendered.
      final cur = db.get(f.path);
      if (cur == null ||
          cur.size != f.size ||
          cur.mtimeMs != f.mtimeMs ||
          scad!.sidecarStamp(f.path, remembered: job.remembered) != job.stamp ||
          // A newer pick supersedes this render even if it is still running.
          db.scadSet(f.path) != job.remembered ||
          cur.thumbPath == thumb) {
        return;
      }
      db.transaction(() {
        db.upsert(
          EntryRecord(
            path: cur.path,
            parent: cur.parent,
            name: cur.name,
            kind: cur.kind,
            size: cur.size,
            mtimeMs: cur.mtimeMs,
            text: cur.text,
            thumbPath: thumb,
          ),
        );
        _finish(false);
      });
      _changes.add(null);
    } catch (_) {
      // A failed render or thumbnail leaves the record as it is.
    }
  }

  /// Static so the isolate closure captures nothing from the [Indexer].
  static Future<bool> _renderStlThumb(String stlPath, String thumb) async {
    final r = await Isolate.run(
      () => _extractFile(stlPath, FileKind.stl, thumb),
    );
    return r.wroteThumb;
  }

  static String _cap(String s) =>
      s.length > _textCapBytes ? s.substring(0, _textCapBytes) : s;

  /// Stops quietly: in-flight and queued jobs return without touching the db
  /// once their current await completes, so the db may be closed right after.
  void dispose() {
    _disposed = true;
    _scadQueue.clear();
    for (final c in _scadWaiters) {
      if (!c.isCompleted) c.complete();
    }
    _scadWaiters.clear();
    _changes.close();
  }
}

class _FileResult {
  const _FileResult(this.text, this.wroteThumb);
  final String text;
  final bool wroteThumb;
}

/// Runs inside a worker isolate. Reads the file itself so large models never
/// cross isolate boundaries; returns only small results. [thumbFile] is the
/// target for a rendered thumbnail, or null when none should be written.
_FileResult _extractFile(String path, FileKind kind, String? thumbFile) {
  switch (kind) {
    case FileKind.text:
    case FileKind.markdown:
      final raf = File(path).openSync();
      try {
        final bytes = raf.readSync(_textCapBytes);
        return _FileResult(utf8.decode(bytes, allowMalformed: true), false);
      } finally {
        raf.closeSync();
      }
    case FileKind.stl:
      if (thumbFile == null) return const _FileResult('', false);
      final mesh = parseStl(File(path).readAsBytesSync());
      _writeThumb(thumbFile, renderMeshThumbnail(mesh));
      return const _FileResult('', true);
    case FileKind.image:
      if (thumbFile == null) return const _FileResult('', false);
      _writeThumb(thumbFile, downscaleImage(File(path).readAsBytesSync()));
      return const _FileResult('', true);
    case FileKind.threeMf:
      final bytes = File(path).readAsBytesSync();
      final info = readThreeMf(bytes);
      final text = [...info.metadata.values, ...info.objectNames].join(' ');
      if (thumbFile == null) return _FileResult(text, false);
      Uint8List? png;
      final embedded = info.thumbnail;
      if (embedded != null) {
        try {
          png = downscaleImage(embedded);
        } on FormatException {
          png = null; // fall back to rendering the mesh
        }
      }
      if (png == null) {
        final mesh = readThreeMfMesh(bytes);
        if (mesh.triangleCount > 0) png = renderMeshThumbnail(mesh);
      }
      if (png == null) return _FileResult(text, false);
      _writeThumb(thumbFile, png);
      return _FileResult(text, true);
    case FileKind.folder:
    case FileKind.pdf:
    case FileKind.other:
    case FileKind.scad:
      return const _FileResult('', false);
  }
}

void _writeThumb(String file, Uint8List png) {
  final tmp = '$file.${Isolate.current.hashCode}.tmp';
  File(tmp).writeAsBytesSync(png);
  File(tmp).renameSync(file);
}
