import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/formats/three_mf.dart';

import '../fixtures/fixtures.dart';

Uint8List _zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((k, v) {
    final d = utf8.encode(v);
    a.addFile(ArchiveFile(k, d.length, d));
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

void main() {
  final png = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

  test('reads metadata', () {
    final info = readThreeMf(
      threeMf(metadata: {'Title': 'Articulated Tree', 'Designer': 'X'}),
    );
    expect(info.metadata['Title'], 'Articulated Tree');
    expect(info.metadata['Designer'], 'X');
  });

  test('decodes entities in metadata and object names', () {
    final info = readThreeMf(
      threeMf(metadata: {'Title': 'Tom & Jerry <3'}, objectNames: ['A&B']),
    );
    expect(info.metadata['Title'], 'Tom & Jerry <3');
    expect(info.objectNames, ['A&B']);
  });

  test('reads object names', () {
    final info = readThreeMf(threeMf(objectNames: ['Star', 'Trunk']));
    expect(info.objectNames, ['Star', 'Trunk']);
  });

  test('finds thumbnail at Metadata/thumbnail.png', () {
    expect(readThreeMf(threeMf(thumbnail: png)).thumbnail, png);
  });

  test('finds thumbnail referenced only from rels', () {
    final info = readThreeMf(
      threeMf(
        thumbnail: png,
        thumbnailPath: 'Metadata/plate_1.png',
        viaRels: true,
      ),
    );
    expect(info.thumbnail, png);
  });

  test('falls back to first plate_*.png', () {
    final info = readThreeMf(
      threeMf(thumbnail: png, thumbnailPath: 'Metadata/plate_1.png'),
    );
    expect(info.thumbnail, png);
  });

  test('no thumbnail gives null', () {
    expect(readThreeMf(threeMf()).thumbnail, isNull);
  });

  test('non-zip throws FormatException', () {
    expect(
      () => readThreeMf(Uint8List.fromList(utf8.encode('hello'))),
      throwsFormatException,
    );
    expect(
      () => readThreeMfMesh(Uint8List.fromList(utf8.encode('hello'))),
      throwsFormatException,
    );
  });

  test('zip without model throws FormatException', () {
    expect(() => readThreeMf(_zip({'a.txt': 'x'})), throwsFormatException);
  });

  test('mesh from fixture has 4 triangles', () {
    expect(readThreeMfMesh(threeMf()).triangleCount, 4);
  });

  test('mesh handles reordered attributes, exponents and build transform', () {
    final bytes = _zip({
      '3D/3dmodel.model': '''<model><resources>
<object id="1"><mesh><vertices>
<vertex z="0" y="0" x="0"/><vertex x="1e0" y="0" z="0"/><vertex x="0" y="1.0E+0" z="0"/>
</vertices><triangles><triangle v3="2" v1="0" v2="1"/></triangles></mesh></object>
</resources><build><item objectid="1" transform="1 0 0 0 1 0 0 0 1 10 20 30"/></build></model>''',
    });
    final m = readThreeMfMesh(bytes);
    expect(m.triangleCount, 1);
    expect(m.bounds.minX, 10);
    expect(m.bounds.maxX, 11);
    expect(m.bounds.maxY, 21);
    expect(m.bounds.minZ, 30);
  });

  test('mesh follows components into 3D/Objects/*.model', () {
    const obj = '''<model><resources><object id="1"><mesh><vertices>
<vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/>
</vertices><triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object></resources></model>''';
    final bytes = _zip({
      '3D/3dmodel.model': '''<model><resources>
<object id="2" name="Split"><components><component p:path="/3D/Objects/o.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 5 0 0"/></components></object>
</resources><build><item objectid="2"/></build></model>''',
      '3D/Objects/o.model': obj,
    });
    final info = readThreeMf(bytes);
    expect(info.objectNames, ['Split']);
    final m = readThreeMfMesh(bytes);
    expect(m.triangleCount, 1);
    expect(m.bounds.minX, 5);
  });
}
