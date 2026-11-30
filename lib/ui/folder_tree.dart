import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import 'organize/context_menu.dart';

/// Expandable tree of the root's folders. Children are read lazily from the
/// index when a node is expanded.
class FolderTree extends StatefulWidget {
  const FolderTree({super.key, required this.state, this.actions});
  final AppState state;
  final FileActions? actions;

  @override
  State<FolderTree> createState() => _FolderTreeState();
}

class _FolderTreeState extends State<FolderTree> {
  final Set<String> _expanded = {};
  final _scroll = ScrollController();
  String? _lastFolder;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The tree row standing for [folder]: the folder itself, or the nearest
  /// ancestor that is shown when [folder] sits inside a project or is a part.
  String _shownFolder(String root, String folder) {
    var shown = root;
    for (final seg in p.split(p.relative(folder, from: root))) {
      final next = p.join(shown, seg);
      final role = widget.state.roleOf(next);
      if (role == FolderRole.part) return shown;
      shown = next;
      if (role == FolderRole.project) return shown;
    }
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final root = widget.state.root;
        if (root == null) return const SizedBox.shrink();
        final current = widget.state.currentFolder;
        String? shown;
        if (current != null && p.isWithin(root, current)) {
          shown = _shownFolder(root, current);
        }
        final navigated = current != _lastFolder;
        _lastFolder = current;
        if (navigated && shown != null) {
          for (
            var a = p.dirname(shown);
            a != root && p.isWithin(root, a);
            a = p.dirname(a)
          ) {
            _expanded.add(a);
          }
        }
        final rows = <({EntryRecord entry, int depth, bool kids})>[];
        void walk(String folder, int depth) {
          for (final f in widget.state.treeChildren(folder)) {
            final isProject = widget.state.roleOf(f.path) == FolderRole.project;
            final hasKids =
                !isProject && widget.state.treeChildren(f.path).isNotEmpty;
            rows.add((entry: f, depth: depth, kids: hasKids));
            if (hasKids && _expanded.contains(f.path)) walk(f.path, depth + 1);
          }
        }

        walk(root, 0);
        if (navigated && shown != null) {
          final index = rows.indexWhere((r) => r.entry.path == shown);
          if (index >= 0) _scrollTo(index);
        }
        return ListView.builder(
          controller: _scroll,
          itemCount: rows.length,
          itemExtent: 30,
          itemBuilder: (context, i) {
            final r = rows[i];
            final f = r.entry;
            final open = _expanded.contains(f.path);
            return _TreeRow(
              key: ValueKey('tree:${f.path}'),
              name: f.name,
              depth: r.depth,
              role: widget.state.roleOf(f.path),
              expandable: r.kids,
              expanded: open,
              selected: f.path == shown,
              onToggle: () => setState(() {
                open ? _expanded.remove(f.path) : _expanded.add(f.path);
              }),
              onTap: () => widget.state.openFolder(f.path),
              onSecondaryTap: (pos) => showEntryMenu(
                context,
                pos,
                widget.state,
                target: f.path,
                allowPaste: true,
                allowNewFolder: true,
                useSelection: false,
                actions: widget.actions,
                rename: (path) => showRenameDialog(context, widget.state, path),
              ),
            );
          },
        );
      },
    );
  }
}

extension on _FolderTreeState {
  void _scrollTo(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final pos = _scroll.position;
      final top = index * 30.0;
      if (top >= pos.pixels && top + 30 <= pos.pixels + pos.viewportDimension) {
        return;
      }
      final target = (top - pos.viewportDimension / 2 + 15).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }
}

class _TreeRow extends StatelessWidget {
  const _TreeRow({
    super.key,
    required this.name,
    required this.depth,
    required this.role,
    required this.expandable,
    required this.expanded,
    required this.selected,
    required this.onToggle,
    required this.onTap,
    required this.onSecondaryTap,
  });

  final String name;
  final int depth;
  final FolderRole role;
  final bool expandable, expanded, selected;
  final VoidCallback onToggle, onTap;
  final void Function(Offset) onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      onSecondaryTapUp: (d) => onSecondaryTap(d.globalPosition),
      child: Container(
        color: selected ? scheme.secondaryContainer : null,
        padding: EdgeInsets.only(left: 4.0 + depth * 16, right: 8),
        height: 30,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: expandable
                  ? GestureDetector(
                      onTap: onToggle,
                      child: Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        size: 18,
                      ),
                    )
                  : null,
            ),
            Icon(
              role == FolderRole.project ? Icons.view_in_ar : Icons.folder,
              size: 18,
              color: role == FolderRole.project
                  ? scheme.primary
                  : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(name, overflow: TextOverflow.ellipsis, maxLines: 1),
            ),
          ],
        ),
      ),
    );
  }
}
