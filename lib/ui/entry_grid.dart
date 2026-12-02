import 'package:flutter/rendering.dart' show ScrollDirection, SliverConstraints;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../app/settings.dart';
import '../core/file_kind.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import 'double_click.dart';
import 'entry_cards.dart';
import 'format.dart';
import 'organize/context_menu.dart';
import 'organize/drag_payload.dart';
import 'organize/rename_field.dart';

/// Applies a click on [path] to the selection according to the held modifiers:
/// plain replaces, Cmd toggles, Shift extends from the anchor over [visible].
void selectWithModifiers(AppState state, String path, List<String> visible) {
  final kb = HardwareKeyboard.instance;
  if (kb.isMetaPressed) {
    state.toggleSelect(path);
  } else if (kb.isShiftPressed) {
    state.selectRange(path, visible);
  } else {
    state.select(path);
  }
}

String fileCountLabel(int n) => n == 1 ? '1 file' : '$n files';

/// Toolbar (include-subfolders checkbox, filter chips) and the lazily built
/// grid of cards for [AppState.gridEntries].
///
/// When the grid appears (e.g. on closing the large viewer) it scrolls the
/// selected entry into view.
class EntryGrid extends StatefulWidget {
  const EntryGrid({super.key, required this.state, this.actions});
  final AppState state;
  final FileActions? actions;

  @override
  State<EntryGrid> createState() => _EntryGridState();
}

