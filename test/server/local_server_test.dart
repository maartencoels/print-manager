import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/formats/stl.dart';
import 'package:print_browser/server/local_server.dart';

import '../fixtures/fixtures.dart';

void main() {
  late Directory tmp;
  late String root;
  late LocalServer server;
  late HttpClient client;
  final bytes = Uint8List.fromList([1, 2, 3, 250, 251]);

  Future<Uint8List> loadAsset(String p) async {
    final f = File(p);
    if (!f.existsSync()) throw StateError('no asset $p');
    return f.readAsBytes();
  }

  Future<(int, String?, List<int>)> get(Uri uri) async {
    final res = await (await client.getUrl(uri)).close();
    final body = <int>[];
    await for (final c in res) {
      body.addAll(c);
    }
    return (res.statusCode, res.headers.contentType?.toString(), body);
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pb_srv');
    root = '${tmp.path}/root';
    await Directory('$root/sub').create(recursive: true);
    await File('$root/sub/Hot+End & 180°.stl').writeAsBytes(bytes);
    await File('$root/sub/Bambu part.3mf').writeAsBytes(componentThreeMf());
    await File('$root/sub/broken.3mf').writeAsBytes([1, 2, 3]);
    final garbage = utf8.encode('<<not xml');
    final emptyZip = Archive()
      ..addFile(ArchiveFile('3D/3dmodel.model', garbage.length, garbage));
    await File('$root/sub/empty.3mf')
        .writeAsBytes(ZipEncoder().encode(emptyZip));
    await File('${tmp.path}/outside.stl').writeAsBytes(bytes);
    await File('${tmp.path}/root2.stl').writeAsBytes(bytes);
    await Link('$root/escape').create(tmp.path);
    server = await LocalServer.start(root: root, loadAsset: loadAsset);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
    await tmp.delete(recursive: true);
  });

  test('serves a file with special characters', () async {
    final (code, type, body) = await get(
      server.fileUri('$root/sub/Hot+End & 180°.stl'),
    );
    expect(code, 200);
    expect(type, startsWith('model/stl'));
    expect(body, bytes);
  });

  test(
    'rejects outside, traversal, symlink escape and sibling prefix',
    () async {
      expect((await get(server.fileUri('${tmp.path}/outside.stl'))).$1, 403);
      expect((await get(server.fileUri('$root/../outside.stl'))).$1, 403);
      expect((await get(server.fileUri('$root/escape/outside.stl'))).$1, 403);
      expect((await get(server.fileUri('${tmp.path}/root2.stl'))).$1, 403);
    },
  );

  test('missing file outside root is 403, inside root 404', () async {
    expect((await get(server.fileUri('${tmp.path}/nope.stl'))).$1, 403);
    expect((await get(server.fileUri('$root/../nope.stl'))).$1, 403);
  });

  test('asset path traversal variants are 404', () async {
    final t = server.viewerUri('$root/x.stl').pathSegments.first;
    for (final tail in [
      '..%2F..%2Fpubspec.yaml',
      '%2e%2e/%2e%2e/pubspec.yaml',
      '..%5C..%5Cpubspec.yaml',
      '%2e%2e%2fvendor%2fthree.module.js',
      'vendor%2F..%2F..%2F..%2Fpubspec.yaml',
    ]) {
      final uri = Uri.parse(
        'http://127.0.0.1:${server.fileUri(root).port}'
        '/$t/viewer/$tail',
      );
      expect((await get(uri)).$1, 404, reason: tail);
    }
  });

  test('odd collection names round-trip', () async {
    final dir = '$root/custom gcode ';
    await Directory(dir).create();
    final path = '$dir/Hot+End, Fix & 180°.stl';
    await File(path).writeAsBytes(bytes);
    final (code, _, body) = await get(server.fileUri(path));
    expect(code, 200);
    expect(body, bytes);
  });

  test('missing file inside root is 404', () async {
    expect((await get(server.fileUri('$root/sub/none.stl'))).$1, 404);
  });

  test('wrong token is 404', () async {
    final u = server.fileUri('$root/sub/Hot+End & 180°.stl');
    final bad = u.replace(pathSegments: ['nottoken', 'file']);
    expect((await get(bad)).$1, 404);
  });

  test('viewer asset served with js content type', () async {
    final base = server.viewerUri('$root/sub/Hot+End & 180°.stl');
    final js = base.replace(
      pathSegments: [base.pathSegments.first, 'viewer', 'viewer.js'],
      query: '',
    );
    final (code, type, body) = await get(js);
    expect(code, 200);
    expect(type, startsWith('text/javascript'));
    expect(body, isNotEmpty);
    final vendor = base.replace(
      pathSegments: [
        base.pathSegments.first,
        'viewer',
        'vendor',
        'three.module.js',
      ],
      query: '',
    );
    expect((await get(vendor)).$1, 200);
  });

  test('viewerUri carries encoded file url', () {
    final u = server.viewerUri('$root/sub/Hot+End & 180°.stl');
    expect(u.path, endsWith('/viewer/index.html'));
    final inner = Uri.parse(u.queryParameters['file']!);
    expect(inner.path, endsWith('/file'));
    expect(inner.queryParameters['path'], '$root/sub/Hot+End & 180°.stl');
  });

  test('mesh route serves a 3MF as binary STL', () async {
    final (status, type, body) = await get(
      server.meshUri('$root/sub/Bambu part.3mf'),
    );
    expect(status, 200);
    expect(type, startsWith('model/stl'));
    expect(parseStl(Uint8List.fromList(body)).triangleCount, 1);
  });

  test(
    'mesh route: unparsable 3MF is 422, outside root 403, missing 404',
    () async {
      expect((await get(server.meshUri('$root/sub/broken.3mf'))).$1, 422);
      expect((await get(server.meshUri('${tmp.path}/outside.stl'))).$1, 403);
      expect((await get(server.meshUri('$root/sub/none.3mf'))).$1, 404);
    },
  );

  test('mesh route: a 3MF that parses to zero triangles is 422', () async {
    expect((await get(server.meshUri('$root/sub/empty.3mf'))).$1, 422);
  });

  test('viewerUri uses the mesh route for .3mf only', () {
    expect(
      server.viewerUri('$root/a.3MF').queryParameters['file'],
      contains('/mesh?'),
    );
    expect(
      server.viewerUri('$root/a.stl').queryParameters['file'],
      contains('/file?'),
    );
  });

  group('scad and generated', () {
    final stl = Uint8List.fromList([9, 8, 7]);
    late LocalServer scadServer;
    late List<String> scadCalls;
    String? scadResult;

    setUp(() async {
      scadCalls = [];
      scadResult = '${tmp.path}/render.stl';
      await File('$root/sub/a.scad').writeAsString('cube(1);');
      await File('${tmp.path}/out.scad').writeAsString('cube(1);');
      await File('${tmp.path}/render.stl').writeAsBytes(stl);
      scadServer = await LocalServer.start(
        root: root,
        loadAsset: loadAsset,
        scadMesh: (path) async {
          scadCalls.add(path);
          return scadResult;
        },
      );
    });

    tearDown(() => scadServer.close());

    Uri scadUri(String path) =>
        Uri.parse(scadServer.viewerUri(path).queryParameters['file']!);

    test('viewerUri points scad files at the scad route', () {
      expect(
        scadServer.viewerUri('/r/a.scad').queryParameters['file'],
        contains('/scad'),
      );
    });

    test('serves the rendered STL for a scad inside the root', () async {
      final (status, type, body) = await get(scadUri('$root/sub/a.scad'));
      expect(status, 200);
      expect(type, startsWith('model/stl'));
      expect(body, stl);
      expect(scadCalls.single, endsWith('sub/a.scad'));
    });

    test('422 when the render yields no mesh', () async {
      scadResult = null;
      final (status, _, _) = await get(scadUri('$root/sub/a.scad'));
      expect(status, 422);
    });

    test('503 with the reason when OpenSCAD is missing', () async {
      final missing = await LocalServer.start(
        root: root,
        loadAsset: loadAsset,
        scadMesh: (path) async {
          scadCalls.add(path);
          return scadResult;
        },
        scadUnavailable: 'OpenSCAD is missing',
      );
      addTearDown(missing.close);
      final url = missing
          .viewerUri('$root/sub/a.scad')
          .queryParameters['file']!;
      final (status, type, body) = await get(Uri.parse(url));
      expect(status, 503);
      expect(type, startsWith('text/plain'));
      expect(utf8.decode(body), 'OpenSCAD is missing');
      expect(scadCalls, isEmpty);
    });

    test('403 without rendering for a scad outside the root', () async {
      final (status, _, _) = await get(scadUri('${tmp.path}/out.scad'));
      expect(status, 403);
      expect(scadCalls, isEmpty);
    });

    test('generated serves only registered paths', () async {
      final gen = '${tmp.path}/gen.stl';
      await File(gen).writeAsBytes(stl);
      final other = '${tmp.path}/other.stl';
      await File(other).writeAsBytes(stl);
      final fileUrl = scadServer
          .generatedViewerUri(gen)
          .queryParameters['file']!;
      expect(fileUrl, contains('/generated'));
      final (ok, _, body) = await get(Uri.parse(fileUrl));
      expect(ok, 200);
      expect(body, stl);
      final base = Uri.parse(fileUrl);
      Uri generated(String path) =>
          base.replace(queryParameters: {'path': path});
      expect((await get(generated(other))).$1, 403);
      expect((await get(generated('${tmp.path}/root/../other.stl'))).$1, 403);
      expect((await get(generated('${tmp.path}/x/../gen.stl'))).$1, 200);
    });
  });
}
