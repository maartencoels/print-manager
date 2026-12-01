import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/app_state.dart';

/// What a drag carries: the paths being moved (or copied with Option held).
class DragPayload {
  const DragPayload(this.paths);
  final List<String> paths;
}

/// Whether [paths] may be dropped on [target]: not onto itself or a
/// descendant of a dragged folder, and not onto the parent of all of them.
bool canDropOn(List<String> paths, String target) {
  if (paths.isEmpty) return false;
  for (final path in paths) {
    if (path == target || p.isWithin(path, target)) return false;
  }
  return !paths.every((path) => p.dirname(path) == target);
}

/// Pointer travel (logical px) before a press turns into a drag. Flutter's
/// default for a mouse is ~1 px, which turns a wobbly click into a drag.
const double dragSlop = 4;

class _SlopPointerState extends MultiDragPointerState {
  _SlopPointerState(super.initialPosition, super.kind, super.gestureSettings);

  @override
  void checkForResolutionAfterMove() {
    final slop = math.max(computeHitSlop(kind, gestureSettings), dragSlop);
    if (pendingDelta!.distance > slop) resolve(GestureDisposition.accepted);
  }

  @override
  void accepted(GestureMultiDragStartCallback starter) =>
      starter(initialPosition);
}

class _SlopDragRecognizer extends MultiDragGestureRecognizer {
  _SlopDragRecognizer({super.allowedButtonsFilter}) : super(debugOwner: null);

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _SlopPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'slop multidrag';
}

/// A [Draggable] that starts on press-and-move past [dragSlop].
class _SlopDraggable extends Draggable<DragPayload> {
  const _SlopDraggable({
    required super.data,
    required super.feedback,
    required super.child,
    super.childWhenDragging,
    super.dragAnchorStrategy,
    super.maxSimultaneousDrags,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(
    GestureMultiDragStartCallback onStart,
  ) =>
      _SlopDragRecognizer(allowedButtonsFilter: allowedButtonsFilter)
        ..onStart = onStart;
}

/// Makes [child] draggable. An unselected item drags alone; a selected one
/// drags the whole selection (unless [alone]).
class DragSource extends StatelessWidget {
  const DragSource({
    super.key,
    required this.state,
    required this.path,
    required this.feedback,
    required this.child,
    this.enabled = true,
    this.alone = false,
  });
  final AppState state;
  final String path;
  final Widget feedback;
  final Widget child;
  final bool enabled, alone;

  @override
  Widget build(BuildContext context) {
    final paths = !alone && state.isSelected(path)
        ? state.selection.toList()
        : [path];
    return _SlopDraggable(
      maxSimultaneousDrags: enabled ? 1 : 0,
      data: DragPayload(paths),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        color: Colors.transparent,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Opacity(opacity: 0.85, child: feedback),
            if (paths.length > 1)
              Positioned(
                right: -8,
                top: -8,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  child: Text(
                    '${paths.length}',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
          ],
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: child),
      child: child,
    );
  }
}

/// Makes [builder]'s widget a drop target for [path]; [highlighted] is true
/// while an acceptable drag hovers it. [onHover] / [onLeave] let a row react
/// to a hover (the tree's expand timer).
class FolderDropTarget extends StatelessWidget {
  const FolderDropTarget({
    super.key,
    required this.state,
    required this.path,
    required this.builder,
    this.onHover,
    this.onLeave,
  });
  final AppState state;
  final String path;
  final Widget Function(BuildContext context, bool highlighted) builder;
  final VoidCallback? onHover, onLeave;

  @override
  Widget build(BuildContext context) {
    return DragTarget<DragPayload>(
      onWillAcceptWithDetails: (d) => canDropOn(d.data.paths, path),
      onMove: (_) => onHover?.call(),
      onLeave: (_) => onLeave?.call(),
      onAcceptWithDetails: (d) {
        onLeave?.call();
        state.moveOrCopy(
          d.data.paths,
          path,
          copy: HardwareKeyboard.instance.isAltPressed,
        );
      },
      builder: (context, candidates, _) =>
          builder(context, candidates.isNotEmpty),
    );
  }
}

/// A one-shot timer that can be armed repeatedly without restarting.
class HoverTimer {
  Timer? _timer;
  void arm(Duration d, VoidCallback f) => _timer ??= Timer(d, () {
    _timer = null;
    f();
  });
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
