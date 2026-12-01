import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

import '../app/app_state.dart';
import '../core/file_kind.dart';
import '../index/records.dart';

typedef _Click = ({String path, DateTime at, Offset position});

/// Last primary click per screen state, so tests with separate states don't
/// see each other's clicks.
final _lastClick = Expando<_Click>('lastClick');

/// Finder-style clicks for grid cards and search rows: every click runs
/// [onClick] at once (unlike `onDoubleTap`, which holds single taps until
/// [kDoubleTapTimeout]). A second click on the same [path] within
/// [kDoubleTapTimeout] and [kDoubleTapSlop] runs [onDoubleClick] instead.
GestureTapUpCallback clickHandler(
  AppState state,
  String path, {
  required VoidCallback onClick,
  VoidCallback? onDoubleClick,
}) => (details) {
  // The gesture binding's clock is faked in widget tests.
  final now = GestureBinding.instance.samplingClock.now();
  final last = _lastClick[state];
  final isDouble =
      last != null &&
      last.path == path &&
      now.difference(last.at) <= kDoubleTapTimeout &&
      (details.globalPosition - last.position).distance <= kDoubleTapSlop;
  if (isDouble && onDoubleClick != null) {
    _lastClick[state] = null; // a third click starts over
    onDoubleClick();
    return;
  }
  _lastClick[state] = (path: path, at: now, position: details.globalPosition);
  onClick();
};

/// What a double click on [entry] does: a folder opens, a model opens in the
/// large viewer stepping through the [visible] paths; anything else, nothing.
VoidCallback? doubleClickAction(
  AppState state,
  EntryRecord entry,
  List<String> Function() visible,
) {
  if (entry.kind == FileKind.folder) return () => state.openFolder(entry.path);
  if (isModelKind(entry.kind)) {
    return () => state.openViewer(entry.path, visible());
  }
  return null;
}
