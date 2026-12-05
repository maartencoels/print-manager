import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/organize/file_operations.dart';
import 'package:print_browser/scad/openscad_renderer.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late Directory tree, cache, support;
  late String r;
  late IndexDb db;
  late Indexer indexer;
  late AppState state;

  setUp(() async {
    tree = await makeTree({
      'box/box.scad': 'width = 100; // [10:200]\ncube(width);\n',
    });
    cache = await Directory.systemTemp.createTemp('pb_scad_cache');
    support = await Directory.systemTemp.createTemp('pb_support');
    r = tree.resolveSymbolicLinksSync();
    db = IndexDb.memory(root: r);
    final renderer = FakeScadRenderer()
      // A generated model lives outside the root, like the render cache.
      ..valueResult = ScadOk(
        (File('${cache.path}/generated/1-0.stl')
              ..createSync(recursive: true)
              ..writeAsBytesSync(binaryStl(unitTetra)))
            .path,
      );
    indexer = Indexer(
      root: r,
      db: db,
      thumbsDir: '${support.path}/thumbs',
      pdfText: (_) async => '',
      scad: renderer,
    );
    state = AppState(
      settings: Settings(),
      settingsFile: File('${support.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: indexer),
      fileOpsFor: (root) => FileOperations(root: root, trash: (_) async {}),
      scad: renderer,
    );
    await state.chooseRoot(r);
    await indexer.scan();
  });

  tearDown(() async {
    state.dispose();
    await tree.delete(recursive: true);
    await cache.delete(recursive: true);
    await support.delete(recursive: true);
  });

  test('exportStl copies <stem>-<set>.stl into the root and the index shows '
      'it', () async {
    final scad = '$r/box/box.scad';
    File('$r/box/box.json').writeAsStringSync(
      '{"fileFormatVersion":"1","parameterSets":{"Wide":{"width":"100"}}}',
    );
    final c = state.customizerFor(scad);
    await c.ensureLoaded();
    expect(c.selectedSet, 'Wide');
    c.setValue('width', 120);
    await c.exportStl();

    final saved = '$r/box/box-Wide.stl';
    expect(File(saved).readAsBytesSync(), binaryStl(unitTetra));
    expect(db.get(saved)?.kind, FileKind.stl);
    expect(state.lastError, isNull);
    expect(state.rememberedScadSet(scad), 'Wide');
    expect(File('$r/box/box.json').readAsStringSync(), contains('"120"'));
    // The original and the cached render are untouched.
    expect(File(scad).existsSync(), isTrue);
    expect(File('${cache.path}/generated/1-0.stl').existsSync(), isTrue);
    expect(p.dirname(saved), p.dirname(scad));
  });
}
