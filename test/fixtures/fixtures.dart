import 'dart:typed_data';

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
