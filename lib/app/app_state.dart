import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/file_kind.dart';
import '../index/folder_info.dart';
import '../index/index_db.dart';
import '../index/indexer.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../organize/file_operations.dart';
import '../organize/operation_queue.dart';
import '../scad/openscad_renderer.dart';
import '../scad/scad_customizer.dart';
import 'settings.dart';

part 'organize_actions.dart';

enum GridFilter { models, images, documents, all }

/// Opens (or creates) the index and indexer for a root folder.
///
/// [previousRoot] is the root the app was using before (null on first use);
/// when it differs from [root] the factory must discard the old index.
typedef OpenIndex = ({IndexDb db, Indexer indexer}) Function(
  String root, {
  String? previousRoot,
});

Set<FileKind> kindsFor(GridFilter f) => switch (f) {
  GridFilter.models => {FileKind.stl, FileKind.threeMf, FileKind.scad},
  GridFilter.images => {FileKind.image},
  GridFilter.documents => {FileKind.pdf, FileKind.text, FileKind.markdown},
  GridFilter.all => {
    for (final k in FileKind.values)
      if (k != FileKind.folder) k,
  },
};

class AppState extends ChangeNotifier {
  AppState({
    required this.settings,
    required this.settingsFile,
    required this.openIndex,
    this.fileOpsFor,
    OperationQueue? queue,
    this.readPasteboard,
    this.writePasteboard,
    this.scad,
  }) : operations = queue ?? OperationQueue(),
       _ownsQueue = queue == null;

  final Settings settings;
  final File settingsFile;
  final OpenIndex openIndex;

  /// Builds the disk service for a root (recreated whenever the root changes).
  final FileOperations Function(String root)? fileOpsFor;

  /// File operations run here, one at a time.
  final OperationQueue operations;
  final bool _ownsQueue;
  final Future<List<String>> Function()? readPasteboard;
  final Future<void> Function(List<String>)? writePasteboard;

  /// The OpenSCAD renderer, if any.
  final ScadRenderService? scad;

  final Map<String, ScadCustomizer> _customizers = {};

  /// The Customize controller for [scadPath], created on first use and kept
  /// until the root changes.
  ScadCustomizer customizerFor(String scadPath) {
    final renderer = scad;
    if (renderer == null) throw StateError('No OpenSCAD renderer');
    return _customizers.putIfAbsent(
      scadPath,
      () => ScadCustomizer(
        scadPath: scadPath,
        renderer: renderer,
        copyInto: (f, d) => moveOrCopy([f], d, copy: true),
        refreshFolder: refreshFolderIndex,
      ),
    );
  }

  void _disposeCustomizers() {
    for (final c in _customizers.values) {
      c.dispose();
    }
    _customizers.clear();
  }

  /// Re-indexes [folder] in the background.
  void refreshFolderIndex(String folder) {
    final i = _indexer;
    if (i == null) return;
    unawaited(i.refreshFolder(folder).then((_) {}, onError: _fail));
  }

  /// Renders [scadPath]'s thumbnail again in the background (see
  /// [Indexer.requeueScad]).
  void requeueScad(String scadPath) => _indexer?.requeueScad(scadPath);

  /// The parameter set last selected for [scadPath], if any.
  String? rememberedScadSet(String scadPath) => _db?.scadSet(scadPath);

  /// Remembers [name] as [scadPath]'s selected set (null forgets it) and
  /// renders its thumbnail again.
  void rememberScadSet(String scadPath, String? name) {
    _db?.setScadSet(scadPath, name);
    requeueScad(scadPath);
  }

  /// Asks the user about name clashes (set by the UI). Without one, clashes
  /// keep both items.
  ClashResolver? clashResolver;

  FileOperations? _fileOps;

  /// The item whose card shows the inline rename field.
  String? renamingPath;

  void startRename(String path) {
    renamingPath = path;
    notifyListeners();
  }

  void endRename() {
    if (renamingPath == null) return;
    renamingPath = null;
    notifyListeners();
  }

  /// Whether the pasteboard held files at the last [refreshPasteboard].
  bool pasteboardHasFiles = false;

  Future<void> refreshPasteboard() async {
    final read = readPasteboard;
    var has = false;
    if (read != null) {
      try {
        has = (await read()).isNotEmpty;
      } catch (_) {}
    }
    if (_disposed || has == pasteboardHasFiles) return;
    pasteboardHasFiles = has;
    notifyListeners();
  }

  /// Message of the last operation that threw (see `OrganizeActions`).
  String? _lastOpError;

  IndexDb? _db;
  Indexer? _indexer;
  StreamSubscription<void>? _sub;

  String? root;
  String? currentFolder;
  bool includeSubfolders = false;
  GridFilter filter = GridFilter.models;
  final Set<String> _selection = {};
  String? _anchor;
  String query = '';

