import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Order of folders/projects and files in the grid.
enum GridSort { nameAsc, nameDesc, modifiedNewest, modifiedOldest }

/// User settings persisted as JSON in the app support directory (not in the
/// disposable cache).
class Settings {
  Settings({
    this.rootPath,
    Map<String, bool>? projectOverrides,
    this.treeWidth = defaultTreeWidth,
    this.detailsWidth = defaultDetailsWidth,
    this.gridSort = GridSort.nameAsc,
  }) : projectOverrides = projectOverrides ?? {};

  static const defaultTreeWidth = 240.0;
  static const defaultDetailsWidth = 320.0;

  String? rootPath;

  /// Pane widths in logical pixels (clamped to the window at layout time).
  double treeWidth;
  double detailsWidth;

  GridSort gridSort;

  /// Folder path -> forced project (true) or forced not-project (false).
  Map<String, bool> projectOverrides;

  /// Missing or corrupt files give defaults; never throws.
  static Future<Settings> load(File f) async {
    try {
      final json = jsonDecode(await f.readAsString());
      if (json is! Map) return Settings();
      final root = json['rootPath'];
      final raw = json['projectOverrides'];
      double width(Object? v, double fallback) =>
          v is num && v.isFinite && v > 0 ? v.toDouble() : fallback;
      return Settings(
        rootPath: root is String ? root : null,
        treeWidth: width(json['treeWidth'], defaultTreeWidth),
        detailsWidth: width(json['detailsWidth'], defaultDetailsWidth),
        gridSort:
            GridSort.values.asNameMap()[json['gridSort']] ?? GridSort.nameAsc,
        projectOverrides: {
          if (raw is Map)
            for (final e in raw.entries)
              if (e.key is String && e.value is bool)
                e.key as String: e.value as bool,
        },
      );
    } catch (_) {
      return Settings();
    }
  }

  /// Writes atomically: a temp file in the same directory is renamed over
  /// [f], so a crash never leaves a half-written settings file.
  Future<void> save(File f) async {
    await f.parent.create(recursive: true);
    final tmp = File(
      '${f.path}.tmp-$pid-${_random.nextInt(1 << 32).toRadixString(36)}',
    );
    try {
      await tmp.writeAsString(
        jsonEncode({
          'rootPath': rootPath,
          'projectOverrides': projectOverrides,
          'treeWidth': treeWidth,
          'detailsWidth': detailsWidth,
          'gridSort': gridSort.name,
        }),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } on FileSystemException {
        // Best effort.
      }
      rethrow;
    }
  }

  static final _random = Random();
}

/// Overrides after a file operation: keys equal to or under a moved old path
/// get the new prefix; keys equal to or under a trashed path are dropped.
Map<String, bool> rekeyOverrides(
  Map<String, bool> o,
  Map<String, String> moved,
  Iterable<String> trashed,
) {
  bool under(String key, String base) =>
      key == base || key.startsWith(base.endsWith('/') ? base : '$base/');
  final out = <String, bool>{};
  for (final e in o.entries) {
    var key = e.key;
    if (trashed.any((t) => under(key, t))) continue;
    for (final m in moved.entries) {
      if (under(key, m.key)) {
        key = m.value + key.substring(m.key.length);
        break;
      }
    }
    out[key] = e.value;
  }
  return out;
}
