/// Reads and writes OpenSCAD's `<name>.json` parameter-set sidecar. Values are
/// stored as strings; strings are stored bare (no inner quotes), which is what
/// the OpenSCAD binary expects.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:print_browser/scad/scad_params.dart';

const defaultSetName = 'Default', lastUsedSetName = 'Last used';

/// The sidecar next to [scadPath]: same directory and name, `.json`.
String sidecarPathFor(String scadPath) {
  final dot = scadPath.lastIndexOf('.');
  final slash = scadPath.lastIndexOf(Platform.pathSeparator);
  final base = dot > slash ? scadPath.substring(0, dot) : scadPath;
  return '$base.json';
}

/// Cache key part for what a scad's default render reads from its sidecar:
/// a stable hash of the "Default" set (so writing "Last used" leaves it
/// unchanged), the sidecar's mtime in ms when it is unparsable, and 0 when it
/// is missing or has no "Default" set.
int sidecarStamp(String scadPath) {
  final file = File(sidecarPathFor(scadPath));
  try {
    if (file.statSync().type != FileSystemEntityType.file) return 0;
    final ParamSets? sets;
    try {
      sets = ParamSets.read(file.path);
    } on Exception {
      // FormatException, or a FileSystemException for bytes that are not
      // UTF-8: unparsable either way.
      return file.lastModifiedSync().millisecondsSinceEpoch;
    }
    final defaults = sets?.set(defaultSetName);
    if (defaults == null) return 0;
    final keys = defaults.keys.toList()..sort();
    final canonical = jsonEncode([
      for (final k in keys) [k, defaults[k]],
    ]);
    final digest = sha1.convert(utf8.encode(canonical)).bytes;
    // 48 bits: a positive int that is exact on every platform.
    var stamp = 0;
    for (var i = 0; i < 6; i++) {
      stamp = stamp * 256 + digest[i];
    }
    return stamp;
  } on FileSystemException {
    return 0;
  }
}

class ParamSets {
  ParamSets() : _doc = {'fileFormatVersion': '1', 'parameterSets': {}};
  ParamSets._(this._doc);

  /// The whole decoded JSON document, so unknown content survives a write.
  final Map<String, dynamic> _doc;

  Map<String, dynamic> get _sets {
    final s = _doc['parameterSets'];
    if (s is Map<String, dynamic>) return s;
    final fresh = <String, dynamic>{};
    _doc['parameterSets'] = fresh;
    return fresh;
  }

  /// Null if the file is missing; throws [FormatException] if unparsable.
  static ParamSets? read(String sidecarPath) {
    final file = File(sidecarPath);
    if (!file.existsSync()) return null;
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        'Parameter set file is not a JSON object',
        sidecarPath,
      );
    }
    final sets = decoded['parameterSets'];
    if (sets != null && sets is! Map<String, dynamic>) {
      throw FormatException('"parameterSets" is not an object', sidecarPath);
    }
    return ParamSets._(decoded);
  }

  Map<String, String>? set(String name) {
    final s = _sets[name];
    if (s is! Map) return null;
    return {
      for (final e in s.entries)
        if (e.value != null) e.key.toString(): e.value.toString(),
    };
  }

  void put(String name, Map<String, String> values) {
    _sets[name] = Map<String, String>.of(values);
  }

  /// Atomic: writes `<path>.tmp` beside the target, then renames over it.
  void write(String sidecarPath) {
    _doc.putIfAbsent('fileFormatVersion', () => '1');
    final tmp = File('$sidecarPath.tmp');
    tmp.writeAsStringSync(const JsonEncoder.withIndent('    ').convert(_doc));
    tmp.renameSync(sidecarPath);
  }
}

String encodeScadValue(Object v) {
  if (v is double && v.isFinite && v == v.truncateToDouble()) {
    return v.toInt().toString();
  }
  if (v is List) {
    return '[${v.map((e) => encodeScadValue(e as Object)).join(', ')}]';
  }
  return v.toString();
}

/// Decodes by the type of [p]'s default; falls back to the default on bad input.
Object decodeScadValue(String s, ScadParam p) {
  final d = p.defaultValue;
  if (d is bool) {
    return switch (s.trim()) {
      'true' => true,
      'false' => false,
      _ => d,
    };
  }
  if (d is num) return num.tryParse(s.trim()) ?? d;
  if (d is List) {
    final t = s.trim();
    if (!t.startsWith('[') || !t.endsWith(']')) return d;
    final inner = t.substring(1, t.length - 1).trim();
    if (inner.isEmpty) return d;
    final nums = inner.split(',').map((e) => num.tryParse(e.trim())).toList();
    if (nums.contains(null) || nums.length != d.length) return d;
    return nums.cast<num>();
  }
  return s;
}

Map<String, Object> effectiveValues(
  List<ScadParam> params,
  ParamSets? sets, {
  required bool preferLastUsed,
}) {
  final layers = [
    sets?.set(defaultSetName),
    if (preferLastUsed) sets?.set(lastUsedSetName),
  ];
  return {
    for (final p in params)
      p.name: () {
        var v = p.defaultValue;
        for (final layer in layers) {
          final raw = layer?[p.name];
          if (raw != null) v = decodeScadValue(raw, p);
        }
        return v;
      }(),
  };
}
