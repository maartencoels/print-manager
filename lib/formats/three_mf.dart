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
final _objectRe = RegExp(r'<object\b([^>]*?)(/>|>([\s\S]*?)</object>)');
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

Uint8List _bytes(ArchiveFile f) => Uint8List.fromList(f.content as List<int>);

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
  for (final m in _objectRe.allMatches(xml)) {
    final name = _attrs(m[1]!)['name'];
    if (name != null && name.isNotEmpty) names.add(_decode(name));
  }

  return ThreeMfInfo(
    metadata: metadata,
    objectNames: names,
    thumbnail: _findThumbnail(archive),
  );
}

Uint8List? _findThumbnail(Archive archive) {
  final rels = _file(archive, '_rels/.rels');
  if (rels != null) {
    for (final m in _relRe.allMatches(_text(rels))) {
      final a = _attrs(m[1]!);
      if (a['Type'] == _thumbRelType && a['Target'] != null) {
        final f = _file(archive, a['Target']!);
        if (f != null) return _bytes(f);
      }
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

class _Obj {
  final List<double> verts = []; // local mesh triangles, 9 per triangle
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

/// Applies [a] after [b]: result = b then a (row-vector convention:
/// p' = p * b * a).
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

Map<String, _Obj> _parseObjects(String xml) {
  final out = <String, _Obj>{};
  for (final m in _objectRe.allMatches(xml)) {
    final id = _attrs(m[1]!)['id'];
    final body = m[3];
    if (id == null || body == null) continue;
    final obj = _Obj();
    final vs = <double>[];
    for (final v in _vertexRe.allMatches(body)) {
      final a = _attrs(v[1]!);
      vs
        ..add(double.tryParse(a['x'] ?? '') ?? 0)
        ..add(double.tryParse(a['y'] ?? '') ?? 0)
        ..add(double.tryParse(a['z'] ?? '') ?? 0);
    }
    for (final t in _triangleRe.allMatches(body)) {
      final a = _attrs(t[1]!);
      final idx = [a['v1'], a['v2'], a['v3']].map((s) => int.tryParse(s ?? ''));
      if (idx.any((i) => i == null || i < 0 || i * 3 + 2 >= vs.length)) {
        continue;
      }
      for (final i in idx) {
        obj.verts.addAll([vs[i! * 3], vs[i * 3 + 1], vs[i * 3 + 2]]);
      }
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

  final out = <double>[];

  void emit(String path, String id, List<double>? tf, int depth) {
    final obj = modelAt(path)?[id];
    if (obj == null || depth > 16) return;
    final v = obj.verts;
    if (tf == null) {
      out.addAll(v);
    } else {
      for (var i = 0; i + 2 < v.length; i += 3) {
        final x = v[i], y = v[i + 1], z = v[i + 2];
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
    for (final id in models['']!.keys) {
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
  return Mesh(Float32List.fromList(out));
}
