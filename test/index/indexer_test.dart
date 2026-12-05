import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

Uint8List jpg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 8)));
Uint8List png() =>
    Uint8List.fromList(img.encodePng(img.Image(width: 8, height: 8)));

void main() {
  late Directory tree;
  late Directory thumbs;
  late String root;
  late IndexDb db;
  late Indexer indexer;
  late List<(String, ExtractEvent)> events;
  var pdfThrowsFor = <String>{};
  late FakeScadRenderer scad;

  Future<void> setUpTree(Map<String, Object> files) async {
    tree = await makeTree(files);
    thumbs = await Directory.systemTemp.createTemp('pb_thumbs');
    root = tree.path;
    db = IndexDb.memory(root: root);
    events = [];
    pdfThrowsFor = {};
    scad = FakeScadRenderer();
    indexer = Indexer(
      root: root,
      scad: scad,
      db: db,
      thumbsDir: '${thumbs.path}/thumbs',
      pdfText: (path) async {
        if (pdfThrowsFor.any(path.endsWith)) throw StateError('boom');
        return 'pdf words';
      },
      onExtract: (path, e) => events.add((path, e)),
    );
  }

  tearDown(() async {
    Process.runSync('chmod', ['-R', '755', tree.path]);
    indexer.dispose();
    db.close();
    await tree.delete(recursive: true);
    await thumbs.delete(recursive: true);
  });

  Map<String, Object> basicTree() => {
    'p/files/a.stl': binaryStl(unitTetra),
    'p/images/x_preview_featured.jpg': jpg(),
    'p/README.txt': 'hello readme',
    'p/m.3mf': threeMf(metadata: {'Title': 'Dragon Bracket'}),
    'p/doc.pdf': 'pdf',
    '.DS_Store': 'x',
  };

  void bump(String path) {
    final f = File(path);
    f.setLastModifiedSync(f.lastModifiedSync().add(const Duration(seconds: 5)));
  }

  group('scad thumbnails', () {
    late File stl;
    setUp(() {
      stl = File('${Directory.systemTemp.createTempSync('pb_stl').path}/o.stl')
        ..writeAsBytesSync(binaryStl(unitTetra));
    });
    tearDown(() => stl.parent.deleteSync(recursive: true));

    String thumbOf(String path) => db.get(path)!.thumbPath!;

    test(
      'a rendered scad gets a thumbnail and its folder is a project',
      () async {
        await setUpTree({'f/x.scad': 'cube(1);'});
        scad.results['$root/f/x.scad'] = ScadOk(stl.path);
        final stats = await indexer.scan();
        await indexer.scadIdle();
        expect(stats.failed, 0);
        expect(File(thumbOf('$root/f/x.scad')).existsSync(), isTrue);
        expect(db.roleOf('$root/f'), FolderRole.project);
      },
    );

    test('an empty render has no thumbnail and is not a failure', () async {
      await setUpTree({'f/x.scad': 'module m(){}'});
      scad.results['$root/f/x.scad'] = ScadEmpty('log');
      final stats = await indexer.scan();
      await indexer.scadIdle();
      expect(stats.failed, 0);
      expect(db.get('$root/f/x.scad')!.thumbPath, isNull);
      expect(db.roleOf('$root/f'), isNot(FolderRole.project));
    });

    test(
      'a render error leaves no thumbnail (scan has already returned)',
      () async {
        await setUpTree({'f/x.scad': 'bad('});
        scad.results['$root/f/x.scad'] = ScadError('log');
        await indexer.scan();
        await indexer.scadIdle();
        expect(db.get('$root/f/x.scad')!.thumbPath, isNull);
        expect(db.roleOf('$root/f'), isNot(FolderRole.project));
      },
    );

    test(
      'a refresh of another folder completes while a render is blocked',
      () async {
        await setUpTree({'f/x.scad': 'cube(1);', 'g/a.txt': 'hi'});
        final path = '$root/f/x.scad';
        scad.results[path] = ScadOk(stl.path);
        final hold = scad.holds[path] = Completer<void>();
        await indexer.scan();
        expect(scad.calls.map((c) => c.path), [path]);
        expect(db.get(path)!.thumbPath, isNull);

        File('$root/g/b.txt').writeAsStringSync('new');
        final stats = await indexer.refreshFolder('$root/g');
        expect(stats.added, 1);
        expect(db.get(path)!.thumbPath, isNull);

        hold.complete();
        await indexer.scadIdle();
        expect(File(thumbOf(path)).existsSync(), isTrue);
        expect(db.roleOf('$root/f'), FolderRole.project);
      },
    );

    test('a render result for a changed file is discarded', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      final hold = scad.holds[path] = Completer<void>();
      await indexer.scan();
      File(path).writeAsStringSync('cube(22);');
      bump(path);
      scad.holds.remove(path);
      await indexer.scan(); // supersedes the pending/running one
      // Let the new render commit first, then release the stale one.
      while (db.get(path)!.thumbPath == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      hold.complete();
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path, path]);
      // The thumbnail must be the key of the new fingerprint, not the stale one.
      final rec = db.get(path)!;
      final key = sha1
          .convert(utf8.encode('$path|${rec.size}|${rec.mtimeMs}|0'))
          .toString();
      expect(thumbOf(path), endsWith('/$key.png'));
      expect(File(thumbOf(path)).existsSync(), isTrue);
    });

    test('files indexed as another kind are re-extracted as scad', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      final st = File(path).statSync();
      db.upsert(
        EntryRecord(
          path: path,
          parent: '$root/f',
          name: 'x.scad',
          kind: FileKind.other,
          size: st.size,
          mtimeMs: st.modified.millisecondsSinceEpoch,
        ),
      );
      final stats = await indexer.scan();
      await indexer.scadIdle();
      expect(stats.updated, greaterThan(0));
      expect(db.get(path)!.kind, FileKind.scad);
      expect(db.get(path)!.thumbPath, isNotNull);
    });

    test('no renderer or an unavailable one never renders', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      scad.results['$root/f/x.scad'] = ScadOk(stl.path);
      scad.available = false;
      final stats = await indexer.scan();
      await indexer.scadIdle();
      expect(stats.failed, 0);
      expect(scad.calls, isEmpty);
      expect(db.get('$root/f/x.scad')!.thumbPath, isNull);

      final bareDb = IndexDb.memory(root: root);
      final bare = Indexer(
        root: root,
        db: bareDb,
        thumbsDir: '${thumbs.path}/thumbs2',
        pdfText: (_) async => '',
      );
      expect((await bare.scan()).failed, 0);
      bare.dispose();
      bareDb.close();
    });

    String sidecar(Map<String, Map<String, String>> sets) =>
        jsonEncode({'fileFormatVersion': '1', 'parameterSets': sets});

    test('sidecar change re-renders sibling scad', () async {
      await setUpTree({
        'f/x.scad': 'cube(1);',
        'f/x.json': sidecar({
          'Default': {'w': '1'},
        }),
      });
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      await indexer.scan();
      await indexer.scadIdle();
      final first = thumbOf(path);
      expect(scad.calls.map((c) => c.path), [path]);

      File('$root/f/x.json')
        ..writeAsStringSync(
          sidecar({
            'Default': {'w': '2'},
          }),
        )
        ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      await indexer.scan();
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path, path]);
      expect(thumbOf(path), isNot(first));
    });

    test('a Last used change does not render again', () async {
      final defaults = {
        'Default': {'w': '1'},
      };
      await setUpTree({'f/x.scad': 'cube(1);', 'f/x.json': sidecar(defaults)});
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      await indexer.scan();
      await indexer.scadIdle();
      final first = thumbOf(path);

      File('$root/f/x.json')
        ..writeAsStringSync(
          sidecar({
            ...defaults,
            'Last used': {'w': '9'},
          }),
        )
        ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      await indexer.scan();
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path]);
      expect(thumbOf(path), first);
    });

    test(
      'scads with the same name, size and mtime get their own thumbnail',
      () async {
        await setUpTree({'a/x.scad': 'cube(1);', 'b/x.scad': 'cube(1);'});
        final t = DateTime.fromMillisecondsSinceEpoch(1700000000000);
        File('$root/a/x.scad').setLastModifiedSync(t);
        File('$root/b/x.scad').setLastModifiedSync(t);
        scad.results['$root/a/x.scad'] = ScadOk(stl.path);
        scad.results['$root/b/x.scad'] = ScadOk(stl.path);
        await indexer.scan();
        await indexer.scadIdle();
        expect(scad.calls, hasLength(2));
        expect(thumbOf('$root/a/x.scad'), isNot(thumbOf('$root/b/x.scad')));
      },
    );

    test('an unavailable renderer leaves the scad to be retried', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      scad.available = false;
      await indexer.scan();
      await indexer.scadIdle();
      expect(db.get(path)!.thumbPath, isNull);
      expect(db.get(path)!.mtimeMs, 0);

      scad.available = true;
      await indexer.scan();
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path]);
      expect(File(thumbOf(path)).existsSync(), isTrue);
    });

    test('requeueScad renders a scad that failed before', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      final path = '$root/f/x.scad';
      scad.results[path] = ScadError('timed out');
      await indexer.scan();
      await indexer.scadIdle();
      expect(db.get(path)!.thumbPath, isNull);

      scad.results[path] = ScadOk(stl.path);
      indexer.requeueScad(path);
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path, path]);
      expect(File(thumbOf(path)).existsSync(), isTrue);
      expect(db.roleOf('$root/f'), FolderRole.project);

      indexer.requeueScad('$root/f/missing.scad'); // not indexed: ignored
      await indexer.scadIdle();
      expect(scad.calls, hasLength(2));
    });

    test('deleting the sidecar re-renders sibling scad', () async {
      await setUpTree({
        'f/x.scad': 'cube(1);',
        'f/x.json': sidecar({
          'Default': {'w': '1'},
        }),
      });
      final path = '$root/f/x.scad';
      scad.results[path] = ScadOk(stl.path);
      await indexer.scan();
      await indexer.scadIdle();
      final first = thumbOf(path);
      File('$root/f/x.json').deleteSync();
      await indexer.scan();
      await indexer.scadIdle();
      expect(scad.calls.map((c) => c.path), [path, path]);
      expect(thumbOf(path), isNot(first));
    });

    test(
      'scad thumbnail uses the remembered set and re-renders when it changes',
      () async {
        await setUpTree({'f/x.scad': 'cube(1);'});
        final path = '$root/f/x.scad';
        ParamSets()
          ..put('A', {'w': '1'})
          ..put('B', {'w': '2'})
          ..write(sidecarPathFor(path));
        scad.results[path] = ScadOk(stl.path);
        await indexer.scan();
        await indexer.scadIdle();
        expect(scad.calls.last, (path: path, remembered: null));
        final thumbA = thumbOf(path);

        db.setScadSet(path, 'B');
        indexer.requeueScad(path);
        await indexer.scadIdle();
        expect(scad.calls.last, (path: path, remembered: 'B'));
        expect(thumbOf(path), isNot(thumbA));
      },
    );

    test('a slow render of an older remembered set never commits over a newer '
        'one', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      final path = '$root/f/x.scad';
      ParamSets()
        ..put('B', {'w': '2'})
        ..put('C', {'w': '3'})
        ..write(sidecarPathFor(path));
      scad.results[path] = ScadOk(stl.path);
      await indexer.scan();
      await indexer.scadIdle();

      final hold = scad.holds[path] = Completer<void>();
      db.setScadSet(path, 'C');
      indexer.requeueScad(path);
      await Future<void>.delayed(Duration.zero);
      scad.holds.remove(path); // C is in flight; B renders freely
      db.setScadSet(path, 'B');
      indexer.requeueScad(path);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final thumbB = thumbOf(path);
      expect(
        scad.calls.map((c) => c.remembered),
        containsAllInOrder(['C', 'B']),
      );

      hold.complete();
      await indexer.scadIdle();
      expect(thumbOf(path), thumbB);
    });

    test('an unchanged second scan makes no render call', () async {
      await setUpTree({'f/x.scad': 'cube(1);'});
      scad.results['$root/f/x.scad'] = ScadOk(stl.path);
      await indexer.scan();
      await indexer.scadIdle();
      await indexer.scan();
      await indexer.scadIdle();
      expect(scad.calls, hasLength(1));
    });
  });

  test('an unrendered scad does not make its folder a project', () async {
    await setUpTree({'lib/helpers.scad': 'module m(){}'});
    await indexer.scan();
    expect(db.get('$root/lib/helpers.scad')!.kind, FileKind.scad);
    expect(db.roleOf('$root/lib'), isNot(FolderRole.project));
  });

  test('first scan indexes everything except hidden files', () async {
    await setUpTree(basicTree());
    final s = await indexer.scan();
    // folders: p, p/files, p/images; files: 5
    expect(s.added, 8);
    expect(s.updated + s.removed + s.failed, 0);
    expect(db.get('$root/.DS_Store'), isNull);
    expect(db.get(root), isNull);
    final a = db.get('$root/p/files/a.stl')!;
    expect(File(a.thumbPath!).existsSync(), isTrue);
    expect(db.search('pdf words').single.path, '$root/p');
    expect(db.search('dragon').single.path, '$root/p');
    expect(db.search('hello').single.path, '$root/p');
    expect(db.roleOf('$root/p'), FolderRole.project);
    // Featured image wins as the project thumbnail.
    final img = db.get('$root/p/images/x_preview_featured.jpg')!;
    expect(db.get('$root/p')!.thumbPath, img.thumbPath);
    // Nothing written below the root.
    expect(
      tree
          .listSync(recursive: true)
          .map((e) => e.path)
          .where((e) => e.contains('.png') || e.contains('.tmp')),
      isEmpty,
    );
  });

  test('unchanged rescan does nothing and parses nothing', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    events.clear();
    final s = await indexer.scan();
    expect([s.added, s.updated, s.removed, s.failed], [0, 0, 0, 0]);
    expect(events, isEmpty);
  });

  test('modified file counts as updated', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    File('$root/p/README.txt').writeAsStringSync('changed words');
    bump('$root/p/README.txt');
    final s = await indexer.scan();
    expect(s.updated, 1);
    expect(s.added, 0);
    expect(db.search('changed').length, 1);
  });

  test('deleted folder removes its entries', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    Directory('$root/p/files').deleteSync(recursive: true);
    final s = await indexer.scan();
    expect(s.removed, 2); // folder + a.stl
    expect(db.descendants('$root/p/files'), isEmpty);
    expect(db.get('$root/p/files'), isNull);
  });

  test('corrupt files are indexed without thumb or text', () async {
    await setUpTree({
      'w/bad.stl': Uint8List.fromList(List.generate(10, (i) => i * 17 + 3)),
      'w/bad.3mf': 'not a zip',
      'w/ok.pdf': 'pdf',
      'w/bad.pdf': 'pdf',
      'w/good.stl': binaryStl(unitTetra),
    });
    pdfThrowsFor = {'bad.pdf'};
    final s = await indexer.scan();
    expect(s.failed, 3);
    expect(s.added, 6); // failed files are still counted as added
    for (final n in ['bad.stl', 'bad.3mf', 'bad.pdf']) {
      final e = db.get('$root/w/$n')!;
      expect(e.thumbPath, isNull);
      expect(e.text, '');
    }
    expect(db.get('$root/w/good.stl')!.thumbPath, isNotNull);
    expect(db.search('pdf words').single.path, '$root/w');
  });

  test('odd names are indexed and searchable', () async {
    await setUpTree({
      'custom gcode /Hot+End, Fix & 180°.stl': binaryStl(unitTetra),
    });
    await indexer.scan();
    expect(db.search('hot end'), hasLength(1));
  });

  test('refreshFolder only diffs direct children', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    File('$root/p/new.stl').writeAsBytesSync(binaryStl(unitTetra));
    Directory('$root/p/extra').createSync();
    File('$root/p/extra/b.stl').writeAsBytesSync(binaryStl(unitTetra));
    final old = db.get('$root/p/files/a.stl')!;
    File('$root/p/files/a.stl')
        .writeAsBytesSync(binaryStl([...unitTetra, unitTetra.first]));
    bump('$root/p/files/a.stl');

    final s = await indexer.refreshFolder('$root/p');
    expect(s.added, 3); // new.stl, extra, extra/b.stl
    expect(s.updated, 0);
    expect(db.get('$root/p/new.stl'), isNotNull);
    expect(db.get('$root/p/extra/b.stl')!.thumbPath, isNotNull);
    final stale = db.get('$root/p/files/a.stl')!;
    expect(stale.size, old.size);
    expect(stale.mtimeMs, old.mtimeMs);

    final full = await indexer.scan();
    expect(full.updated, 1);
  });

  test('refreshFolder removes deleted children', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    Directory('$root/p/images').deleteSync(recursive: true);
    final s = await indexer.refreshFolder('$root/p');
    expect(s.removed, 2);
    expect(db.get('$root/p/images'), isNull);
  });

  test('moved model is not re-rendered', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    Directory('$root/q').createSync();
    File('$root/p/files/a.stl').renameSync('$root/q/a.stl'); // keeps mtime
    events.clear();
    await indexer.scan();
    expect(db.get('$root/p/files/a.stl'), isNull);
    expect(File(db.get('$root/q/a.stl')!.thumbPath!).existsSync(), isTrue);
    expect(events, [('$root/q/a.stl', ExtractEvent.thumbnailCacheHit)]);
  });

  test('renamed folder drops old paths', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    Directory('$root/p').renameSync('$root/p2');
    await indexer.scan();
    expect(
      db.descendants(root).where((e) => e.path.startsWith('$root/p/')),
      isEmpty,
    );
    expect(db.get('$root/p'), isNull);
    expect(db.get('$root/p2/files/a.stl'), isNotNull);
    expect(db.roleOf('$root/p2'), FolderRole.project);
  });

  test('folder thumbnail falls back through 3MF thumb then STL', () async {
    await setUpTree({
      'a/x.stl': binaryStl(unitTetra),
      'b/x.stl': binaryStl(unitTetra),
      'b/y.3mf': threeMf(thumbnail: png()),
    });
    await indexer.scan();
    expect(db.get('$root/a')!.thumbPath, db.get('$root/a/x.stl')!.thumbPath);
    expect(db.get('$root/b')!.thumbPath, db.get('$root/b/y.3mf')!.thumbPath);
  });

  test('overrides recompute roles and emit changes', () async {
    await setUpTree({
      'c/a/x.stl': binaryStl(unitTetra),
      'c/b/y.stl': binaryStl(unitTetra),
    });
    await indexer.scan();
    expect(db.roleOf('$root/c'), FolderRole.category);
    final changed = indexer.changes.first;
    indexer.setOverrides({'$root/c': true});
    await changed;
    expect(db.roleOf('$root/c'), FolderRole.project);
  });

  test(
    'concurrent scans are serialized and share the queued follow-up',
    () async {
      await setUpTree(basicTree());
      final a = indexer.scan();
      await Future<void>.delayed(Duration.zero); // `a` is now running
      final b = indexer.scan();
      final c = indexer.scan();
      expect(identical(b, c), isTrue);
      final sa = await a;
      final sb = await b;
      expect(sa.added, 8);
      expect(sb.added, 0);
    },
  );

  test('2,500 files rescan unchanged in under a second', () async {
    await setUpTree({for (var i = 0; i < 2500; i++) 'd${i % 50}/f$i.dat': 'x'});
    final first = await indexer.scan();
    expect(first.added, 2550);
    final sw = Stopwatch()..start();
    final s = await indexer.scan();
    sw.stop();
    expect(s.changedAnything, isFalse);
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('kinds are classified', () async {
    await setUpTree({'a.md': '# hi there'});
    await indexer.scan();
    expect(db.get('$root/a.md')!.kind, FileKind.markdown);
    expect(db.search('there'), hasLength(1));
  });
  test('file replaced by folder (and back) converges', () async {
    await setUpTree({'p/x': 'plain file', 'p/a.stl': binaryStl(unitTetra)});
    await indexer.scan();
    expect(db.get('$root/p/x')!.kind, FileKind.other);
    File('$root/p/x').deleteSync();
    Directory('$root/p/x').createSync();
    File('$root/p/x/b.stl').writeAsBytesSync(binaryStl(unitTetra));
    final s = await indexer.scan();
    expect(s.removed, 1);
    expect(s.added, 2); // folder x and b.stl
    expect(db.get('$root/p/x')!.kind, FileKind.folder);
    expect(db.get('$root/p/x/b.stl')!.thumbPath, isNotNull);
    expect(db.roleOf('$root/p/x'), FolderRole.project);
    expect(db.roleOf('$root/p'), FolderRole.category);
    expect((await indexer.scan()).changedAnything, isFalse);

    Directory('$root/p/x').deleteSync(recursive: true);
    File('$root/p/x').writeAsStringSync('plain again');
    final back = await indexer.scan();
    expect(back.removed, 2);
    expect(db.get('$root/p/x')!.kind, FileKind.other);
    expect(db.get('$root/p/x/b.stl'), isNull);
    expect((await indexer.scan()).changedAnything, isFalse);
  });

  test('refreshFolder handles replaced entries too', () async {
    await setUpTree({'p/x': 'plain file', 'p/a.stl': binaryStl(unitTetra)});
    await indexer.scan();
    File('$root/p/x').deleteSync();
    Directory('$root/p/x').createSync();
    File('$root/p/x/b.stl').writeAsBytesSync(binaryStl(unitTetra));
    await indexer.refreshFolder('$root/p');
    expect(db.get('$root/p/x')!.kind, FileKind.folder);
    expect(db.get('$root/p/x/b.stl'), isNotNull);
  });

  test('refreshFolder normalises and validates its argument', () async {
    await setUpTree(basicTree());
    await indexer.scan();
    File('$root/p/new.stl').writeAsBytesSync(binaryStl(unitTetra));
    final s = await indexer.refreshFolder('$root/p/');
    expect(s.added, 1);
    File('$root/top.txt').writeAsStringSync('top');
    expect((await indexer.refreshFolder(root)).added, 1);
    expect(() => indexer.refreshFolder('/tmp'), throwsArgumentError);
    expect(() => indexer.refreshFolder('${root}2/p'), throwsArgumentError);
  });

  test(
    'unreadable directories count as failed and keep their entries',
    () async {
      await setUpTree({
        'p/a.stl': binaryStl(unitTetra),
        'q/secret/b.stl': binaryStl(unitTetra),
      });
      await indexer.scan();
      Process.runSync('chmod', ['000', '$root/q/secret']);
      final s = await indexer.scan();
      expect(s.failed, 1);
      expect(s.removed, 0);
      expect(db.get('$root/q/secret/b.stl'), isNotNull);
    },
  );

  test('rows appear and changes fire before extraction finishes', () async {
    await setUpTree({
      for (var i = 0; i < 90; i++) 'p/files/m$i.stl': binaryStl(unitTetra),
    });
    var changeCount = 0;
    final atStart = <String, bool>{};
    final changesSeen = <int>[];
    indexer = Indexer(
      root: root,
      db: db,
      thumbsDir: '${thumbs.path}/thumbs',
      pdfText: (_) async => '',
      onExtract: (path, e) {
        if (e != ExtractEvent.parsed) return;
        atStart[path] = db.get(path) != null;
        changesSeen.add(changeCount);
      },
    );
    final sub = indexer.changes.listen((_) => changeCount++);
    final s = await indexer.scan();
    await sub.cancel();
    expect(s.added, 90 + 2); // files + 'p' and 'p/files'
    expect(atStart, hasLength(90));
    expect(atStart.values.every((v) => v), isTrue);
    // The structure phase announced a change before the first batch of
    // extractions had finished, and each finished batch announced another.
    expect(changesSeen.last, greaterThanOrEqualTo(2));
    expect(changeCount, greaterThanOrEqualTo(3));
    // Every file ends with a thumbnail and a real mtime.
    final rows = db.descendants(root, kinds: {FileKind.stl});
    expect(rows.every((e) => e.thumbPath != null && e.mtimeMs > 0), isTrue);
    expect((await indexer.scan()).changedAnything, isFalse);
  });

  group('folder info', () {
    Map<String, Object> catTree() => {
      'C/P1/a.stl': binaryStl(unitTetra),
      'C/P2/b.stl': binaryStl(unitTetra),
    };

    test('scan fills folder info', () async {
      await setUpTree(catTree());
      await indexer.scan();
      final info = db.folderInfo('$root/C')!;
      expect(info.projectCount, 2);
      expect(info.mosaic.length, 2);
      expect(db.folderInfo(root), isNull);
    });

    test('moving a project updates the category info', () async {
      await setUpTree(catTree());
      final older = DateTime(2020, 1, 1);
      final newer = DateTime(2021, 1, 1);
      File('$root/C/P1/a.stl').setLastModifiedSync(older);
      File('$root/C/P2/b.stl').setLastModifiedSync(newer);
      await indexer.scan();
      expect(db.folderInfo('$root/C')!.newestMs, newer.millisecondsSinceEpoch);
      Directory('$root/D').createSync();
      Directory('$root/C/P2').renameSync('$root/D/P2');
      await indexer.refreshFolder('$root/C');
      await indexer.refreshFolder('$root/D');
      final c = db.folderInfo('$root/C')!;
      expect(c.projectCount, 1);
      expect(c.mosaic.length, 1);
      expect(c.newestMs, older.millisecondsSinceEpoch);
      final d = db.folderInfo('$root/D')!;
      expect(d.projectCount, 1);
      expect(d.newestMs, newer.millisecondsSinceEpoch);
    });

    test('existing index without folder info gets filled', () async {
      await setUpTree(catTree());
      await indexer.scan();
      db.putFolderInfos({}, db.folderInfos().keys.toList());
      expect(db.folderInfo('$root/C'), isNull);
      indexer.dispose();
      indexer = Indexer(
        root: root,
        db: db,
        thumbsDir: '${thumbs.path}/thumbs',
        pdfText: (_) async => '',
      );
      var fired = 0;
      indexer.changes.listen((_) => fired++);
      await indexer.scan();
      await Future<void>.delayed(Duration.zero);
      expect(db.folderInfo('$root/C'), isNotNull);
      expect(fired, greaterThan(0));
    });
  });

  test('dispose mid-scan stops quietly without touching the db', () async {
    await setUpTree({
      for (var i = 0; i < 90; i++) 'p/m$i.stl': binaryStl(unitTetra),
    });
    final disposeAt = Completer<void>();
    indexer = Indexer(
      root: root,
      db: db,
      thumbsDir: '${thumbs.path}/thumbs',
      pdfText: (_) async => '',
      onExtract: (path, e) {
        if (!disposeAt.isCompleted) disposeAt.complete();
      },
    );
    final scan = indexer.scan();
    await disposeAt.future;
    indexer.dispose();
    db.close();
    await scan; // must complete normally, not throw "database closed"
    db = IndexDb.memory(root: root);
  });
}
