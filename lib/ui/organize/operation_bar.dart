import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/app_state.dart';

/// Status line for the running file operation: label, progress, queue depth
/// and (for operations that copy) Cancel. Empty while the queue is idle.
class OperationBar extends StatelessWidget {
  const OperationBar({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final q = state.operations;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        final label = q.currentLabel;
        if (label == null) return const SizedBox.shrink();
        final prog = q.progress;
        final text = prog == null
            ? '$label…'
            : '$label ${prog.done} of ${prog.total}'
                  '${prog.current == null ? '' : ' — ${p.basename(prog.current!)}'}';
        return Padding(
          key: const ValueKey('operation-bar'),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              if (q.pending > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('+${q.pending} waiting'),
                ),
              if (q.currentCancellable)
                TextButton(
                  key: const ValueKey('op-cancel'),
                  onPressed: q.cancelCurrent,
                  child: const Text('Cancel'),
                ),
            ],
          ),
        );
      },
    );
  }
}