class _EntryGridState extends State<EntryGrid> {
  static const _padding = 12.0;
  static const _layout = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 180,
    mainAxisExtent: 200,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
  );

  final _scroll = ScrollController();

  /// The grid's width, from its last layout.
  double _width = 0;

  AppState get state => widget.state;
  FileActions? get actions => widget.actions;

  @override
  void initState() {
    super.initState();
    final path = state.selectedPath;
    if (path != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(path));
    }
  }

  /// Re-sorts, then brings the selected card back into view.
  void _onSort(GridSort s) {
    // The order changes synchronously; only the settings save is async.
    state.setGridSort(s);
    final path = state.selectedPath;
    if (path != null) {
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _reveal(path))
        ..ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Scrolls the card for [path] to the top unless it is already fully
  /// visible. Cards are built lazily, so its offset comes from [_layout]
  /// rather than from the card's own element.
  void _reveal(String path) {
    if (!mounted || !_scroll.hasClients) return;
    final i = state.gridEntries.indexWhere((e) => e.path == path);
    if (i < 0) return;
    final pos = _scroll.position;
    final card = _layout
        .getLayout(
          SliverConstraints(
            axisDirection: AxisDirection.down,
            growthDirection: GrowthDirection.forward,
            userScrollDirection: ScrollDirection.idle,
            scrollOffset: 0,
            precedingScrollExtent: 0,
            overlap: 0,
            remainingPaintExtent: pos.viewportDimension,
            crossAxisExtent: _width - 2 * _padding,
            crossAxisDirection: AxisDirection.right,
            viewportMainAxisExtent: pos.viewportDimension,
            remainingCacheExtent: 0,
            cacheOrigin: 0,
          ),
        )
        .getGeometryForChildIndex(i);
    final top = _padding + card.scrollOffset;
    final bottom = top + card.mainAxisExtent;
    if (top >= pos.pixels && bottom <= pos.pixels + pos.viewportDimension) {
      return;
    }
    _scroll.jumpTo(
      (top - _padding).clamp(pos.minScrollExtent, pos.maxScrollExtent),
    );
  }

  GestureTapUpCallback _emptyMenu(BuildContext context) =>
      (d) => showEntryMenu(
        context,
        d.globalPosition,
        state,
        target: null,
        allowPaste: true,
        allowNewFolder: true,
        actions: actions,
      );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final entries = state.gridEntries;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Toolbar(state: state, onSort: _onSort),
            Expanded(
              child: entries.isEmpty
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: state.clearSelection,
                      onSecondaryTapUp: _emptyMenu(context),
                      child: const Center(child: Text('Nothing here')),
                    )
                  : GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: state.clearSelection,
                      onSecondaryTapUp: _emptyMenu(context),
                      child: LayoutBuilder(
                        builder: (context, box) {
                          _width = box.maxWidth;
                          return GridView.builder(
                            controller: _scroll,
                            padding: const EdgeInsets.all(_padding),
                            gridDelegate: _layout,
                            itemCount: entries.length,
                            itemBuilder: (context, i) => _Card(
                              state: state,
                              entry: entries[i],
                              actions: actions,
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.state, required this.onSort});
  final AppState state;
  final ValueChanged<GridSort> onSort;

  static const _labels = {
    GridFilter.models: 'Models',
    GridFilter.images: 'Images',
    GridFilter.documents: 'Documents',
    GridFilter.all: 'All',
  };

  static const _sortLabels = {
    GridSort.nameAsc: 'Name A→Z',
    GridSort.nameDesc: 'Name Z→A',
    GridSort.modifiedNewest: 'Modified: newest first',
    GridSort.modifiedOldest: 'Modified: oldest first',
  };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          if (state.currentFolder != state.root && state.currentFolder != null)
            IconButton(
              tooltip: 'Up',
              icon: const Icon(Icons.arrow_upward),
              onPressed: () {
                final cur = state.currentFolder!;
                state.openFolder(cur.substring(0, cur.lastIndexOf('/')));
              },
            ),
          Text(
            state.currentFolderName ?? '',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          PopupMenuButton<GridSort>(
            key: const ValueKey('grid-sort'),
            tooltip: 'Sort',
            initialValue: state.gridSort,
            onSelected: onSort,
            itemBuilder: (_) => [
              for (final s in GridSort.values)
                CheckedPopupMenuItem(
                  value: s,
                  checked: state.gridSort == s,
                  child: Text(_sortLabels[s]!),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.sort, size: 18),
                  const SizedBox(width: 4),
                  Text(_sortLabels[state.gridSort]!),
                ],
              ),
            ),
          ),
          Checkbox(
            value: state.includeSubfolders,
            onChanged: (v) => state.setIncludeSubfolders(v ?? false),
          ),
          const Text('Include subfolders'),
          if (state.includeSubfolders)
            for (final f in GridFilter.values)
              ChoiceChip(
                label: Text(_labels[f]!),
                selected: state.filter == f,
                onSelected: (_) => state.setFilter(f),
              ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.state, required this.entry, this.actions});
  final AppState state;
  final EntryRecord entry;
  final FileActions? actions;

  @override
  Widget build(BuildContext context) {
    final isFolder = entry.kind == FileKind.folder;
    final selected = state.isSelected(entry.path);
    final role = isFolder ? state.roleOf(entry.path) : FolderRole.plain;
    final kind = cardKindOf(entry, role);
    final info = isFolder ? state.folderInfo(entry.path) : null;
    final dropTarget = isFolder && !state.includeSubfolders;
    List<String> visible() => [for (final e in state.gridEntries) e.path];
    final title = state.renamingPath == entry.path
        ? RenameField(
            key: ValueKey('rename:${entry.path}'),
            state: state,
            path: entry.path,
            name: entry.name,
            isFolder: isFolder,
          )
        : Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis);
    final subtitle = switch (kind) {
      CardKind.folder when (info?.projectCount ?? 0) > 0 => projectCountLabel(
        info!.projectCount,
      ),
      CardKind.file => formatSize(entry.size),
      _ => fileCountLabel(state.fileCount(entry.path)),
    };
    Widget card(bool highlighted) => GestureDetector(
      key: ValueKey('card:${entry.path}'),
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
        allowPaste: isFolder,
        actions: actions,
      ),
      child: EntryCardFace(
        kind: kind,
        entry: entry,
        info: info,
        title: title,
        subtitle: subtitle,
        selected: selected,
        highlighted: highlighted,
      ),
    );
    final feedback = SizedBox(
      width: 120,
      height: 90,
      child: EntryCardFace(
        kind: kind,
        entry: entry,
        info: info,
        compact: true,
        title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
    return DragSource(
      state: state,
      path: entry.path,
      feedback: feedback,
      enabled: state.renamingPath != entry.path,
      child: dropTarget
          ? FolderDropTarget(
              state: state,
              path: entry.path,
              builder: (_, highlighted) => card(highlighted),
            )
          : card(false),
    );
  }
}