  String? _viewerPath;
  List<String> _viewerList = const [];

  int _running = 0;
  Object? lastError;
  bool _disposed = false;

  List<EntryRecord>? _gridCache;
  List<SearchHit>? _searchCache;
  String? _searchCacheQuery;
  final Map<String, int> _counts = {};
  final Map<String, List<EntryRecord>> _treeKids = {};

  IndexDb? get db => _db;
  Indexer? get indexer => _indexer;
  bool get indexing => _running > 0;

  /// Opens the index for the persisted root (if any) and scans it. Never
  /// throws; failures end up in [lastError].
  Future<void> start() async {
    final r = settings.rootPath;
    if (r == null) return;
    if (await _open(r, previousRoot: r)) unawaited(_scan());
  }

  /// Switches to [path]. Never throws; on failure the previous root stays
  /// active (or the state is empty if there was none) and [lastError] is set.
  Future<void> chooseRoot(String path) async {
    final previous = settings.rootPath;
    if (!await _open(path, previousRoot: previous)) return;
    settings.rootPath = path;
    try {
      await settings.save(settingsFile);
    } catch (e) {
      _fail(e);
    }
    unawaited(_scan());
  }

  void _fail(Object e) {
    lastError = e;
    debugPrint('Print Manager error: $e');
    if (!_disposed) notifyListeners();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Surfaces an error from outside the state (e.g. the preview server).
  void reportError(Object e) => _fail(e);

  void dismissError() {
    lastError = null;
    notifyListeners();
  }

  ({IndexDb db, Indexer indexer})? _tryOpen(String path, String? previousRoot) {
    try {
      return openIndex(path, previousRoot: previousRoot);
    } catch (e) {
      _fail(e);
      return null;
    }
  }

  void _release() {
    _disposeCustomizers();
    _sub?.cancel();
    _sub = null;
    try {
      _indexer?.dispose();
      _db?.close();
    } catch (e) {
      _fail(e);
    }
    _indexer = null;
    _db = null;
  }

  void _adopt(({IndexDb db, Indexer indexer}) handle, String path) {
    _db = handle.db;
    _indexer = handle.indexer;
    if (settings.projectOverrides.isNotEmpty) {
      _indexer!.setOverrides(Map.of(settings.projectOverrides));
    }
    _sub = _indexer!.changes.listen((_) => _invalidate());
    root = path;
    currentFolder = path;
    _fileOps = fileOpsFor?.call(path);
    _closeViewer();
    _clearSel();
    query = '';
    _invalidate(notify: false);
    notifyListeners();
  }

  /// Opens the index for [path] and swaps it in. Returns false (leaving the
  /// current root usable) if it could not be opened.
  Future<bool> _open(String path, {String? previousRoot}) async =>
      _openAndSwap(path, previousRoot);

  bool _openAndSwap(String path, String? previousRoot) {
    final oldRoot = root;
    if (_db != null && previousRoot != path) {
      // The old index file is about to be deleted by the factory, so the old
      // connection must be closed first; reopen the old root if that fails.
      _release();
      final h = _tryOpen(path, previousRoot);
      if (h != null) {
        _adopt(h, path);
        return true;
      }
      if (oldRoot != null) {
        final back = _tryOpen(oldRoot, oldRoot);
        if (back != null) {
          _adopt(back, oldRoot);
          unawaited(_scan());
        } else {
          root = currentFolder = null;
          _fileOps = null;
          _invalidate();
        }
      }
      return false;
    }
    final h = _tryOpen(path, previousRoot);
    if (h == null) return false;
    _release();
    _adopt(h, path);
    return true;
  }

  Future<void> _scan() {
    final i = _indexer;
    if (i == null) return Future.value();
    return _track(Future.sync(i.scan));
  }

  Future<void> _track(Future<Object?> job) async {
    _running++;
    notifyListeners();
    try {
      await job;
    } catch (e) {
      lastError = e;
      debugPrint('Print Manager error: $e');
    } finally {
      _running--;
      if (!_disposed) _invalidate();
    }
  }

  void _invalidate({bool notify = true}) {
    _gridCache = null;
    _searchCache = null;
    _counts.clear();
    _treeKids.clear();
    _pruneViewer();
    _pruneSelection();
    _keepViewerSelected();
    if (notify && !_disposed) notifyListeners();
  }

  Future<void> refreshAll() => _scan();

  void openFolder(String path) {
    _closeViewer();
    currentFolder = path;
    _clearSel();
    query = '';
    _gridCache = null;
    notifyListeners();
    final i = _indexer;
    if (i != null) {
      unawaited(_track(Future.sync(() => i.refreshFolder(path))));
    }
  }

  /// The model shown in the viewer, or null when it is closed.
  String? get viewerPath => _viewerPath;

  /// The models the viewer steps through (a snapshot taken on open).
  List<String> get viewerList => _viewerList;

  /// Position of [viewerPath] in [viewerList], or -1 when closed.
  int get viewerIndex =>
      _viewerPath == null ? -1 : _viewerList.indexOf(_viewerPath!);

  bool get viewerOpen => _viewerPath != null;

  /// Opens the viewer on [path], stepping through the models in [fromOrdered].
  void openViewer(String path, List<String> fromOrdered) {
    final db = _db;
    if (db == null) return;
    final models = [
      for (final p in fromOrdered)
        if (db.get(p) case final e? when isModelEntry(e)) p,
    ];
    if (!models.contains(path)) return;
    _viewerList = models;
    _viewerPath = path;
    select(path);
  }

  /// Moves to the previous (negative) or next model; stops at the ends.
  void viewerStep(int delta) {
    if (!viewerOpen) return;
    final i = (viewerIndex + delta).clamp(0, _viewerList.length - 1);
    _viewerPath = _viewerList[i];
    select(_viewerPath);
  }

  /// Closes the viewer; the selection stays on the model that was shown.
  void closeViewer() {
    if (!viewerOpen) return;
    _closeViewer();
    notifyListeners();
  }

  void _closeViewer() {
    _viewerPath = null;
    _viewerList = const [];
  }

  /// While the viewer is open the selection is exactly the shown model, so
  /// the details pane, toolbar and shortcuts act on it.
  void _keepViewerSelected() {
    final shown = _viewerPath;
    if (shown == null) return;
    if (_selection.length == 1 && _selection.first == shown) return;
    _clearSel();
    _selection.add(shown);
    _anchor = shown;
  }

  /// Drops vanished models from the viewer list; closes it (and clears the
  /// selection) when the shown model is gone.
  void _pruneViewer() {
    final db = _db, shown = _viewerPath;
    if (shown == null || db == null) return;
    try {
      if (db.get(shown) == null) {
        _closeViewer();
        _clearSel();
        return;
      }
      _viewerList = [
        for (final p in _viewerList)
          if (db.get(p) != null) p,
      ];
    } catch (_) {
      // index closed mid-swap
    }
  }

  /// What the details pane shows: the selection, else the open folder.
  String? get detailsPath => selectedPath ?? currentFolder;

  /// Drops selected paths that no longer exist in the index.
  void _pruneSelection() {
    final db = _db;
    if (_selection.isEmpty || db == null) return;
    try {
      _selection.removeWhere((p) => p != root && db.get(p) == null);
    } catch (_) {
      return; // index closed mid-swap
    }
    if (_anchor != null && !_selection.contains(_anchor)) _anchor = null;
  }

  bool isSelected(String path) => _selection.contains(path);

  void _clearSel() {
    _selection.clear();
    _anchor = null;
  }

  /// Selected paths in insertion order.
  Set<String> get selection => Set.unmodifiable(_selection);

  /// The single selected path, or null when nothing or several are selected.
  String? get selectedPath => _selection.length == 1 ? _selection.first : null;

  /// What toolbar actions operate on: the selection, else the open folder.
  List<String> get actionTargets =>
      _selection.isNotEmpty ? _selection.toList() : [?currentFolder];

  void select(String? path) {
    _clearSel();
    if (path != null) {
      _selection.add(path);
      _anchor = path;
    }
    notifyListeners();
  }

  void toggleSelect(String path) {
    if (!_selection.remove(path)) _selection.add(path);
    _anchor = path;
    notifyListeners();
  }

  void selectRange(String path, List<String> ordered) {
    final a = _anchor == null ? -1 : ordered.indexOf(_anchor!);
    final b = ordered.indexOf(path);
    if (a < 0 || b < 0) {
      select(path);
      return;
    }
    final lo = a < b ? a : b, hi = a < b ? b : a;
    _selection
      ..clear()
      ..addAll(ordered.sublist(lo, hi + 1));
    notifyListeners();
  }

  void selectAll(List<String> ordered) {
    _selection
      ..clear()
      ..addAll(ordered);
    _anchor = ordered.isEmpty ? null : ordered.last;
    notifyListeners();
  }

  void clearSelection() {
    _clearSel();
    notifyListeners();
  }

  void setIncludeSubfolders(bool v) {
    includeSubfolders = v;
    _clearSel();
    _gridCache = null;
    notifyListeners();
  }

  void setFilter(GridFilter f) {
    filter = f;
    _clearSel();
    _gridCache = null;
    notifyListeners();
  }

  void setQuery(String q) {
    query = q;
    _clearSel();
    _keepViewerSelected();
    notifyListeners();
  }

  /// Remembers pane widths (saved immediately; call on drag end).
  Future<void> setPaneWidths({double? tree, double? details}) async {
    if (tree != null) settings.treeWidth = tree;
    if (details != null) settings.detailsWidth = details;
    notifyListeners();
    try {
      await settings.save(settingsFile);
    } catch (e) {
      _fail(e);
    }
  }

  GridSort get gridSort => settings.gridSort;

  /// Changes the grid order (saved immediately); the selection is kept.
  Future<void> setGridSort(GridSort s) async {
    settings.gridSort = s;
    _gridCache = null;
    notifyListeners();
    try {
      await settings.save(settingsFile);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> setProjectOverride(String folder, bool? isProject) async {
    if (isProject == null) {
      settings.projectOverrides.remove(folder);
    } else {
      settings.projectOverrides[folder] = isProject;
    }
    try {
      await settings.save(settingsFile);
    } catch (e) {
      _fail(e);
    }
    _indexer?.setOverrides(Map.of(settings.projectOverrides));
  }

  List<EntryRecord> get gridEntries {
    final cached = _gridCache;
    if (cached != null) return cached;
    final db = _db;
    final folder = currentFolder;
    if (db == null || folder == null) return const [];
    final List<EntryRecord> out;
    if (includeSubfolders) {
      out = _gridSorted(
        db
            .descendants(folder, kinds: kindsFor(filter))
            .where((e) => !_hidden(e) && e.kind != FileKind.folder),
      );
    } else {
      final all = db.children(folder).where((e) => !_hidden(e)).toList();
      // Folders and projects together (as in Finder and the tree), then files.
      out = [
        ..._gridSorted(all.where((e) => e.kind == FileKind.folder)),
        ..._gridSorted(all.where((e) => e.kind != FileKind.folder)),
      ];
    }
    return _gridCache = out;
  }

  FolderInfo? folderInfo(String path) => _db?.folderInfo(path);

  bool _hidden(EntryRecord e) => isHiddenName(e.name);

  /// Name A to Z; the folder tree always uses this, whatever the grid sort.
  List<EntryRecord> _sortedByName(Iterable<EntryRecord> es) =>
      es.toList()..sort(_byName);

  static int _byName(EntryRecord a, EntryRecord b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  /// Orders one group of grid entries by [gridSort]; ties fall back to name.
  List<EntryRecord> _gridSorted(Iterable<EntryRecord> es) {
    final list = es.toList();
    switch (settings.gridSort) {
      case GridSort.nameAsc:
        return list..sort(_byName);
      case GridSort.nameDesc:
        return list..sort((a, b) => _byName(b, a));
      case GridSort.modifiedNewest:
      case GridSort.modifiedOldest:
        // Folder info is a DB lookup: read each key once, not per comparison.
        final key = {
          for (final e in list)
            e.path: e.kind == FileKind.folder
                ? (folderInfo(e.path)?.newestMs ?? e.mtimeMs)
                : e.mtimeMs,
        };
        final sign = settings.gridSort == GridSort.modifiedNewest ? -1 : 1;
        return list..sort((a, b) {
          final c = sign * key[a.path]!.compareTo(key[b.path]!);
          return c != 0 ? c : _byName(a, b);
        });
    }
  }

  /// Hits for [query], computed once per query until the index changes.
  List<SearchHit> get searchResults {
    final q = query.trim();
    final db = _db;
    if (q.isEmpty || db == null) return const [];
    if (_searchCacheQuery != q || _searchCache == null) {
      _searchCache = db.search(q);
      _searchCacheQuery = q;
    }
    return _searchCache!;
  }

  FolderRole roleOf(String folder) => _db?.roleOf(folder) ?? FolderRole.plain;

  /// Visible child folders for the tree; `part` folders belong to their project.
  List<EntryRecord> treeChildren(String folder) {
    final db = _db;
    if (db == null) return const [];
    return _treeKids.putIfAbsent(
      folder,
      () => _sortedByName(
        db
            .children(folder)
            .where(
              (e) =>
                  e.kind == FileKind.folder &&
                  !_hidden(e) &&
                  db.roleOf(e.path) != FolderRole.part,
            ),
      ),
    );
  }

  /// Number of non-folder, non-hidden descendants; cached until the next change.
  int fileCount(String folder) => _counts.putIfAbsent(
    folder,
    () =>
        _db
            ?.descendants(folder, kinds: kindsFor(GridFilter.all))
            .where((e) => !_hidden(e))
            .length ??
        0,
  );

  String? get currentFolderName =>
      currentFolder == null ? null : p.basename(currentFolder!);

  @override
  void dispose() {
    _disposed = true;
    _disposeCustomizers();
    _sub?.cancel();
    _indexer?.dispose();
    _db?.close();
    if (_ownsQueue) operations.dispose();
    super.dispose();
  }
}
