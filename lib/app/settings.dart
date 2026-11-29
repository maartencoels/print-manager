import 'dart:convert';
import 'dart:io';

/// User settings persisted as JSON in the app support directory (not in the
/// disposable cache).
class Settings {
  Settings({this.rootPath, Map<String, bool>? projectOverrides})
    : projectOverrides = projectOverrides ?? {};

  String? rootPath;

  /// Folder path -> forced project (true) or forced not-project (false).
  Map<String, bool> projectOverrides;

  /// Missing or corrupt files give defaults; never throws.
  static Future<Settings> load(File f) async {
    try {
      final json = jsonDecode(await f.readAsString());
      if (json is! Map) return Settings();
      final root = json['rootPath'];
      final raw = json['projectOverrides'];
      return Settings(
        rootPath: root is String ? root : null,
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
      jsonEncode({'rootPath': rootPath, 'projectOverrides': projectOverrides}),
    );
  }
}
