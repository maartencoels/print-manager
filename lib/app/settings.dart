import 'dart:convert';
import 'dart:io';

/// User settings persisted as JSON in the app support directory (not in the
/// disposable cache).
class Settings {
  Settings({
    this.rootPath,
    Map<String, bool>? projectOverrides,
    this.treeWidth = defaultTreeWidth,
    this.detailsWidth = defaultDetailsWidth,
  }) : projectOverrides = projectOverrides ?? {};

  static const defaultTreeWidth = 240.0;
  static const defaultDetailsWidth = 320.0;

  String? rootPath;

  /// Pane widths in logical pixels (clamped to the window at layout time).
  double treeWidth;
  double detailsWidth;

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

  Future<void> save(File f) async {
    await f.parent.create(recursive: true);
    await f.writeAsString(
      jsonEncode({
        'rootPath': rootPath,
        'projectOverrides': projectOverrides,
        'treeWidth': treeWidth,
        'detailsWidth': detailsWidth,
      }),
    );
  }
}
