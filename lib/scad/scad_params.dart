/// Parser for OpenSCAD customizer parameters: the top-level literal
/// assignments before the first module/function, with their `/* [Group] */`
/// headers, description comments and trailing `// [...]` widget annotations.
library;

enum ParamWidget { number, slider, dropdown, checkbox, text, vector }

class ScadOption {
  const ScadOption(this.value, this.label);

  /// num for numeric parameters, String for string parameters.
  final Object value;
  final String label;
}

class ScadParam {
  const ScadParam({
    required this.name,
    required this.defaultValue,
    required this.widget,
    this.group = '',
    this.description = '',
    this.min,
    this.max,
    this.step,
    this.options = const [],
    this.maxLength,
  });

  final String name, group, description;

  /// A num, bool, String or a list of nums.
  final Object defaultValue;
  final ParamWidget widget;

  /// Slider only.
  final num? min, max, step;

  /// Dropdown only.
  final List<ScadOption> options;

  /// Text only.
  final int? maxLength;
}

final _assignment = RegExp(r'^\s*([A-Za-z_$][A-Za-z0-9_$]*)\s*=\s*(.*);\s*$');
final _keyword = RegExp(r'^\s*(module|function)\b');
final _number = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$');

List<ScadParam> parseScadParams(String source) {
  final params = <ScadParam>[];
  var group = '';
  var depth = 0;
  var inBlock = false;
  final block = StringBuffer();
  String? prevComment;

  for (final line in source.split(RegExp(r'\r\n|\r|\n'))) {
    final startDepth = depth;
    final startedInBlock = inBlock;
    final code = StringBuffer();
    String? lineComment;
    var sawBlock = startedInBlock;

    var i = 0;
    while (i < line.length) {
      if (inBlock) {
        final end = line.indexOf('*/', i);
        if (end < 0) {
          block.write('${line.substring(i)}\n');
          i = line.length;
        } else {
          block.write(line.substring(i, end));
          i = end + 2;
          inBlock = false;
          final m = RegExp(r'^\s*\[(.*)\]\s*$', dotAll: true)
              .firstMatch(block.toString());
          if (m != null) group = m.group(1)!.trim();
          block.clear();
        }
        continue;
      }
      final c = line[i];
      if (c == '"') {
        final start = i++;
        while (i < line.length && line[i] != '"') {
          i += line[i] == r'\' ? 2 : 1;
        }
        i = i < line.length ? i + 1 : line.length;
        code.write(line.substring(start, i));
      } else if (line.startsWith('//', i)) {
        lineComment = line.substring(i + 2);
        break;
      } else if (line.startsWith('/*', i)) {
        inBlock = true;
        sawBlock = true;
        i += 2;
      } else {
        if (c == '{') depth++;
        if (c == '}' && depth > 0) depth--;
        code.write(c);
        i++;
      }
    }

    final text = code.toString();
    final description = prevComment;
    prevComment = (text.trim().isEmpty && lineComment != null && !sawBlock)
        ? lineComment.trim()
        : null;

    if (startDepth != 0 || startedInBlock && text.trim().isEmpty) continue;
    if (_keyword.hasMatch(text)) break;
    if (group == 'Hidden') continue;
    final m = _assignment.firstMatch(text);
    if (m == null || text.contains('{') || text.contains('}')) continue;
    final value = _parseLiteral(m.group(2)!.trim());
    if (value == null) continue;
    params.add(_build(
      m.group(1)!,
      value,
      group,
      sawBlock && !startedInBlock ? '' : (description ?? ''),
      lineComment?.trim(),
    ));
  }
  return params;
}

ScadParam _build(
    String name, Object value, String group, String description, String? note) {
  ScadParam make(ParamWidget w,
          {num? min, num? max, num? step, List<ScadOption>? options, int? len}) =>
      ScadParam(
        name: name,
        group: group,
        description: description,
        defaultValue: value,
        widget: w,
        min: min,
        max: max,
        step: step,
        options: options ?? const [],
        maxLength: len,
      );

  if (value is bool) return make(ParamWidget.checkbox);
  if (value is List<num>) return make(ParamWidget.vector);

  final spec = note != null && note.startsWith('[') && note.endsWith(']')
      ? note.substring(1, note.length - 1)
      : null;

  if (value is String) {
    if (spec != null) {
      final options = _options(spec, (s) => _unquote(s));
      if (options != null) return make(ParamWidget.dropdown, options: options);
    }
    final len = note != null && RegExp(r'^\d+$').hasMatch(note)
        ? int.parse(note)
        : null;
    return make(ParamWidget.text, len: len);
  }

  if (spec != null) {
    final parts = spec.split(':').map((s) => s.trim()).toList();
    if (!spec.contains(',') &&
        (parts.length == 2 || parts.length == 3) &&
        parts.every(_number.hasMatch)) {
      final n = parts.map(_toNum).toList();
      return make(ParamWidget.slider,
          min: n.first, max: n.last, step: parts.length == 3 ? n[1] : null);
    }
    final options = _options(spec, (s) => _number.hasMatch(s) ? _toNum(s) : null);
    if (options != null) return make(ParamWidget.dropdown, options: options);
  }
  return make(ParamWidget.number);
}

/// Parses `a, b:Label, ...`; null when empty or a value fails [toValue].
List<ScadOption>? _options(String spec, Object? Function(String) toValue) {
  final options = <ScadOption>[];
  for (final raw in spec.split(',')) {
    final item = raw.trim();
    if (item.isEmpty) continue;
    final colon = item.indexOf(':');
    final valueText = (colon < 0 ? item : item.substring(0, colon)).trim();
    final value = toValue(valueText);
    if (value == null) return null;
    final label = colon < 0 ? valueText : item.substring(colon + 1).trim();
    options.add(ScadOption(value, _unquote(label)));
  }
  return options.isEmpty ? null : options;
}

String _unquote(String s) =>
    s.length >= 2 && s.startsWith('"') && s.endsWith('"')
        ? s.substring(1, s.length - 1)
        : s;

num _toNum(String s) =>
    RegExp(r'^[+-]?\d+$').hasMatch(s) ? int.parse(s) : double.parse(s);

/// number | quoted string | true/false | [number, ...]; null otherwise.
Object? _parseLiteral(String s) {
  if (s == 'true') return true;
  if (s == 'false') return false;
  if (_number.hasMatch(s)) return _toNum(s);
  if (s.startsWith('"')) return _parseString(s);
  if (s.startsWith('[') && s.endsWith(']')) {
    final inner = s.substring(1, s.length - 1).trim();
    if (inner.isEmpty) return null;
    final out = <num>[];
    for (final part in inner.split(',')) {
      final t = part.trim();
      if (!_number.hasMatch(t)) return null;
      out.add(_toNum(t));
    }
    return out;
  }
  return null;
}

String? _parseString(String s) {
  final out = StringBuffer();
  var i = 1;
  while (i < s.length) {
    final c = s[i];
    if (c == '"') return i == s.length - 1 ? out.toString() : null;
    if (c == r'\') {
      if (++i >= s.length) return null;
      switch (s[i]) {
        case 'n':
          out.write('\n');
        case 't':
          out.write('\t');
        case 'r':
          out.write('\r');
        default:
          out.write(s[i]);
      }
    } else {
      out.write(c);
    }
    i++;
  }
  return null;
}
