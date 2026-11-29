import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/platform/file_actions.dart';

import '../fixtures/fixtures.dart';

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

    final tree = await makeTree({'custom gcode /Hot+End, Fix & 180°.stl': 'x'});
    final dest = await Directory.systemTemp.createTemp('pb_dest');
    final zip = await actions.zipFolder(
      '${tree.path}/custom gcode ',
      dest.path,
    );
    // Folder name kept as-is, including the trailing space.
    expect(zip, '${dest.path}/custom gcode .zip');
    final names = ZipDecoder()
        .decodeBytes(await File(zip).readAsBytes())
        .files
        .map((f) => f.name)
        .toList();
    expect(names, ['custom gcode /Hot+End, Fix & 180°.stl']);
  });

  test('destDir inside the folder is rejected', () async {
    final tree = await makeTree({'P/a.txt': 'x', 'P/out/': ''});
    await expectLater(
      FileActions().zipFolder('${tree.path}/P', '${tree.path}/P/out'),
      throwsA(isA<FileActionException>()),
    );
    expect(Directory('${tree.path}/P/out').listSync(), isEmpty);
  });

  group('zipFolder', () {
    late Directory tree;
    late Directory dest;
    setUp(() async {
      tree = await makeTree({
        'P/files/a.stl': 'solid a',
        'P/.DS_Store': 'x',
        'P/.hidden/secret.txt': 'x',
        'P/readme.txt': 'hi',
      });
      dest = await Directory.systemTemp.createTemp('pb_dest');
      await Link('${tree.path}/P/link').create('/etc');
    });

    test(
      'zips relative to parent, skips hidden and symlinks, no clobber',
      () async {
        final actions = FileActions();
        final zip = await actions.zipFolder('${tree.path}/P', dest.path);
        expect(zip, '${dest.path}/P.zip');
        final names = ZipDecoder()
            .decodeBytes(await File(zip).readAsBytes())
            .files
            .map((f) => f.name)
            .toSet();
        expect(names, {'P/files/a.stl', 'P/readme.txt'});

        final zip2 = await actions.zipFolder('${tree.path}/P', dest.path);
        expect(zip2, '${dest.path}/P 2.zip');
        final zip3 = await actions.zipFolder('${tree.path}/P', dest.path);
        expect(zip3, '${dest.path}/P 3.zip');
      },
    );
  });
}
