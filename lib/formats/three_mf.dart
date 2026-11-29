import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../core/mesh.dart';

/// Cheap summary of a 3MF package (no geometry is decoded).
class ThreeMfInfo {
  const ThreeMfInfo({
    required this.metadata,
    required this.objectNames,
    this.thumbnail,
  });

  final Map<String, String> metadata;
  final List<String> objectNames;
  final Uint8List? thumbnail;
}

const _mainModel = '3D/3dmodel.model';
const _thumbRelType =
    'http://schemas.openxmlformats.org/package/2006/relationships/metadata/thumbnail';

final _attrRe = RegExp('([\\w:.-]+)\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')');
final _metadataRe = RegExp(
  '<metadata\\b([^>]*?)(?:/>|>([\\s\\S]*?)</metadata>)',
);
final _objectTagRe = RegExp(r'<object\b([^>]*)>');
final _objectBodyRe = RegExp(r'<object\b([^>]*?)(?:/>|>([\s\S]*?)</object>)');
final _metadataTagRe = RegExp(r'<metadata\b([^>]*)>');
final _vertexRe = RegExp(r'<vertex\b([^>]*)>');
final _triangleRe = RegExp(r'<triangle\b([^>]*)>');
final _componentRe = RegExp(r'<component\b([^>]*)>');
final _itemRe = RegExp(r'<item\b([^>]*)>');
final _relRe = RegExp(r'<Relationship\b([^>]*)>');

Map<String, String> _attrs(String s) => {
  for (final m in _attrRe.allMatches(s)) m[1]!: m[2] ?? m[3] ?? '',
};

String _decode(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'),
  (m) {
    final e = m[1]!;
    switch (e) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    final code = e.startsWith('#x')
        ? int.tryParse(e.substring(2), radix: 16)
        : int.tryParse(e.substring(1));
    return code == null || code > 0x10FFFF ? m[0]! : String.fromCharCode(code);
  },
);

Archive _open(Uint8List bytes) {
  try {
    return ZipDecoder().decodeBytes(bytes);
  } on FormatException {
    rethrow;
  } catch (e) {
    throw FormatException('Not a valid 3MF/ZIP file: $e');
  }
}

ArchiveFile? _file(Archive a, String path) {
  final p = path.startsWith('/') ? path.substring(1) : path;
  for (final f in a.files) {
    if (f.isFile && f.name == p) return f;
  }
  return null;
}

String _text(ArchiveFile f) {
  try {
    return utf8.decode(f.content as List<int>, allowMalformed: true);
  } catch (e) {
    throw FormatException('Cannot read ${f.name}: $e');
  }
}

Uint8List? _bytes(ArchiveFile f) {
  try {
    final b = Uint8List.fromList(f.content as List<int>);
    return b.isEmpty ? null : b; // empty = failed decode or useless
  } catch (_) {
    return null; // corrupt entry: degrade gracefully
  }
}

ThreeMfInfo readThreeMf(Uint8List bytes) {
  final archive = _open(bytes);
  final model = _file(archive, _mainModel);
  if (model == null) throw const FormatException('No 3D/3dmodel.model');
  final xml = _text(model);

  final metadata = <String, String>{};
  for (final m in _metadataRe.allMatches(xml)) {
    final name = _attrs(m[1]!)['name'];
    if (name == null || m[2] == null) continue;
    metadata[_decode(name)] = _decode(m[2]!.trim());
  }

  final names = <String>[];
  for (final m in _objectTagRe.allMatches(xml)) {
    final name = _attrs(m[1]!)['name'];
    if (name != null && name.isNotEmpty) names.add(_decode(name));
  }
  // Extra (Bambu) names are optional: a corrupt settings entry only drops
  // them.
  try {
    final settings = _file(archive, 'Metadata/model_settings.config');
    if (settings != null) {
      for (final m in _metadataTagRe.allMatches(_text(settings))) {
        final a = _attrs(m[1]!);
        final key = a['key'];
        final value = a['value'];
        if ((key == 'name' || key == 'plater_name') && value != null) {
          final v = _decode(value).trim();
          if (v.isNotEmpty) names.add(v);
        }
      }
    }
  } catch (_) {
    // keep the names found in the main model
  }

  return ThreeMfInfo(
    metadata: metadata,
    objectNames: names.toSet().toList(),
    thumbnail: _findThumbnail(archive),
  );
}

