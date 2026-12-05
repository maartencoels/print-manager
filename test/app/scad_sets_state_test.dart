import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/organize/file_operations.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

void main() {
  late Directory tree, support;
  late String r;
  late IndexDb db;
  late Indexer indexer;
  late AppState state;
  late FakeScadRenderer renderer;

  setUp(() async {
    tree = await makeTree({'box/box.scad': 'width = 100;\ncube(width);\n'});
    support = await Directory.systemTemp.createTemp('pb_support');
    r = tree.resolveSymbolicLinksSync();
    db = IndexDb.memory(root: r);
    renderer = FakeScadRenderer();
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
    await indexer.scadIdle();
  });

  tearDown(() async {
    state.dispose();
    await tree.delete(recursive: true);
    await support.delete(recursive: true);
  });

  test('rememberScadSet stores and requeues', () async {
    final scad = '$r/box/box.scad';
    final before = renderer.calls.where((c) => c.path == scad).length;
    state.rememberScadSet(scad, 'B');
    await indexer.scadIdle();
    expect(state.rememberedScadSet(scad), 'B');
    expect(renderer.calls.where((c) => c.path == scad).length, before + 1);
    state.rememberScadSet(scad, null);
    await indexer.scadIdle();
    expect(state.rememberedScadSet(scad), isNull);
  });
}
