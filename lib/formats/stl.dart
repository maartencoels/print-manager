import 'dart:typed_data';

import '../core/mesh.dart';

/// Parses binary or ASCII STL. Throws [FormatException] if unparsable.
Mesh parseStl(Uint8List bytes) {
  if (bytes.length >= 84) {
    final data = ByteData.sublistView(bytes);
    final count = data.getUint32(80, Endian.little);
    if (bytes.length == 84 + 50 * count) return _parseBinary(data, count);
  }
  return _parseAscii(bytes);
}

Mesh _parseBinary(ByteData data, int count) {
  if (count == 0) throw const FormatException('STL contains no triangles');
  final out = Float32List(count * 9);
  var o = 84;
  var k = 0;
  for (var t = 0; t < count; t++) {
    o += 12; // skip normal
    for (var i = 0; i < 9; i++) {
      out[k++] = data.getFloat32(o, Endian.little);
      o += 4;
    }
    o += 2; // attribute byte count
  }
  return Mesh(out);
}

bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D;

Mesh _parseAscii(Uint8List b) {
  const kw = [0x76, 0x65, 0x72, 0x74, 0x65, 0x78]; // "vertex"
  final n = b.length;
  var out = Float32List(9 * 1024);
  var len = 0;
  var i = 0;

  // Reads the next whitespace-delimited token as a number.
  double nextNumber() {
    while (i < n && _isSpace(b[i])) {
      i++;
    }
    final start = i;
    while (i < n && !_isSpace(b[i])) {
      i++;
    }
    if (start == i) throw const FormatException('Truncated ASCII STL');
    final v = double.tryParse(String.fromCharCodes(b, start, i));
    if (v == null || !v.isFinite) {
      throw const FormatException('Invalid number in ASCII STL');
    }
    return v;
  }

  while (i + 6 < n) {
    if (b[i] == kw[0] &&
        b[i + 1] == kw[1] &&
        b[i + 2] == kw[2] &&
        b[i + 3] == kw[3] &&
        b[i + 4] == kw[4] &&
        b[i + 5] == kw[5] &&
        _isSpace(b[i + 6]) &&
        (i == 0 || _isSpace(b[i - 1]))) {
      i += 6;
      if (len + 3 > out.length) {
        final grown = Float32List(out.length * 2);
        grown.setRange(0, len, out);
        out = grown;
      }
      out[len++] = nextNumber();
      out[len++] = nextNumber();
      out[len++] = nextNumber();
    } else {
      i++;
    }
  }
  final triangles = len ~/ 9;
  if (triangles == 0) throw const FormatException('No triangles found in STL');
  return Mesh(out.sublist(0, triangles * 9)); // trimmed copy
}

/// Encodes [mesh] as binary STL (zero header, zero normals, zero attributes).
Uint8List encodeBinaryStl(Mesh mesh) {
  final count = mesh.triangleCount;
  final out = Uint8List(84 + 50 * count);
  final data = ByteData.sublistView(out);
  data.setUint32(80, count, Endian.little);
  var o = 84;
  var k = 0;
  for (var t = 0; t < count; t++) {
    o += 12; // normal left as zero
    for (var i = 0; i < 9; i++) {
      data.setFloat32(o, mesh.vertices[k++], Endian.little);
      o += 4;
    }
    o += 2; // attribute byte count
  }
  return out;
}