Uint8List? _findThumbnail(Archive archive) {
  final rels = _file(archive, '_rels/.rels');
  if (rels != null) {
    try {
      for (final m in _relRe.allMatches(_text(rels))) {
        final a = _attrs(m[1]!);
        if (a['Type'] == _thumbRelType && a['Target'] != null) {
          final f = _file(archive, a['Target']!);
          final b = f == null ? null : _bytes(f);
          if (b != null) return b;
        }
      }
    } on FormatException {
      // unreadable rels: fall through to well-known paths
    }
  }
  final fixed = _file(archive, 'Metadata/thumbnail.png');
  if (fixed != null) return _bytes(fixed);
  final plates =
      archive.files
          .where(
            (f) =>
                f.isFile &&
                f.name.startsWith('Metadata/plate_') &&
                f.name.endsWith('.png'),
          )
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));
  return plates.isEmpty ? null : _bytes(plates.first);
}

// --- mesh -----------------------------------------------------------------

/// Growable typed buffers (avoid boxed double and int lists).
class _F32 {
  Float32List data = Float32List(256);
  int length = 0;

  void add(double v) {
    if (length == data.length) {
      data = Float32List(data.length * 2)..setRange(0, length, data);
    }
    data[length++] = v;
  }
}

class _U32 {
  Uint32List data = Uint32List(256);
  int length = 0;

  void add(int v) {
    if (length == data.length) {
      data = Uint32List(data.length * 2)..setRange(0, length, data);
    }
    data[length++] = v;
  }
}

class _Obj {
  final _F32 verts = _F32(); // xyz per vertex
  final _U32 tris = _U32(); // 3 indices per triangle
  final List<_Comp> components = [];
}

class _Comp {
  _Comp(this.path, this.id, this.transform);
  final String path;
  final String id;
  final List<double>? transform;
}

List<double>? _parseTransform(String? s) {
  if (s == null) return null;
  final v = s
      .trim()
      .split(RegExp(r'\s+'))
      .map(double.tryParse)
      .whereType<double>()
      .toList();
  return v.length == 12 ? v : null;
}

/// p' = p * b * a (row-vector convention): [b] applies first, then [a].
List<double>? _compose(List<double>? b, List<double>? a) {
  if (b == null) return a;
  if (a == null) return b;
  final r = List<double>.filled(12, 0);
  for (var row = 0; row < 4; row++) {
    for (var col = 0; col < 3; col++) {
      double sum = 0;
      for (var k = 0; k < 3; k++) {
        final bv = row < 3 ? b[row * 3 + k] : b[9 + k];
        sum += bv * a[k * 3 + col];
      }
      if (row == 3) sum += a[9 + col];
      r[row * 3 + col] = sum;
    }
  }
  return r;
}

/// Scans `name="value"` pairs in [s] without allocating a map. [onAttr]
/// receives the name and the value range.
void _scanAttrs(
  String s,
  void Function(String name, int start, int end) onAttr,
) {
  final n = s.length;
  var i = 0;
  while (i < n) {
    // Skip to start of a name.
    while (i < n && !_isNameChar(s.codeUnitAt(i))) {
      i++;
    }
    final ns = i;
    while (i < n && _isNameChar(s.codeUnitAt(i))) {
      i++;
    }
    if (i == ns) break;
    final name = s.substring(ns, i);
    while (i < n && s.codeUnitAt(i) == 0x20) {
      i++;
    }
    if (i >= n || s.codeUnitAt(i) != 0x3D) continue;
    i++;
    while (i < n && s.codeUnitAt(i) == 0x20) {
      i++;
    }
    if (i >= n) break;
    final q = s.codeUnitAt(i);
    if (q != 0x22 && q != 0x27) continue;
    final vs = ++i;
    while (i < n && s.codeUnitAt(i) != q) {
      i++;
    }
    onAttr(name, vs, i);
    i++;
  }
}

bool _isNameChar(int c) =>
    (c >= 0x30 && c <= 0x39) ||
    (c >= 0x41 && c <= 0x5A) ||
    (c >= 0x61 && c <= 0x7A) ||
    c == 0x5F ||
    c == 0x3A ||
    c == 0x2E ||
    c == 0x2D;

