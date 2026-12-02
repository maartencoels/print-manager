import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../platform/file_actions.dart';

/// Runs [body]; a failure is shown as a snackbar instead of thrown.
Future<void> guardFileAction(
  BuildContext context,
  Future<void> Function() body,
) async {
  String? message;
  try {
    await body();
  } on FileActionException catch (e) {
    message = e.message;
  } catch (e) {
    message = '$e';
  }
  if (message == null || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Open / Show in Finder for [AppState.actionTargets]; Copy, Rename and Move
/// to Trash for the explicit selection; Paste, Move here and New Folder for
/// the open folder. Acts on the path only; needs no index record.
///
/// With [viewer] (the large model viewer's header) only Open, Show in Finder,
/// Copy and Move to Trash are shown; the folder and rename actions belong to
/// the grid.
class ActionToolbar extends StatefulWidget {
  const ActionToolbar({
    super.key,
    required this.state,
    required this.actions,
    this.viewer = false,
  });

  final AppState state;
  final FileActions actions;
  final bool viewer;

  @override
  State<ActionToolbar> createState() => _ActionToolbarState();
}

class _ActionToolbarState extends State<ActionToolbar>
    with WidgetsBindingObserver {
  AppState get state => widget.state;
  FileActions get actions => widget.actions;

  // The pasteboard is read on build and whenever the app regains focus,
  // not on every state change.
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state.refreshPasteboard();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) state.refreshPasteboard();
  }

  Future<void> _guard(BuildContext context, Future<void> Function() body) =>
      guardFileAction(context, body);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final targets = state.actionTargets;
        VoidCallback? on(Future<void> Function(List<String>) f) =>
            targets.isEmpty ? null : () => _guard(context, () => f(targets));
        final searching = state.query.trim().isNotEmpty;
        final sel = state.selection.where((s) => s != state.root).toList();
        final grid = !widget.viewer;
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Wrap(
              children: [
                IconButton(
                  key: const ValueKey('action-open'),
                  tooltip: 'Open',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: on((ps) async {
                    for (final p in ps) {
                      await actions.open(p);
                    }
                  }),
                ),
                IconButton(
                  key: const ValueKey('action-reveal'),
                  tooltip: 'Show in Finder',
                  icon: const Icon(Icons.folder_open),
                  onPressed: on((ps) async {
                    for (final p in ps) {
                      await actions.reveal(p);
                    }
                  }),
                ),
                IconButton(
                  key: const ValueKey('action-copy'),
                  tooltip: 'Copy',
                  icon: const Icon(Icons.copy),
                  onPressed: sel.isEmpty ? null : () => state.copyPaths(sel),
                ),
                if (grid) ...[
                  IconButton(
                    key: const ValueKey('action-paste'),
                    tooltip: 'Paste',
                    icon: const Icon(Icons.content_paste),
                    onPressed: searching || !state.pasteboardHasFiles
                        ? null
                        : () => state.paste(),
                  ),
                  IconButton(
                    key: const ValueKey('action-move-here'),
                    tooltip: 'Move here',
                    icon: const Icon(Icons.drive_file_move_outline),
                    onPressed: searching || !state.pasteboardHasFiles
                        ? null
                        : () => state.paste(move: true),
                  ),
                  IconButton(
                    key: const ValueKey('action-new-folder'),
                    tooltip: 'New Folder',
                    icon: const Icon(Icons.create_new_folder_outlined),
                    onPressed: searching ? null : state.newFolderAndRename,
                  ),
                  IconButton(
                    key: const ValueKey('action-rename'),
                    tooltip: 'Rename',
                    icon: const Icon(Icons.drive_file_rename_outline),
                    onPressed: searching || sel.length != 1
                        ? null
                        : () => state.startRename(sel.first),
                  ),
                ],
                IconButton(
                  key: const ValueKey('action-trash'),
                  tooltip: 'Move to Trash',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: sel.isEmpty ? null : state.trashSelection,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
