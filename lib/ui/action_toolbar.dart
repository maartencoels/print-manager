import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../platform/file_actions.dart';

typedef CopyToPasteboard = Future<void> Function(List<String> paths);

/// Open / Show in Finder / Copy for [AppState.actionTargets]. Acts on the path only; needs no index record.
class ActionToolbar extends StatelessWidget {
  const ActionToolbar({
    super.key,
    required this.state,
    required this.actions,
    required this.copyToPasteboard,
  });

  final AppState state;
  final FileActions actions;
  final CopyToPasteboard copyToPasteboard;

  Future<void> _guard(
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final targets = state.actionTargets;
        VoidCallback? on(Future<void> Function(List<String>) f) =>
            targets.isEmpty ? null : () => _guard(context, () => f(targets));
        return Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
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
                  onPressed: on(copyToPasteboard),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
