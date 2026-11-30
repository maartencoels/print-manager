import 'dart:async';

import 'package:flutter/foundation.dart';

import 'file_operations.dart';

typedef OperationJob = Future<OpResult> Function(
  CancelToken cancel,
  void Function(OpProgress) onProgress,
);

/// Runs file operations one at a time, in the order they were queued, and
/// exposes the running one's label and progress.
class OperationQueue extends ChangeNotifier {
  Future<void> _tail = Future.value();
  String? _label;
  OpProgress? _progress;
  CancelToken? _token;
  bool _cancellable = false;
  int _pending = 0;
  bool _disposed = false;

  /// Label of the running operation, or null when idle.
  String? get currentLabel => _label;

  /// Latest progress of the running operation (null until it reports).
  OpProgress? get progress => _progress;

  /// Operations queued behind the running one.
  int get pending => _pending;

  bool get busy => _label != null;

  /// Whether the running operation offers Cancel (see [run]).
  bool get currentCancellable => _cancellable;

  /// Queues [job]; completes with its result (or error) once it has run.
  /// [cancellable] marks jobs that honour [cancelCurrent] (anything that
  /// copies); the UI offers Cancel only for those.
  Future<OpResult> run(
    String label,
    OperationJob job, {
    bool cancellable = false,
  }) {
    _pending++;
    _notify();
    final done = Completer<OpResult>();
    _tail = _tail.then((_) async {
      _pending--;
      final token = _token = CancelToken();
      _label = label;
      _cancellable = cancellable;
      _progress = null;
      _notify();
      try {
        done.complete(
          await job(token, (p) {
            if (!identical(_token, token)) return;
            _progress = p;
            _notify();
          }),
        );
      } catch (e, s) {
        done.completeError(e, s);
      } finally {
        _token = null;
        _label = null;
        _cancellable = false;
        _progress = null;
        _notify();
      }
    });
    return done.future;
  }

  /// Asks the running operation to stop (copies remove their partial item).
  void cancelCurrent() => _token?.cancel();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _token?.cancel();
    super.dispose();
  }
}
