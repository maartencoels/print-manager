/// State behind the Customize form for one `.scad` file: parameter values,
/// the sidecar's named parameter sets, generating and exporting the result.
library;

// ignore_for_file: prefer_initializing_formals

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/param_sets.dart';
import 'package:print_browser/scad/scad_params.dart';

enum CustomizeStatus { idle, rendering, done, failed }

/// The form edits [values]; the selected set's saved values are the
/// baseline, and [isDirty] says whether they differ. Only [save], [saveAsNew],
/// [renameSet], [deleteSet] and [exportStl] write the sidecar.
class ScadCustomizer extends ChangeNotifier {
  ScadCustomizer({
    required this.scadPath,
    required ScadRenderService renderer,
    required Future<void> Function(String file, String destDir) copyInto,
    required String? Function() rememberedSet,
    required void Function(String? name) remember,
  }) : _renderer = renderer,
       _copyInto = copyInto,
       _rememberedSet = rememberedSet,
       _remember = remember;

  final String scadPath;
  final ScadRenderService _renderer;
  final Future<void> Function(String file, String destDir) _copyInto;
  final String? Function() _rememberedSet;
  final void Function(String? name) _remember;

  List<ScadParam> _params = const [];
  Map<String, Object> _values = {};
  Map<String, Object> _baseline = {};
  List<String> _setNames = const [];
  String? _selected;
  String? _sidecarError;
  CustomizeStatus _status = CustomizeStatus.idle;
  String? _error;
  String? _generatedStl;
  Map<String, String>? _generatedValues;

  /// The scad fingerprint taken when the [generatedStl] render started; an
  /// export only reuses a render of the scad as it is now.
  String? _generatedScad;
  RenderCancel? _cancel;
  int _generation = 0;
  int _exportCounter = 0;
  bool _disposed = false;

  /// Parameter groups the user collapsed in the form; kept here (one
  /// customizer per file, cached) so they stay collapsed when it reopens.
  final Set<String> collapsedGroups = {};

  List<ScadParam> get params => _params;
  Map<String, Object> get values => Map.unmodifiable(_values);
  String? get sidecarError => _sidecarError;
  CustomizeStatus get status => _status;
  String? get error => _error;
  String? get generatedStl => _generatedStl;

  /// The sidecar's set names, in file order.
  List<String> get setNames => List.unmodifiable(_setNames);

  /// The set the form edits; null when there are no sets (or the sidecar is
  /// unparsable).
  String? get selectedSet => _selected;

  /// The form's values differ from the selected set's saved values (or, with
  /// no set, from the file's), compared encoded per declared parameter.
  bool get isDirty => _differs(_params, _values, _baseline);

