import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../index/records.dart';
import '../library/project_detection.dart';
import '../platform/file_actions.dart';
import 'organize/context_menu.dart';
import 'organize/drag_payload.dart';
import 'organize/rename_field.dart';

IconData iconForKind(FileKind k) => switch (k) {
  FileKind.folder => Icons.folder,
  FileKind.stl || FileKind.threeMf => Icons.view_in_ar,
  FileKind.image => Icons.image,
  FileKind.pdf => Icons.picture_as_pdf,
  FileKind.text || FileKind.markdown => Icons.description,
  FileKind.other => Icons.insert_drive_file,
};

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
class EntryGrid extends StatelessWidget {
  const EntryGrid({super.key, required this.state, this.actions});
  final AppState state;
  final FileActions? actions;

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
            _Toolbar(state: state),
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
                      child: GridView.builder(
                        padding: const EdgeInsets.all(12),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 180,
                              mainAxisExtent: 200,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                            ),
                        itemCount: entries.length,
                        itemBuilder: (context, i) => _Card(
                          state: state,
                          entry: entries[i],
                          actions: actions,
                        ),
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
  const _Toolbar({required this.state});
  final AppState state;

  static const _labels = {
    GridFilter.models: 'Models',
    GridFilter.images: 'Images',
    GridFilter.documents: 'Documents',
    GridFilter.all: 'All',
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

/// Thumbnail image for [entry], or a type icon when it has none.
class EntryThumbnail extends StatelessWidget {
  const EntryThumbnail({
    super.key,
    required this.entry,
    this.role = FolderRole.plain,
    this.iconSize = 48,
  });
  final EntryRecord entry;
  final FolderRole role;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final isFolder = entry.kind == FileKind.folder;
    final fallback = Center(
      child: Icon(
        isFolder && role != FolderRole.project
            ? Icons.folder
            : iconForKind(isFolder ? FileKind.stl : entry.kind),
        size: iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    final thumb = entry.thumbPath;
    if (thumb == null) return fallback;
    return Image.file(
      File(thumb),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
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
    final scheme = Theme.of(context).colorScheme;
    final isFolder = entry.kind == FileKind.folder;
    final selected = state.isSelected(entry.path);
    final role = isFolder ? state.roleOf(entry.path) : FolderRole.plain;
    final dropTarget = isFolder && !state.includeSubfolders;
    Widget card(bool highlighted) => GestureDetector(
      key: ValueKey('card:${entry.path}'),
      onTap: () => selectWithModifiers(state, entry.path, [
        for (final e in state.gridEntries) e.path,
      ]),
      onDoubleTap: isFolder
          ? () => state.openFolder(entry.path)
          : isModelKind(entry.kind)
          ? () => state.openViewer(entry.path, [
              for (final e in state.gridEntries) e.path,
            ])
          : null,
      onSecondaryTapUp: (d) => showEntryMenu(
        context,
        d.globalPosition,
        state,
        target: entry.path,
        allowPaste: isFolder,
        actions: actions,
      ),
      child: Card(
        clipBehavior: Clip.antiAlias,
        color: highlighted ? scheme.primaryContainer : null,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(
            color: selected ? scheme.primary : scheme.outlineVariant,
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: EntryThumbnail(entry: entry, role: role),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (state.renamingPath == entry.path)
                    RenameField(
                      key: ValueKey('rename:${entry.path}'),
                      state: state,
                      path: entry.path,
                      name: entry.name,
                      isFolder: isFolder,
                    )
                  else
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (isFolder)
                    Text(
                      fileCountLabel(state.fileCount(entry.path)),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final feedback = SizedBox(
      width: 120,
      height: 90,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Expanded(
              child: EntryThumbnail(entry: entry, role: role, iconSize: 32),
            ),
            Padding(
              padding: const EdgeInsets.all(4),
              child: Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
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
