import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import 'entry_grid.dart';
import 'organize/context_menu.dart';
import 'organize/drag_payload.dart';

const _maxMatchedLines = 3;

/// Lazily built list of [AppState.searchResults], replacing the folder grid
/// while a query is active.
class SearchResults extends StatelessWidget {
  const SearchResults({super.key, required this.state, this.actions});
  final AppState state;
  final FileActions? actions;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final hits = state.searchResults;
        if (hits.isEmpty) return const Center(child: Text('No matches'));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: state.clearSelection,
          child: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: hits.length,
            itemBuilder: (context, i) =>
                _ResultRow(state: state, hit: hits[i], actions: actions),
          ),
        );
      },
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.state, required this.hit, this.actions});
  final AppState state;
  final SearchHit hit;
  final FileActions? actions;

  @override
  Widget build(BuildContext context) {
    final entry = state.db?.get(hit.path);
    if (entry == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isFolder = entry.kind == FileKind.folder;
    final role = isFolder ? state.roleOf(entry.path) : FolderRole.plain;
    final isProject = role == FolderRole.project;
    final selected = state.isSelected(entry.path);
    final root = state.root!;
    final where = isFolder ? entry.path : entry.parent;
    final rel = p.relative(where, from: root);
    final matched = [
      for (final m in hit.matchedPaths)
        if (m != entry.path) p.basename(m),
    ];

    final String? subtitle = isProject
        ? fileCountLabel(state.fileCount(entry.path))
        : (rel == '.' ? null : rel);

    final row = GestureDetector(
      key: ValueKey('result:${entry.path}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => selectWithModifiers(state, entry.path, [
        for (final h in state.searchResults) h.path,
      ]),
      onDoubleTap: isFolder
          ? () => state.openFolder(entry.path)
          : isModelKind(entry.kind)
          ? () => state.openViewer(entry.path, [
              for (final h in state.searchResults) h.path,
            ])
          : null,
      onSecondaryTapUp: (d) => showEntryMenu(
        context,
        d.globalPosition,
        state,
        target: entry.path,
        allowPaste: false,
        actions: actions,
        rename: (path) => showRenameDialog(context, state, path),
      ),
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: EntryThumbnail(entry: entry, role: role, iconSize: 32),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    if (isProject) ...[
                      for (final m in matched.take(_maxMatchedLines))
                        Text(
                          'matched in $m',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      if (matched.length > _maxMatchedLines)
                        Text(
                          '+${matched.length - _maxMatchedLines} more',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return DragSource(
      state: state,
      path: entry.path,
      feedback: SizedBox(
        width: 240,
        height: 72,
        child: Card(
          child: Row(
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: EntryThumbnail(entry: entry, role: role, iconSize: 32),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
      child: row,
    );
  }
}
