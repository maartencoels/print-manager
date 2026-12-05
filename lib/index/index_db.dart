import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../core/file_kind.dart';
import '../library/project_detection.dart';
import 'folder_info.dart';
import 'records.dart';

const _kindCodes = {
  FileKind.folder: 0,
  FileKind.stl: 1,
  FileKind.threeMf: 2,
  FileKind.image: 3,
  FileKind.pdf: 4,
  FileKind.text: 5,
  FileKind.markdown: 6,
  FileKind.other: 7,
  FileKind.scad: 8,
};
const _roleCodes = {
  FolderRole.project: 0,
  FolderRole.category: 1,
  FolderRole.part: 2,
  FolderRole.plain: 3,
};

FileKind _kindFrom(int code) => _kindCodes.entries
    .firstWhere(
      (e) => e.value == code,
      orElse: () => const MapEntry(FileKind.other, 7),
    )
    .key;
FolderRole _roleFrom(int code) => _roleCodes.entries
    .firstWhere(
      (e) => e.value == code,
      orElse: () => const MapEntry(FolderRole.plain, 3),
    )
    .key;

const _cols = 'path, parent, name, kind, size, mtime, thumb';

/// SQLite + FTS5 store of the collection. Disposable cache.
class IndexDb {
  IndexDb.open(String file, {String? root}) : this._(sqlite3.open(file), root);
  IndexDb.memory({String? root}) : this._(sqlite3.openInMemory(), root);

