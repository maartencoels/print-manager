import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/app_state.dart';
import '../../organize/names.dart';
import '../../platform/file_actions.dart';
import '../action_toolbar.dart';

enum _Cmd { open, reveal, copy, paste, moveHere, rename, newFolder, trash }

/// Right-click menu. [target] is the clicked item (null = empty grid space).
/// An unselected target replaces the selection; a selected one keeps it.
/// [allowPaste] (Paste and Move here) / [allowNewFolder] act on [target] when
/// it is a folder, otherwise on the open folder. Rename uses [rename]
/// (default: inline rename on the grid card).
Future<void> showEntryMenu(
  BuildContext context,
  Offset position,
  AppState state, {
  required String? target,
  required bool allowPaste,
  bool allowNewFolder = false,
  bool useSelection = true,
  FileActions? actions,
  Future<void> Function(String path)? rename,
}) async {
  final overlayBox = Overlay.of(context).context.findRenderObject();
  if (useSelection && target != null && !state.isSelected(target)) {
    state.select(target);
  }
  try {
    await state.refreshPasteboard();
  } catch (_) {
    // Treated as no files on the pasteboard.
  }
  if (!context.mounted) return;
  final root = state.root;
  final isRoot = target != null && root != null && p.equals(target, root);
  final targets = target == null
      ? <String>[]
      : useSelection
      ? state.selection.toList()
      : [target];
  final editable = [
    for (final s in targets)
      if (root == null || !p.equals(s, root)) s,
  ];
  final dest = target ?? state.currentFolder;

  PopupMenuItem<_Cmd> item(_Cmd c, String label, {bool enabled = true}) =>
      PopupMenuItem(value: c, enabled: enabled, height: 32, child: Text(label));
  final items = <PopupMenuItem<_Cmd>>[
    if (target != null) ...[
      item(_Cmd.open, 'Open'),
      item(_Cmd.reveal, 'Show in Finder'),
      if (!isRoot) item(_Cmd.copy, 'Copy'),
    ],
    if (allowPaste) ...[
      item(_Cmd.paste, 'Paste', enabled: state.pasteboardHasFiles),
      item(_Cmd.moveHere, 'Move here', enabled: state.pasteboardHasFiles),
    ],
    if (target != null && !isRoot && editable.length == 1)
      item(_Cmd.rename, 'Rename'),
    if (allowNewFolder) item(_Cmd.newFolder, 'New Folder'),
    if (target != null && !isRoot && editable.isNotEmpty)
      item(_Cmd.trash, 'Move to Trash'),
  ];
  if (items.isEmpty) return;

  final choice = await showMenu<_Cmd>(
    context: context,
    position: RelativeRect.fromRect(
      Rect.fromLTWH(position.dx, position.dy, 0, 0),
      Offset.zero & (overlayBox! as RenderBox).size,
    ),
    items: items,
  );
  if (choice == null || !context.mounted) return;
  final fa = actions ?? FileActions();
  switch (choice) {
    case _Cmd.open:
      await guardFileAction(context, () async {
        for (final t in targets) {
          await fa.open(t);
        }
      });
    case _Cmd.reveal:
      await guardFileAction(context, () async {
        for (final t in targets) {
          await fa.reveal(t);
        }
      });
    case _Cmd.copy:
      await state.copyPaths(editable);
    case _Cmd.paste:
      if (dest != null) await state.pasteInto(dest);
    case _Cmd.moveHere:
      if (dest != null) await state.pasteInto(dest, move: true);
    case _Cmd.rename:
      final path = editable.first;
      await (rename ?? (x) async => state.startRename(x))(path);
    case _Cmd.newFolder:
      await state.newFolderAndRename(inFolder: target);
    case _Cmd.trash:
      await state.trashPaths(editable);
  }
}

/// Minimal rename dialog for rows without an inline field (tree, search).
Future<void> showRenameDialog(
  BuildContext context,
  AppState state,
  String path,
) {
  return showDialog<void>(
    context: context,
    builder: (_) => _RenameDialog(state: state, path: path),
  );
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.state, required this.path});
  final AppState state;
  final String path;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _c = TextEditingController(
    text: p.basename(widget.path),
  );
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _commit() async {
    if (_busy) return;
    final name = _c.text;
    if (name == p.basename(widget.path)) return Navigator.of(context).pop();
    final bad = validateNewName(name);
    if (bad != null) return setState(() => _error = bad);
    _busy = true;
    final msg = await widget.state.renameItem(widget.path, name);
    _busy = false;
    if (!mounted) return;
    if (msg == null) {
      Navigator.of(context).pop();
    } else {
      setState(() => _error = msg);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename'),
      content: TextField(
        key: const ValueKey('rename-dialog-field'),
        controller: _c,
        autofocus: true,
        decoration: InputDecoration(errorText: _error),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _commit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _commit, child: const Text('Rename')),
      ],
    );
  }
}
