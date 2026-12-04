/// State behind the Customize form for one `.scad` file: parameter values,
/// the sidecar's parameter sets, and generating / saving the result.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart';
import 'package:print_browser/scad/scad_params.dart';

enum CustomizeStatus { idle, rendering, done, failed }

class ScadCustomizer extends ChangeNotifier {
  ScadCustomizer({
    required this.scadPath,
    required ScadRenderService renderer,
    required Future<void> Function(String file, String destDir) copyInto,
    required void Function(String folder) refreshFolder,
  }) : _renderer = renderer,
       _copyInto = copyInto,
       _refreshFolder = refreshFolder;

  final String scadPath;
  final ScadRenderService _renderer;
  final Future<void> Function(String file, String destDir) _copyInto;
  final void Function(String folder) _refreshFolder;

  List<ScadParam> _params = const [];
  Map<String, Object> _values = {};
  String? _sidecarError;
  CustomizeStatus _status = CustomizeStatus.idle;
  String? _error;
  String? _generatedStl;
  Map<String, Object> _generatedValues = const {};
  RenderCancel? _cancel;
  int _generation = 0;
  int _saveCounter = 0;
  bool _disposed = false;

  List<ScadParam> get params => _params;
  Map<String, Object> get values => Map.unmodifiable(_values);
  String? get sidecarError => _sidecarError;
  CustomizeStatus get status => _status;
  String? get error => _error;
  String? get generatedStl => _generatedStl;

  String get _sidecar => sidecarPathFor(scadPath);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Reads the sidecar; sets [sidecarError] and returns null if unparsable.
  ParamSets? _readSets() {
    try {
      final sets = ParamSets.read(_sidecar);
      _sidecarError = null;
      return sets;
    } on FormatException {
      _sidecarError = _unreadable;
    } on FileSystemException {
      _sidecarError = _unreadable;
    }
    return null;
  }

  String get _unreadable =>
      'Could not read ${p.basename(_sidecar)}; parameter sets are not saved';

  Future<void> _read() async {
    _loadedScad = _scadFingerprint();
    _loadedSidecar = _renderer.sidecarStamp(scadPath);
    String source;
    try {
      source = await File(scadPath).readAsString();
    } on FileSystemException catch (e) {
      _params = const [];
      _values = {};
      _status = CustomizeStatus.failed;
      _error = 'Could not read ${p.basename(scadPath)}: ${e.message}';
      _notify();
      return;
    }
    _params = parseScadParams(source);
    final sets = _readSets();
    _values = effectiveValues(_params, sets, preferLastUsed: true);
    if (_status == CustomizeStatus.failed) {
      _status = _idleStatus;
      _error = null;
    }
    _notify();
  }

  /// The last [load], and the scad fingerprint and sidecar stamp it read.
  Future<void>? _load;
  String? _loadedScad;
  int? _loadedSidecar;

  /// The scad's size and mtime; null if it cannot be stat'ed. A single stat,
  /// so it is taken synchronously, like [ScadRenderService.sidecarStamp].
  String? _scadFingerprint() {
    try {
      final s = File(scadPath).statSync();
      if (s.type == FileSystemEntityType.notFound) return null;
      return '${s.size}|${s.modified.millisecondsSinceEpoch}';
    } on FileSystemException {
      return null;
    }
  }

  /// Loads on first use, and again when the scad or its sidecar's Default set
  /// changed since the last load (e.g. edited in desktop OpenSCAD). Never
  /// reloads while a render is running.
  Future<void> ensureLoaded() {
    final last = _load;
    if (last == null) return load();
    if (_status == CustomizeStatus.rendering) return last;
    final scad = _scadFingerprint();
    if (scad != null &&
        scad == _loadedScad &&
        _renderer.sidecarStamp(scadPath) == _loadedSidecar) {
      return last;
    }
    return load();
  }

  /// Reads the source and the sidecar. Last used wins over Default, which
  /// wins over the file's own values. See also [ensureLoaded].
  Future<void> load() => _load = _read();

  void setValue(String name, Object value) {
    _values = {..._values, name: value};
    _notify();
  }

  Map<String, String> _encoded() => {
    for (final e in _values.entries) e.key: encodeScadValue(e.value),
  };

  /// Writes [values] into set [name], keeping keys the .scad no longer has.
  /// Does nothing if the sidecar is unparsable.
  void _writeSet(String name, Map<String, String> values) {
    final sets = _readSets();
    if (_sidecarError != null) return;
    final doc = sets ?? ParamSets();
    doc.put(name, {...?doc.set(name), ...values});
    doc.write(_sidecar);
  }

