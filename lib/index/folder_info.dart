import '../core/file_kind.dart';
import '../library/project_detection.dart';
import 'records.dart';

/// Thumbnail preference for [e]: image named *preview_featured* (0), other
/// image (1), 3MF (2), STL (3); 99 when the kind never yields a thumbnail.
int thumbRank(EntryRecord e) => switch (e.kind) {
  FileKind.image => e.name.toLowerCase().contains('preview_featured') ? 0 : 1,
  FileKind.threeMf => 2,
  FileKind.stl => 3,
  FileKind.scad => 3,
  _ => 99,
};

/// Derived, display-only facts about a folder, computed at index time.
class FolderInfo {
  const FolderInfo({
    this.mosaic = const [],
    required this.newestMs,
    this.projectCount = 0,
  });

  /// 0..4 thumbnail paths.
  final List<String> mosaic;

  /// Newest mtime of any file below; the folder's own mtime if none.
  final int newestMs;

  /// Project folders below, at any depth.
  final int projectCount;

  @override
  bool operator ==(Object other) =>
      other is FolderInfo &&
      other.newestMs == newestMs &&
      other.projectCount == projectCount &&
      other.mosaic.length == mosaic.length &&
      Iterable<int>.generate(mosaic.length)
          .every((i) => mosaic[i] == other.mosaic[i]);

  @override
  int get hashCode =>
      Object.hash(newestMs, projectCount, Object.hashAll(mosaic));
}

const _mosaicSize = 4;

/// [all] = every entry under the root (folders and files, hidden excluded),
/// [roles] = role per folder path, [thumbs] = the single thumbnail each folder
/// gets today (null for plain/part). Linear in entries times folder depth.
Map<String, FolderInfo> computeFolderInfo(
  List<EntryRecord> all,
  Map<String, FolderRole> roles,
  Map<String, String?> thumbs,
) {
  final folders = <String, EntryRecord>{};
  final childFolders = <String, List<EntryRecord>>{};
  final childFiles = <String, List<EntryRecord>>{};
  for (final e in all) {
    if (e.kind == FileKind.folder) {
      folders[e.path] = e;
      (childFolders[e.parent] ??= []).add(e);
    } else {
      (childFiles[e.parent] ??= []).add(e);
    }
  }

  final newest = <String, int>{};
  final projects = <String, int>{};
  for (final e in all) {
    final isFile = e.kind != FileKind.folder;
    final isProject = !isFile && roles[e.path] == FolderRole.project;
    if (!isFile && !isProject) continue;
    var anc = e.parent;
    while (folders.containsKey(anc)) {
      if (isFile) {
        final cur = newest[anc];
        if (cur == null || e.mtimeMs > cur) newest[anc] = e.mtimeMs;
      } else {
        projects[anc] = (projects[anc] ?? 0) + 1;
      }
      anc = folders[anc]!.parent;
    }
  }

  // Longer paths first: every descendant sorts before its ancestor.
  final order = folders.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  final mosaics = <String, List<String>>{};
  for (final path in order) {
    if (roles[path] == FolderRole.project) continue;
    final mosaic = <String>[];
    void add(String? t) {
      if (t != null && mosaic.length < _mosaicSize && !mosaic.contains(t)) {
        mosaic.add(t);
      }
    }

    final kids = [...?childFolders[path]]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    for (final k in kids) {
      if (mosaic.length >= _mosaicSize) break;
      final sub = mosaics[k.path];
      add(thumbs[k.path] ?? (sub == null || sub.isEmpty ? null : sub.first));
    }
    if (mosaic.length < _mosaicSize) {
      final files =
          [...?childFiles[path]]
              .where((f) => f.thumbPath != null && thumbRank(f) < 99)
              .toList()
            ..sort((a, b) {
              final r = thumbRank(a).compareTo(thumbRank(b));
              return r != 0
                  ? r
                  : a.name.toLowerCase().compareTo(b.name.toLowerCase());
            });
      for (final f in files) {
        add(f.thumbPath);
      }
    }
    mosaics[path] = mosaic;
  }

  return {
    for (final f in folders.values)
      f.path: FolderInfo(
        mosaic: mosaics[f.path] ?? const [],
        newestMs: newest[f.path] ?? f.mtimeMs,
        projectCount: projects[f.path] ?? 0,
      ),
  };
}
