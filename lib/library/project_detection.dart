import 'package:path/path.dart' as p;

import '../core/file_kind.dart';

class FolderNode {
  FolderNode(this.path, {this.children = const [], this.directModelCount = 0});
  final String path;
  final List<FolderNode> children;
  final int directModelCount;
}

/// `part` = generic subfolder inside a project; `plain` = no models below.
enum FolderRole { project, category, part, plain }

bool _isGeneric(FolderNode n) =>
    genericFolderNames.contains(p.basename(n.path).toLowerCase());

/// Classifies every folder under [root]. Override `true` forces a project,
/// `false` forces not-project (category if models are below, else plain).
Map<String, FolderRole> detectRoles(
  FolderNode root, {
  Map<String, bool> overrides = const {},
}) {
  final carries = Map<FolderNode, bool>.identity();
  bool computeCarries(FolderNode n) {
    var c = n.directModelCount > 0;
    for (final child in n.children) {
      if (computeCarries(child)) c = true;
    }
    return carries[n] = c;
  }

  computeCarries(root);

  final roles = <String, FolderRole>{};
  void assign(FolderNode n, bool insideProject) {
    if (insideProject) {
      roles[n.path] = FolderRole.part;
      for (final c in n.children) {
        assign(c, true);
      }
      return;
    }
    final hasCarryingChild = n.children.any((c) => carries[c]!);
    // A generic folder never becomes a project by detection (spec rule 1),
    // only by an explicit override; outside a project it is plain.
    final generic = _isGeneric(n);
    final detectedProject =
        !generic &&
        carries[n]! &&
        !n.children.any((c) => !_isGeneric(c) && carries[c]!);
    final isProject = overrides[n.path] ?? detectedProject;
    roles[n.path] = isProject
        ? FolderRole.project
        : (hasCarryingChild && !generic
              ? FolderRole.category
              : FolderRole.plain);
    for (final c in n.children) {
      assign(c, isProject);
    }
  }

  assign(root, false);
  return roles;
}

/// Nearest ancestor (or the entry itself) whose role is `project`.
String? projectOf(String entryPath, Map<String, FolderRole> roles) {
  var current = entryPath;
  while (true) {
    if (roles[current] == FolderRole.project) return current;
    final parent = p.dirname(current);
    if (parent == current) return null;
    current = parent;
  }
}
