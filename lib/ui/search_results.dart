import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import 'entry_grid.dart';
import 'double_click.dart';
import 'entry_thumbnail.dart';
import 'organize/context_menu.dart';
import 'organize/drag_payload.dart';

const _maxMatchedLines = 3;

/// Lazily built list of [AppState.searchResults], replacing the folder grid
/// while a query is active.
///
/// The scroll offset survives the list being swapped out for the large
/// viewer, and when the list appears with a selection (closing the viewer)
/// that row is scrolled into view.
class SearchResults extends StatefulWidget {
  const SearchResults({super.key, required this.state, this.actions});
  final AppState state;
  final FileActions? actions;

  @override
  State<SearchResults> createState() => _SearchResultsState();
}

class _SearchResultsState extends State<SearchResults> {
  static const _padding = 12.0;
  static const _maxRevealFrames = 10;

  final _scroll = ScrollController();

  /// Attached to the row of [_revealPath] so it can be found once built.
  final _revealKey = GlobalKey();
  String? _revealPath;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _revealPath = state.selectedPath;
    if (_revealPath != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(0));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls [_revealPath]'s row to the top unless it is already fully
  /// visible. Rows differ in height and are built lazily, so an unbuilt row
  /// is approached by jumping to its estimated offset and retrying on the
  /// next frame.
  void _reveal(int frame) {
    final path = _revealPath;
    if (!mounted || path == null || !_scroll.hasClients) return;
    final pos = _scroll.position;
    final box = _revealKey.currentContext?.findRenderObject();
    if (box != null) {
      final viewport = RenderAbstractViewport.of(box);
      final top = viewport.getOffsetToReveal(box, 0).offset;
      final bottom = viewport.getOffsetToReveal(box, 1).offset;
      if (pos.pixels > top || pos.pixels < bottom) {
        _scroll.jumpTo(
          (top - _padding).clamp(pos.minScrollExtent, pos.maxScrollExtent),
        );
      }
      _revealPath = null;
      return;
    }
    final hits = state.searchResults;
    final i = hits.indexWhere((h) => h.path == path);
    if (i < 0 || frame >= _maxRevealFrames) {
      _revealPath = null;
      return;
    }
    final extent = pos.maxScrollExtent + pos.viewportDimension - 2 * _padding;
    _scroll.jumpTo(
      (_padding + extent * i / hits.length).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(frame + 1));
  }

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
            key: PageStorageKey('search-results:${state.query.trim()}'),
            controller: _scroll,
            padding: const EdgeInsets.all(_padding),
            itemCount: hits.length,
            itemBuilder: (context, i) {
              final row = _ResultRow(
                state: state,
                hit: hits[i],
                actions: widget.actions,
              );
              return hits[i].path == _revealPath
                  ? KeyedSubtree(key: _revealKey, child: row)
                  : row;
            },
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

    List<String> visible() => [for (final h in state.searchResults) h.path];
    final row = GestureDetector(
      key: ValueKey('result:${entry.path}'),
      behavior: HitTestBehavior.opaque,
      onTapUp: clickHandler(
        state,
        entry.path,
        onClick: () => selectWithModifiers(state, entry.path, visible()),
        onDoubleClick: doubleClickAction(state, entry, visible),
      ),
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
