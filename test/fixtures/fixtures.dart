import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Unit tetrahedron: 4 triangles, 9 doubles (3 vertices) each.
const List<List<double>> unitTetra = [
  [0, 0, 0, 0, 1, 0, 1, 0, 0],
  [0, 0, 0, 1, 0, 0, 0, 0, 1],
  [0, 0, 0, 0, 0, 1, 0, 1, 0],
  [1, 0, 0, 0, 1, 0, 0, 0, 1],
];

/// Builds a binary STL. [header] is written into the 80-byte header.
Uint8List binaryStl(List<List<double>> triangles, {String header = ''}) {
  final out = Uint8List(84 + 50 * triangles.length);
  final data = ByteData.sublistView(out);
  final h = header.codeUnits;
  for (var i = 0; i < h.length && i < 80; i++) {
    out[i] = h[i];
  }
  data.setUint32(80, triangles.length, Endian.little);
  var o = 84;
  for (final t in triangles) {
    o += 12; // normal left as zero
    for (var i = 0; i < 9; i++) {
      data.setFloat32(o, t[i], Endian.little);
      o += 4;
    }
    o += 2; // attribute byte count
  }
  return out;
}

/// Builds an ASCII STL.
String asciiStl(List<List<double>> triangles) {
  final b = StringBuffer('solid test\n');
  for (final t in triangles) {
    b.writeln('  facet normal 0 0 0');
    b.writeln('    outer loop');
    for (var v = 0; v < 3; v++) {
      b.writeln('      vertex ${t[v * 3]} ${t[v * 3 + 1]} ${t[v * 3 + 2]}');
    }
    b.writeln('    endloop');
    b.writeln('  endfacet');
  }
  b.writeln('endsolid test');
  return b.toString();
}

String _xmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Builds a 3MF archive with one tetra mesh per name in [objectNames]
/// (one unnamed object if empty). With [viaRels] the thumbnail is also
/// referenced from `_rels/.rels`.
Uint8List threeMf({
  Map<String, String> metadata = const {},
  List<String> objectNames = const [],
  Uint8List? thumbnail,
  String thumbnailPath = 'Metadata/thumbnail.png',
  bool viaRels = false,
  String? modelSettings,
}) {
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">\n',
  );
  metadata.forEach((k, v) {
    b.writeln('<metadata name="${_xmlEscape(k)}">${_xmlEscape(v)}</metadata>');
  });
  b.writeln('<resources>');
  final names = objectNames.isEmpty ? <String?>[null] : objectNames;
  for (var i = 0; i < names.length; i++) {
    final name = names[i];
    b.writeln(
      '<object id="${i + 1}" type="model"'
      '${name == null ? '' : ' name="${_xmlEscape(name)}"'}><mesh><vertices>',
    );
    final verts = <List<double>>[];
    final tris = <List<int>>[];
    for (final t in unitTetra) {
      final idx = <int>[];
      for (var v = 0; v < 3; v++) {
        final p = [t[v * 3], t[v * 3 + 1], t[v * 3 + 2]];
        var at = verts.indexWhere(
          (q) => q[0] == p[0] && q[1] == p[1] && q[2] == p[2],
        );
        if (at < 0) {
          verts.add(p);
          at = verts.length - 1;
        }
        idx.add(at);
      }
      tris.add(idx);
    }
    for (final v in verts) {
      b.writeln('<vertex x="${v[0]}" y="${v[1]}" z="${v[2]}"/>');
    }
    b.writeln('</vertices><triangles>');
    for (final t in tris) {
      b.writeln('<triangle v1="${t[0]}" v2="${t[1]}" v3="${t[2]}"/>');
    }
    b.writeln('</triangles></mesh></object>');
  }
  b.writeln('</resources><build>');
  for (var i = 0; i < names.length; i++) {
    b.writeln('<item objectid="${i + 1}"/>');
  }
  b.writeln('</build></model>');

  final archive = Archive();
  void add(String path, List<int> data) =>
      archive.addFile(ArchiveFile(path, data.length, data));
  add('3D/3dmodel.model', utf8.encode(b.toString()));
  if (viaRels) {
    add(
      '_rels/.rels',
      utf8.encode(
        '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>'
        '<Relationship Target="/$thumbnailPath" Id="rel1" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail"/>'
        '</Relationships>',
      ),
    );
  }
  if (thumbnail != null) add(thumbnailPath, thumbnail);
  if (modelSettings != null) {
    add('Metadata/model_settings.config', utf8.encode(modelSettings));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// A component-style 3MF: the build item references an object whose mesh
/// lives in `3D/Objects/o.model` (one triangle, shifted +5 in X).
Uint8List componentThreeMf() {
  const obj = '''<model><resources><object id="1"><mesh><vertices>
<vertex x="0" y="0" z="0"/><vertex x="1" y="0" z="0"/><vertex x="0" y="1" z="0"/>
</vertices><triangles><triangle v1="0" v2="1" v3="2"/></triangles></mesh></object></resources></model>''';
  const root = '''<model><resources>
<object id="2" name="Split"><components><component p:path="/3D/Objects/o.model" objectid="1" transform="1 0 0 0 1 0 0 0 1 5 0 0"/></components></object>
</resources><build><item objectid="2"/></build></model>''';
  final a = Archive();
  for (final e in {
    '3D/3dmodel.model': root,
    '3D/Objects/o.model': obj,
  }.entries) {
    final d = utf8.encode(e.value);
    a.addFile(ArchiveFile(e.key, d.length, d));
  }
  return Uint8List.fromList(ZipEncoder().encode(a));
}

/// Creates a temp directory holding [files] (relative path -> `Uint8List` or
/// `String` content). Intermediate folders are created; a key ending in `/`
/// creates an empty folder. The caller deletes the directory.
Future<Directory> makeTree(Map<String, Object> files) async {
  final dir = await Directory.systemTemp.createTemp('pb_tree');
  for (final e in files.entries) {
    if (e.key.endsWith('/')) {
      await Directory('${dir.path}/${e.key}').create(recursive: true);
      continue;
    }
    final f = File('${dir.path}/${e.key}');
    await f.parent.create(recursive: true);
    final v = e.value;
    await f.writeAsBytes(v is String ? utf8.encode(v) : v as Uint8List);
  }
  return dir;
}
