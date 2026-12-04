import '../core/file_kind.dart';

class EntryRecord {
  const EntryRecord({
    required this.path,
    required this.parent,
    required this.name,
    required this.kind,
    required this.size,
    required this.mtimeMs,
    this.text = '',
    this.thumbPath,
  });

  final String path, parent, name;
  final FileKind kind;
  final int size, mtimeMs;

  /// Searchable extracted text; empty for most files.
  final String text;
  final String? thumbPath;
}

class SearchHit {
  const SearchHit({
    required this.path,
    required this.matchedPaths,
    required this.rank,
  });

  /// The project path, or the file/folder itself when not inside a project.
  final String path;
  final List<String> matchedPaths;

  /// Best bm25 among the members (lower is better).
  final double rank;
}

/// Whether [e] counts as a model: STL/3MF always, an OpenSCAD source only once
/// it has rendered to geometry (it then has a thumbnail).
bool isModelEntry(EntryRecord e) =>
    isModelKind(e.kind) || (e.kind == FileKind.scad && e.thumbPath != null);
