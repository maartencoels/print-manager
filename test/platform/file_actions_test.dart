import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/platform/file_actions.dart';

void main() {
  test('open and reveal call /usr/bin/open', () async {
    final calls = <String>[];
    final actions = FileActions(
      run: (exe, args) async {
        calls.add([exe, ...args].join('|'));
        return ProcessResult(1, 0, '', '');
      },
    );
    await actions.open('/r/a b+°.stl');
    await actions.reveal('/r/a b+°.stl');
    expect(calls, [
      '/usr/bin/open|/r/a b+°.stl',
      '/usr/bin/open|-R|/r/a b+°.stl',
    ]);
  });

  test('non-zero exit code throws a descriptive exception', () async {
    final actions = FileActions(
      run: (exe, args) async => ProcessResult(1, 1, '', 'nope'),
    );
    await expectLater(
      actions.open('/r/x.stl'),
      throwsA(isA<FileActionException>()),
    );
    await expectLater(
      actions.reveal('/r/x.stl'),
      throwsA(isA<FileActionException>()),
    );
  });

  test('odd names: trailing-space folder, +, comma, &, degree', () async {
    final calls = <String>[];
    final actions = FileActions(
      run: (exe, args) async {
        calls.add(args.join('|'));
        return ProcessResult(1, 0, '', '');
      },
    );
    const odd = '/r/custom gcode /Hot+End, Fix & 180°.stl';
    await actions.open(odd);
    await actions.reveal(odd);
    expect(calls, [odd, '-R|$odd']);
  });
}
