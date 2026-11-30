import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/organize/operation_queue.dart';

void main() {
  late OperationQueue q;
  setUp(() => q = OperationQueue());
  tearDown(() => q.dispose());

  test('currentCancellable follows the running job', () async {
    expect(q.currentCancellable, isFalse);
    final first = Completer<OpResult>();
    final second = Completer<OpResult>();
    q.run('Copying', (_, _) => first.future, cancellable: true);
    q.run('Renaming', (_, _) => second.future);
    await pumpEventQueue();
    expect(q.currentCancellable, isTrue);
    first.complete(OpResult());
    await pumpEventQueue();
    expect(q.currentLabel, 'Renaming');
    expect(q.currentCancellable, isFalse);
    second.complete(OpResult());
    await pumpEventQueue();
    expect(q.currentCancellable, isFalse);
  });

  test('runs jobs strictly in order, one at a time', () async {
    final log = <String>[];
    final first = Completer<OpResult>();
    final second = Completer<OpResult>();
    final a = q.run('A', (_, _) {
      log.add('start A');
      return first.future;
    });
    final b = q.run('B', (_, _) {
      log.add('start B');
      return second.future;
    });
    await pumpEventQueue();
    expect(log, ['start A']);
    expect(q.currentLabel, 'A');
    expect(q.pending, 1);

    final ra = OpResult();
    first.complete(ra);
    expect(await a, same(ra));
    await pumpEventQueue();
    expect(log, ['start A', 'start B']);
    expect(q.currentLabel, 'B');
    expect(q.pending, 0);

    second.complete(OpResult());
    await b;
    await pumpEventQueue();
    expect(q.currentLabel, isNull);
  });

  test('a failing job does not block the next one', () async {
    final a = q.run('A', (_, _) async => throw StateError('boom'));
    final b = q.run('B', (_, _) async => OpResult());
    await expectLater(a, throwsStateError);
    expect(await b, isA<OpResult>());
  });

  test('cancelCurrent sets the running job token', () async {
    final gate = Completer<void>();
    CancelToken? token;
    final f = q.run('A', (t, _) async {
      token = t;
      await gate.future;
      return OpResult();
    });
    await pumpEventQueue();
    expect(token!.cancelled, isFalse);
    q.cancelCurrent();
    expect(token!.cancelled, isTrue);
    gate.complete();
    await f;
    q.cancelCurrent(); // nothing running: no-op
  });

  test('progress is exposed and notifies', () async {
    final gate = Completer<void>();
    var notified = 0;
    q.addListener(() => notified++);
    late void Function(OpProgress) report;
    final f = q.run('Copy', (_, p) async {
      report = p;
      await gate.future;
      return OpResult();
    });
    await pumpEventQueue();
    final before = notified;
    report(const OpProgress(1, 3, '/x'));
    expect(notified, before + 1);
    expect(q.progress!.done, 1);
    expect(q.progress!.total, 3);
    gate.complete();
    await f;
    await pumpEventQueue();
    expect(q.progress, isNull);
  });
}