Map<String, _Obj> _parseObjects(String xml) {
  final out = <String, _Obj>{};
  for (final m in _objectBodyRe.allMatches(xml)) {
    final id = _attrs(m[1]!)['id'];
    final body = m[2];
    if (id == null || body == null) continue;
    final obj = _Obj();
    var vertexCount = 0;
    for (final v in _vertexRe.allMatches(body)) {
      final a = v[1]!;
      var x = 0.0, y = 0.0, z = 0.0;
      _scanAttrs(a, (name, s, e) {
        if (name == 'x') {
          x = double.tryParse(a.substring(s, e)) ?? 0;
        } else if (name == 'y') {
          y = double.tryParse(a.substring(s, e)) ?? 0;
        } else if (name == 'z') {
          z = double.tryParse(a.substring(s, e)) ?? 0;
        }
      });
      obj.verts
        ..add(x)
        ..add(y)
        ..add(z);
      vertexCount++;
    }
    for (final t in _triangleRe.allMatches(body)) {
      final a = t[1]!;
      var v1 = -1, v2 = -1, v3 = -1;
      _scanAttrs(a, (name, s, e) {
        if (name == 'v1') {
          v1 = int.tryParse(a.substring(s, e)) ?? -1;
        } else if (name == 'v2') {
          v2 = int.tryParse(a.substring(s, e)) ?? -1;
        } else if (name == 'v3') {
          v3 = int.tryParse(a.substring(s, e)) ?? -1;
        }
      });
      if (v1 < 0 || v2 < 0 || v3 < 0) continue;
      if (v1 >= vertexCount || v2 >= vertexCount || v3 >= vertexCount) continue;
      obj.tris
        ..add(v1)
        ..add(v2)
        ..add(v3);
    }
    for (final c in _componentRe.allMatches(body)) {
      final a = _attrs(c[1]!);
      final oid = a['objectid'];
      if (oid == null) continue;
      obj.components.add(
        _Comp(
          a['p:path'] ?? a['path'] ?? '',
          oid,
          _parseTransform(a['transform']),
        ),
      );
    }
    out[id] = obj;
  }
  return out;
}

Mesh readThreeMfMesh(Uint8List bytes) {
  final archive = _open(bytes);
  final main = _file(archive, _mainModel);
  if (main == null) throw const FormatException('No 3D/3dmodel.model');
  final mainXml = _text(main);

  // path ('' = main model) -> id -> object. Extra files are parsed lazily.
  final models = <String, Map<String, _Obj>>{'': _parseObjects(mainXml)};
  Map<String, _Obj>? modelAt(String path) {
    final key = path.startsWith('/') ? path.substring(1) : path;
    if (models.containsKey(key)) return models[key];
    final f = _file(archive, key);
    return models[key] = f == null ? <String, _Obj>{} : _parseObjects(_text(f));
  }

  final out = _F32();

  void emit(String path, String id, List<double>? tf, int depth) {
    final obj = modelAt(path)?[id];
    if (obj == null || depth > 16) return;
    final v = obj.verts.data;
    final t = obj.tris.data;
    for (var i = 0; i < obj.tris.length; i++) {
      final o = t[i] * 3;
      final x = v[o], y = v[o + 1], z = v[o + 2];
      if (tf == null) {
        out
          ..add(x)
          ..add(y)
          ..add(z);
      } else {
        out
          ..add(x * tf[0] + y * tf[3] + z * tf[6] + tf[9])
          ..add(x * tf[1] + y * tf[4] + z * tf[7] + tf[10])
          ..add(x * tf[2] + y * tf[5] + z * tf[8] + tf[11]);
      }
    }
    for (final c in obj.components) {
      emit(
        c.path.isEmpty ? path : c.path,
        c.id,
        _compose(c.transform, tf),
        depth + 1,
      );
    }
  }

  final items = _itemRe.allMatches(mainXml).toList();
  if (items.isEmpty) {
    for (final id in models['']!.keys.toList()) {
      emit('', id, null, 0);
    }
  } else {
    for (final m in items) {
      final a = _attrs(m[1]!);
      final id = a['objectid'];
      if (id == null) continue;
      emit(
        a['p:path'] ?? a['path'] ?? '',
        id,
        _parseTransform(a['transform']),
        0,
      );
    }
  }
  return Mesh(out.data.sublist(0, out.length - out.length % 9)); // trimmed
}