  IndexDb._(this._db, this._root) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS entries(
        path TEXT PRIMARY KEY, parent TEXT NOT NULL, name TEXT NOT NULL,
        kind INTEGER NOT NULL, size INTEGER NOT NULL, mtime INTEGER NOT NULL,
        thumb TEXT, project TEXT);
      CREATE INDEX IF NOT EXISTS entries_parent ON entries(parent);
      CREATE TABLE IF NOT EXISTS roles(path TEXT PRIMARY KEY, role INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS folder_info(
        path TEXT PRIMARY KEY, mosaic TEXT NOT NULL,
        newest INTEGER NOT NULL, projects INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS scad_sets(
        path TEXT PRIMARY KEY, set_name TEXT NOT NULL);
      CREATE VIRTUAL TABLE IF NOT EXISTS entries_fts USING fts5(
        name, segments, body, tokenize='unicode61 remove_diacritics 2');
    ''');
    _loadRoles();
    _loadFolderInfos();
  }

  final Database _db;
  final String? _root;
  final Map<String, FolderRole> _roles = {};
  final Map<String, FolderInfo> _folderInfos = {};
  int _txDepth = 0;

  void _loadRoles() {
    _roles.clear();
    for (final r in _db.select('SELECT path, role FROM roles')) {
      _roles[r['path'] as String] = _roleFrom(r['role'] as int);
    }
  }

  void _loadFolderInfos() {
    _folderInfos.clear();
    for (final r in _db.select(
      'SELECT path, mosaic, newest, projects FROM folder_info',
    )) {
      _folderInfos[r['path'] as String] = FolderInfo(
        mosaic: (jsonDecode(r['mosaic'] as String) as List).cast<String>(),
        newestMs: r['newest'] as int,
        projectCount: r['projects'] as int,
      );
    }
  }

  /// Runs [body] in one transaction (nested calls join the outer one).
  void transaction(void Function() body) {
    if (_txDepth > 0) return body();
    _db.execute('BEGIN');
    _txDepth++;
    try {
      body();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    } finally {
      _txDepth--;
    }
  }

  String _segments(String path) {
    var rel = path;
    final root = _root;
    if (root != null) {
      if (path == root) {
        rel = '';
      } else if (path.startsWith('$root/')) {
        rel = path.substring(root.length + 1);
      }
    }
    return rel.replaceAll('/', ' ');
  }

  void upsert(EntryRecord e) {
    transaction(() {
      final existing = _db.select('SELECT rowid FROM entries WHERE path = ?', [
        e.path,
      ]);
      final project = projectOf(e.path, _roles);
      final args = [
        e.path,
        e.parent,
        e.name,
        _kindCodes[e.kind],
        e.size,
        e.mtimeMs,
        e.thumbPath,
        project,
      ];
      int rowid;
      if (existing.isEmpty) {
        _db.execute(
          'INSERT INTO entries(path, parent, name, kind, size, mtime, thumb, project) '
          'VALUES (?,?,?,?,?,?,?,?)',
          args,
        );
        rowid = _db.lastInsertRowId;
      } else {
        rowid = existing.first['rowid'] as int;
        _db.execute('DELETE FROM entries_fts WHERE rowid = ?', [rowid]);
        _db.execute(
          'UPDATE entries SET parent=?2, name=?3, kind=?4, size=?5, mtime=?6, '
          'thumb=?7, project=?8 WHERE rowid=?9',
          [...args, rowid],
        );
      }
      _db.execute(
        'INSERT INTO entries_fts(rowid, name, segments, body) VALUES (?,?,?,?)',
        [rowid, e.name, _segments(e.path), e.text],
      );
    });
  }

  // Everything under `path/`: '0' is the character right after '/'.
  static const _subtree = 'path >= ?1 || \'/\' AND path < ?1 || \'0\'';

  void deleteTree(String path) {
    transaction(() {
      const where = 'path = ?1 OR ($_subtree)';
      _db.execute(
        'DELETE FROM entries_fts WHERE rowid IN '
        '(SELECT rowid FROM entries WHERE $where)',
        [path],
      );
      _db.execute('DELETE FROM entries WHERE $where', [path]);
      _db.execute('DELETE FROM folder_info WHERE $where', [path]);
      _db.execute('DELETE FROM scad_sets WHERE $where', [path]);
      _folderInfos.removeWhere((p, _) => p == path || p.startsWith('$path/'));
    });
  }

  /// The parameter set last selected for the `.scad` at [path], if any.
  String? scadSet(String path) {
    final rows = _db.select(
      'SELECT set_name FROM scad_sets WHERE path = ?',
      [path],
    );
    return rows.isEmpty ? null : rows.first['set_name'] as String;
  }

  /// Remembers [name] as [path]'s selected set; null forgets it.
  void setScadSet(String path, String? name) {
    if (name == null) {
      _db.execute('DELETE FROM scad_sets WHERE path = ?', [path]);
    } else {
      _db.execute(
        'INSERT OR REPLACE INTO scad_sets(path, set_name) VALUES(?, ?)',
        [path, name],
      );
    }
  }

  EntryRecord _record(Row r, {String text = ''}) => EntryRecord(
    path: r['path'] as String,
    parent: r['parent'] as String,
    name: r['name'] as String,
    kind: _kindFrom(r['kind'] as int),
    size: r['size'] as int,
    mtimeMs: r['mtime'] as int,
    thumbPath: r['thumb'] as String?,
    text: text,
  );

  EntryRecord? get(String path) {
    final rows = _db.select(
      'SELECT rowid AS id, $_cols FROM entries WHERE path = ?',
      [path],
    );
    if (rows.isEmpty) return null;
    final body = _db.select('SELECT body FROM entries_fts WHERE rowid = ?', [
      rows.first['id'],
    ]);
    return _record(
      rows.first,
      text: body.isEmpty ? '' : body.first['body'] as String,
    );
  }

  Map<String, (int size, int mtimeMs)> fingerprints() => {
    for (final r in _db.select('SELECT path, size, mtime FROM entries'))
      r['path'] as String: (r['size'] as int, r['mtime'] as int),
  };

  /// Stored kind per path, to notice files whose kind classification changed
  /// since they were indexed.
  Map<String, FileKind> kinds() => {
    for (final r in _db.select('SELECT path, kind FROM entries'))
      r['path'] as String: _kindFrom(r['kind'] as int),
  };

  List<EntryRecord> children(String folder) => [
    for (final r in _db.select('SELECT $_cols FROM entries WHERE parent = ?', [
      folder,
    ]))
      _record(r),
  ];

  List<EntryRecord> descendants(String folder, {Set<FileKind>? kinds}) => [
    for (final r in _db.select('SELECT $_cols FROM entries WHERE $_subtree', [
      folder,
    ]))
      if (kinds == null || kinds.contains(_kindFrom(r['kind'] as int)))
        _record(r),
  ];

  /// Replaces all roles and recomputes `entries.project` for every entry.
  void setRoles(Map<String, FolderRole> roles) {
    transaction(() {
      _db.execute('DELETE FROM roles');
      final ins = _db.prepare('INSERT INTO roles(path, role) VALUES (?,?)');
      for (final e in roles.entries) {
        ins.execute([e.key, _roleCodes[e.value]]);
      }
      ins.close();
      _roles
        ..clear()
        ..addAll(roles);
      final upd = _db.prepare('UPDATE entries SET project = ? WHERE path = ?');
      for (final r in _db.select('SELECT path FROM entries')) {
        final path = r['path'] as String;
        upd.execute([projectOf(path, roles), path]);
      }
      upd.close();
    });
  }

  Map<String, FolderInfo> folderInfos() => Map.unmodifiable(_folderInfos);

  FolderInfo? folderInfo(String path) => _folderInfos[path];

  /// Upserts [changed] and deletes [removed] in one transaction.
  void putFolderInfos(
    Map<String, FolderInfo> changed,
    Iterable<String> removed,
  ) {
    final gone = removed.toList();
    transaction(() {
      final del = _db.prepare('DELETE FROM folder_info WHERE path = ?');
      for (final p in gone) {
        del.execute([p]);
      }
      del.close();
      final ins = _db.prepare(
        'INSERT OR REPLACE INTO folder_info(path, mosaic, newest, projects) '
        'VALUES (?,?,?,?)',
      );
      for (final e in changed.entries) {
        ins.execute([
          e.key,
          jsonEncode(e.value.mosaic),
          e.value.newestMs,
          e.value.projectCount,
        ]);
      }
      ins.close();
      gone.forEach(_folderInfos.remove);
      _folderInfos.addAll(changed);
    });
  }

  FolderRole roleOf(String folder) => _roles[folder] ?? FolderRole.plain;

  static String? _ftsQuery(String input) {
    final words = RegExp(r'[\p{L}\p{N}]+', unicode: true)
        .allMatches(input)
        .map((m) => '"${m[0]!.replaceAll('"', '""')}"*')
        .toList();
    return words.isEmpty ? null : words.join(' AND ');
  }

  List<SearchHit> search(String query, {int limit = 200}) {
    final q = _ftsQuery(query);
    if (q == null) return [];
    final rows = _db.select(
      'SELECT e.path AS path, e.project AS project, bm25(entries_fts) AS rank '
      'FROM entries_fts JOIN entries e ON e.rowid = entries_fts.rowid '
      'WHERE entries_fts MATCH ? ORDER BY rank',
      [q],
    );
    final groups = <String, (double, List<String>)>{};
    for (final r in rows) {
      final path = r['path'] as String;
      final key = (r['project'] as String?) ?? path;
      final rank = (r['rank'] as num).toDouble();
      final g = groups[key];
      if (g == null) {
        groups[key] = (rank, [path]);
      } else {
        g.$2.add(path);
      }
    }
    // Rows arrive best first, so insertion order is group rank order.
    return [
      for (final e in groups.entries.take(limit))
        SearchHit(path: e.key, matchedPaths: e.value.$2, rank: e.value.$1),
    ];
  }

  void close() => _db.close();
}
