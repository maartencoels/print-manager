import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../library/project_detection.dart';

/// Expandable tree of the root's folders. Children are read lazily from the
/// index when a node is expanded.
class FolderTree extends StatefulWidget {
  const FolderTree({super.key, required this.state});
  final AppState state;

  @override
  State<FolderTree> createState() => _FolderTreeState();
}

class _FolderTreeState extends State<FolderTree> {
  final Set<String> _expanded = {};

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final root = widget.state.root;
        if (root == null) return const SizedBox.shrink();
        final rows = <Widget>[];
        void walk(String folder, int depth) {
          for (final f in widget.state.treeChildren(folder)) {
            final role = widget.state.roleOf(f.path);
            final open = _expanded.contains(f.path);
            final hasKids =
                role != FolderRole.project &&
                widget.state.treeChildren(f.path).isNotEmpty;
            rows.add(
              _TreeRow(
                key: ValueKey('tree:${f.path}'),
                name: f.name,
                depth: depth,
                role: role,
                expandable: hasKids,
                expanded: open,
                selected: widget.state.currentFolder == f.path,
                onToggle: () => setState(() {
                  open ? _expanded.remove(f.path) : _expanded.add(f.path);
                }),
                onTap: () => widget.state.openFolder(f.path),
              ),
            );
            if (open && hasKids) walk(f.path, depth + 1);
          }
        }

        walk(root, 0);
        return ListView(children: rows);
      },
    );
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
  });

  final String name;
  final int depth;
  final FolderRole role;
  final bool expandable, expanded, selected;
  final VoidCallback onToggle, onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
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