  /// Cancels a running render first. Only the latest call's result is applied.
  Future<void> generate() async {
    _cancel?.cancel();
    final cancel = _cancel = RenderCancel();
    final mine = ++_generation;
    _status = CustomizeStatus.rendering;
    _error = null;
    _notify();
    final valuesUsed = _values;
    final encoded = _encoded();
    ScadResult result;
    try {
      result = await _renderer.renderValues(scadPath, encoded, cancel: cancel);
    } catch (e) {
      result = ScadError('$e');
    }
    if (mine != _generation || _disposed) return;
    switch (result) {
      case ScadOk(:final stlPath):
        _generatedStl = stlPath;
        _generatedValues = valuesUsed;
        _status = CustomizeStatus.done;
        try {
          _writeSet(lastUsedSetName, encoded);
        } on FileSystemException {
          // The model is fine; only remembering the values failed.
        }
      case ScadEmpty():
        _status = CustomizeStatus.failed;
        _error = 'The model is empty with these values';
      case ScadError(:final log):
        _status = CustomizeStatus.failed;
        _error = log;
      case ScadCancelled():
        _status = _idleStatus;
      case ScadUnavailable():
        _status = CustomizeStatus.failed;
        _error = 'OpenSCAD is not available';
    }
    _notify();
  }

  CustomizeStatus get _idleStatus =>
      _generatedStl != null ? CustomizeStatus.done : CustomizeStatus.idle;

  /// Stops a running render; the status returns to done if an earlier result
  /// exists, else idle.
  void cancel() {
    if (_status != CustomizeStatus.rendering) return;
    _generation++; // any late result of the cancelled render is ignored
    _cancel?.cancel();
    _cancel = null;
    _status = _idleStatus;
    _notify();
  }

  Future<void> saveToProject() async {
    final stl = _generatedStl;
    if (stl == null) return;
    final dir = p.join(
      p.dirname(stl),
      'out',
      '${DateTime.now().millisecondsSinceEpoch}-${_saveCounter++}',
    );
    final named = p.join(
      dir,
      outputFileName(p.basename(scadPath), _params, _generatedValues),
    );
    await Directory(dir).create(recursive: true);
    await File(stl).copy(named);
    await _copyInto(named, p.dirname(scadPath));
  }

  /// Writes the current values as the "Default" set. A no-op while
  /// [sidecarError] is set.
  Future<void> saveAsDefault() async {
    _writeSet(defaultSetName, _encoded());
    _notify();
    if (_sidecarError == null) {
      // Our own write: the values shown are already what was saved.
      _loadedSidecar = _renderer.sidecarStamp(scadPath);
      _refreshFolder(p.dirname(scadPath));
    }
  }

  /// Values := the file's own defaults. Sets are untouched.
  void resetToOriginal() {
    _values = {for (final q in _params) q.name: q.defaultValue};
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _cancel?.cancel();
    super.dispose();
  }
}

String _fmt(Object v) => v is List
    ? '[${v.map((e) => encodeScadValue(e as Object)).join(',')}]'
    : encodeScadValue(v);

String _clean(String s) => s
    .replaceAll(RegExp(r'[/:]'), '-')
    .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '');

int _bytes(String s) => utf8.encode(s).length;

String _trimBytes(String s, int max) {
  final b = StringBuffer();
  var n = 0;
  for (final r in s.runes) {
    final c = String.fromCharCode(r);
    n += _bytes(c);
    if (n > max) break;
    b.write(c);
  }
  return b.toString();
}

/// `<stem> (<p>=<v>, ...).stl` over parameters that differ from their
/// default; at most 200 UTF-8 bytes.
String outputFileName(
  String scadName,
  List<ScadParam> params,
  Map<String, Object> values,
) {
  const maxBytes = 200;
  var stem = scadName.toLowerCase().endsWith('.scad')
      ? scadName.substring(0, scadName.length - 5)
      : scadName;
  stem = _clean(stem);
  final items = <String>[
    for (final q in params)
      if (values[q.name] != null &&
          _fmt(values[q.name]!) != _fmt(q.defaultValue))
        _clean('${q.name}=${_fmt(values[q.name]!)}'),
  ];
  if (items.isEmpty) return '${_trimBytes(stem, maxBytes - 4)}.stl';
  final full = '$stem (${items.join(', ')}).stl';
  if (_bytes(full) <= maxBytes) return full;
  // Drop trailing items, ending with an ellipsis.
  for (var n = items.length - 1; n >= 1; n--) {
    final name = '$stem (${items.take(n).join(', ')}, …).stl';
    if (_bytes(name) <= maxBytes) return name;
  }
  final name = '$stem (…).stl';
  if (_bytes(name) <= maxBytes) return name;
  return '${_trimBytes(stem, maxBytes - _bytes(' (…).stl'))} (…).stl';
}
