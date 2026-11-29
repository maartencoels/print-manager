import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/file_kind.dart';
import '../index/index_db.dart';
import '../index/indexer.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import 'settings.dart';

enum GridFilter { models, images, documents, all }

/// Opens (or creates) the index and indexer for a root folder.
typedef OpenIndex = ({IndexDb db, Indexer indexer}) Function(String root);

Set<FileKind> kindsFor(GridFilter f) => switch (f) {
  GridFilter.models => {FileKind.stl, FileKind.threeMf},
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
  });

  final Settings settings;
  final File settingsFile;
  final OpenIndex openIndex;

  IndexDb? _db;
  Indexer? _indexer;
  StreamSubscription<void>? _sub;

  String? root;
  String? currentFolder;
  bool includeSubfolders = false;
  GridFilter filter = GridFilter.models;
  String? selectedPath;
  String query = '';

  int _running = 0;
  Object? lastError;
  bool _disposed = false;

  List<EntryRecord>? _gridCache;
  final Map<String, int> _counts = {};

  IndexDb? get db => _db;
  Indexer? get indexer => _indexer;
  bool get indexing => _running > 0;

  /// Opens the index for the persisted root (if any) and scans it.
  Future<void> start() async {
    final r = settings.rootPath;
    if (r != null) await _open(r);
  }

  Future<void> chooseRoot(String path) async {
    settings.rootPath = path;
    await settings.save(settingsFile);
    await _open(path);
  }

  Future<void> _open(String path) async {
    await _sub?.cancel();
    _indexer?.dispose();
    _db?.close();
    final handle = openIndex(path);
    _db = handle.db;
    _indexer = handle.indexer;
    if (settings.projectOverrides.isNotEmpty) {
      _indexer!.setOverrides(Map.of(settings.projectOverrides));
    }
    _sub = _indexer!.changes.listen((_) => _invalidate());
    root = path;
    currentFolder = path;
    selectedPath = null;
    query = '';
    _invalidate(notify: false);
    notifyListeners();
    await _track(_indexer!.scan());
  }

  Future<void> _track(Future<Object?> job) async {
    _running++;
    notifyListeners();
    try {
      await job;
    } catch (e) {
      lastError = e;
    } finally {
      _running--;
      if (!_disposed) _invalidate();
    }
  }

  void _invalidate({bool notify = true}) {
    _gridCache = null;
    _counts.clear();
    if (notify && !_disposed) notifyListeners();
  }

  Future<void> refreshAll() async {
    final i = _indexer;
    if (i != null) await _track(i.scan());
  }

  void openFolder(String path) {
    currentFolder = path;
    selectedPath = null;
    _gridCache = null;
    notifyListeners();
    final i = _indexer;
    if (i != null) {
      unawaited(_track(Future.sync(() => i.refreshFolder(path))));
    }
  }

  void select(String? path) {
    selectedPath = path;
    notifyListeners();
  }

  void setIncludeSubfolders(bool v) {
    includeSubfolders = v;
    _gridCache = null;
    notifyListeners();
  }

  void setFilter(GridFilter f) {
    filter = f;
    _gridCache = null;
    notifyListeners();
  }

  void setQuery(String q) {
    query = q;
    notifyListeners();
  }

  Future<void> setProjectOverride(String folder, bool? isProject) async {
    if (isProject == null) {
      settings.projectOverrides.remove(folder);
    } else {
      settings.projectOverrides[folder] = isProject;
    }
    await settings.save(settingsFile);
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
      out = _sorted(
        db
            .descendants(folder, kinds: kindsFor(filter))
            .where((e) => !_hidden(e) && e.kind != FileKind.folder),
      );
    } else {
      final all = db.children(folder).where((e) => !_hidden(e)).toList();
      out = [
        ..._sorted(all.where((e) => e.kind == FileKind.folder)),
        ..._sorted(all.where((e) => e.kind != FileKind.folder)),
      ];
    }
    return _gridCache = out;
  }

  bool _hidden(EntryRecord e) => isHiddenName(e.name);

  List<EntryRecord> _sorted(Iterable<EntryRecord> es) =>
      es.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  List<SearchHit> get searchResults =>
      query.trim().isEmpty ? const [] : (_db?.search(query) ?? const []);

  FolderRole roleOf(String folder) => _db?.roleOf(folder) ?? FolderRole.plain;

  /// Visible child folders for the tree; `part` folders belong to their project.
  List<EntryRecord> treeChildren(String folder) {
    final db = _db;
    if (db == null) return const [];
    return _sorted(
      db
          .children(folder)
          .where(
            (e) =>
                e.kind == FileKind.folder &&
                !_hidden(e) &&
                db.roleOf(e.path) != FolderRole.part,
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
    _sub?.cancel();
    _indexer?.dispose();
    _db?.close();
    super.dispose();
  }
}