  static bool _differs(
    List<ScadParam> params,
    Map<String, Object> a,
    Map<String, Object> b,
  ) {
    for (final q in params) {
      final x = a[q.name], y = b[q.name];
      if (x == null || y == null) {
        if (x != y) return true;
        continue;
      }
      if (encodeScadValue(x) != encodeScadValue(y)) return true;
    }
    return false;
  }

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
    _loadedSidecar = _sidecarFingerprint();
    String source;
    try {
      source = await File(scadPath).readAsString();
    } on FileSystemException catch (e) {
      _params = const [];
      _values = {};
      _baseline = {};
      _status = CustomizeStatus.failed;
      _error = 'Could not read ${p.basename(scadPath)}: ${e.message}';
      _notify();
      return;
    }
    final oldParams = _params, oldValues = _values;
    final edited = isDirty;
    _params = parseScadParams(source);
    final sets = _readSets();
    _setNames = sets?.names ?? const [];
    _selected = effectiveSetName(sets, _selected ?? _rememberedSet());
    _baseline = _savedValues(sets);
    if (edited) {
      // Keep the edits for parameters still declared, read as their (maybe
      // changed) type; new parameters take the baseline.
      final declared = {for (final q in oldParams) q.name};
      _values = {
        for (final q in _params)
          q.name: declared.contains(q.name) && oldValues[q.name] != null
              ? decodeScadValue(encodeScadValue(oldValues[q.name]!), q)
              : _baseline[q.name]!,
      };
    } else {
      _values = Map.of(_baseline);
    }
    if (_status == CustomizeStatus.failed) {
      _status = _idleStatus;
      _error = null;
    }
    _notify();
  }

  /// The selected set's values from [sets]; the file's own without one.
  Map<String, Object> _savedValues(ParamSets? sets) {
    final name = _selected;
    return valuesFor(_params, name == null ? null : sets?.set(name));
  }

  /// The last [load], and the scad and sidecar fingerprints it read.
  Future<void>? _load;
  String? _loadedScad;
  String? _loadedSidecar;

  /// [path]'s size and mtime; null if it cannot be stat'ed. A single stat,
  /// so it is taken synchronously.
  static String? _fingerprint(String path) {
    try {
      final s = File(path).statSync();
      if (s.type == FileSystemEntityType.notFound) return null;
      return '${s.size}|${s.modified.microsecondsSinceEpoch}';
    } on FileSystemException {
      return null;
    }
  }

  String? _scadFingerprint() => _fingerprint(scadPath);
  String? _sidecarFingerprint() => _fingerprint(_sidecar);

  /// Loads on first use, and again when the scad or its sidecar changed since
  /// the last load (e.g. edited in desktop OpenSCAD). Never reloads while a
  /// render is running.
  Future<void> ensureLoaded() {
    final last = _load;
    if (last == null) return load();
    if (_status == CustomizeStatus.rendering) return last;
    final scad = _scadFingerprint();
    if (scad != null &&
        scad == _loadedScad &&
        _sidecarFingerprint() == _loadedSidecar) {
      return last;
    }
    return load();
  }

  /// Reads the source and the sidecar: the set list and baseline always,
  /// the form values only when there are no unsaved edits. The selection
  /// becomes the effective set of the selected (else remembered) one. See
  /// also [ensureLoaded].
  Future<void> load() => _load = _read();

  void setValue(String name, Object value) {
    _values = {..._values, name: value};
    _notify();
  }

  Map<String, String> _encoded() => {
    for (final e in _values.entries) e.key: encodeScadValue(e.value),
  };

  /// Read-modify-write of the sidecar. Throws [StateError] if it is
  /// unparsable. Updates the set list and the stored fingerprint, so our own
  /// write does not count as an outside change.
  ParamSets _write(void Function(ParamSets doc) change) {
    final sets = _readSets();
    if (_sidecarError != null) {
      _notify();
      throw StateError(_sidecarError!);
    }
    final doc = sets ?? ParamSets();
    change(doc);
    doc.write(_sidecar);
    _loadedSidecar = _sidecarFingerprint();
    _setNames = doc.names;
    return doc;
  }

  String _requireSelected() =>
      _selected ?? (throw StateError('No parameter set selected'));

  /// Loads set [name] as the form values and baseline, and remembers it.
  /// Unsaved edits are dropped; the UI confirms first.
  void selectSet(String name) {
    final sets = _readSets();
    if (_sidecarError != null) {
      _notify();
      throw StateError(_sidecarError!);
    }
    if (sets == null || !sets.names.contains(name)) {
      throw ArgumentError.value(name, 'name', 'No such parameter set');
    }
    _setNames = sets.names;
    _loadedSidecar = _sidecarFingerprint();
    _selected = name;
    _baseline = _savedValues(sets);
    _values = Map.of(_baseline);
    _remember(name);
    _notify();
  }

  /// Writes the form values into the selected set, keeping keys the `.scad`
  /// does not declare. Throws [StateError] with no set selected.
  void save() {
    final name = _requireSelected();
    final encoded = _encoded();
    _write((doc) => doc.put(name, {...?doc.set(name), ...encoded}));
    _baseline = Map.of(_values);
    _remember(name);
    _notify();
  }

  /// Saves the form values as a new set [name] (trimmed) and selects it.
  /// Throws [ArgumentError] with the reason if the name is not allowed.
  void saveAsNew(String name) {
    final t = name.trim();
    final invalid = setNameError(t, _setNames);
    if (invalid != null) throw ArgumentError(invalid);
    final encoded = _encoded();
    _write((doc) {
      final clash = setNameError(t, doc.names);
      if (clash != null) throw ArgumentError(clash);
      doc.put(t, encoded);
    });
    _selected = t;
    _baseline = Map.of(_values);
    _remember(t);
    _notify();
  }

  /// Renames the selected set to [to] (trimmed), keeping its position.
  void renameSet(String to) {
    final from = _requireSelected();
    final t = to.trim();
    final invalid = setNameError(t, _setNames.where((n) => n != from));
    if (invalid != null) throw ArgumentError(invalid);
    _write((doc) {
      if (!doc.names.contains(from)) {
        throw StateError('The set "$from" no longer exists');
      }
      final clash = setNameError(t, doc.names.where((n) => n != from));
      if (clash != null) throw ArgumentError(clash);
      doc.rename(from, t);
    });
    _selected = t;
    _remember(t);
    _notify();
  }

  /// Deletes the selected set, then selects the first remaining one (or
  /// none) with its values loaded.
  void deleteSet() {
    final name = _requireSelected();
    final doc = _write((doc) => doc.remove(name));
    _selected = effectiveSetName(doc, null);
    _baseline = _savedValues(doc);
    _values = Map.of(_baseline);
    _remember(_selected);
    _notify();
  }

  /// Saves unsaved edits into the selected set, renders if the last Generate
  /// does not match the form values, and copies the result as
  /// `<stem>-<set>.stl` (`<stem>.stl` with an unparsable sidecar) into the
  /// scad's folder. Throws [StateError] with no set selected and a parsable
  /// sidecar; the UI asks for a name and calls [saveAsNew] first.
  Future<void> exportStl() async {
    if (_sidecarError == null) {
      _requireSelected();
      if (isDirty) save();
    }
    final want = _encoded();
    // Fixed before any await: the name must say the set whose values render.
    final selected = _selected;
    final setName = _sidecarError == null ? selected : null;
    bool current() =>
        _generatedStl != null &&
        mapEquals(_generatedValues, want) &&
        _generatedScad != null &&
        _generatedScad == _scadFingerprint();
    if (!current()) {
      await generate();
      if (_disposed || _status != CustomizeStatus.done || !current()) return;
    }
    // Another set was selected (or a reload moved the selection) meanwhile.
    if (_selected != selected) return;
    final stl = _generatedStl!;
    final dir = p.join(
      p.dirname(stl),
      'out',
      '${DateTime.now().millisecondsSinceEpoch}-${_exportCounter++}',
    );
    final named = p.join(dir, exportFileName(p.basename(scadPath), setName));
    await Directory(dir).create(recursive: true);
    await File(stl).copy(named);
    await _copyInto(named, p.dirname(scadPath));
  }

  /// Renders the form values into the preview; writes nothing. Cancels a
  /// running render first. Only the latest call's result is applied.
  Future<void> generate() async {
    _cancel?.cancel();
    final cancel = _cancel = RenderCancel();
    final mine = ++_generation;
    _status = CustomizeStatus.rendering;
    _error = null;
    _notify();
    final encoded = _encoded();
    final scad = _scadFingerprint();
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
        _generatedValues = encoded;
        _generatedScad = scad;
        _status = CustomizeStatus.done;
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

  /// Values := the file's own defaults, as unsaved edits on the selected
  /// set. Sets are untouched.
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
