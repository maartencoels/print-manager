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

final _assignment = RegExp(
  r'^\s*([A-Za-z_$][A-Za-z0-9_$]*)\s*=\s*(.*)$',
  dotAll: true,
);
final _includeUse = RegExp(r'^\s*(include|use)\s*<[^>]*>');
final _groupHeader = RegExp(r'^\s*\[(.*)\]\s*$');
final _number = RegExp(r'^[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?$');

/// One physical line with comments removed (strings kept verbatim).
class _Line {
  _Line(this.code, this.comment, this.group, this.description);
  final String code;

  /// Text after `//`, or null.
  final String? comment;

  /// Group in effect for statements starting on this line.
  final String group;

  /// The pure `//` comment line directly above, or ''.
  final String description;
}

class _Statement {
  _Statement(this.text, this.line);
  final String text;
  final int line;
}

List<_Line> _splitLines(String source) {
  final lines = <_Line>[];
  var group = '';
  var inBlock = false;
  String? prevComment;

  for (final line in source.split(RegExp(r'\r\n|\r|\n'))) {
    final code = StringBuffer();
    String? comment;
    var sawBlock = inBlock;
    var lineGroup = group;
    var i = 0;
    while (i < line.length) {
      if (inBlock) {
        final end = line.indexOf('*/', i);
        if (end < 0) break;
        i = end + 2;
        inBlock = false;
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
        comment = line.substring(i + 2);
        break;
      } else if (line.startsWith('/*', i)) {
        sawBlock = true;
        final end = line.indexOf('*/', i + 2);
        if (end < 0) {
          inBlock = true;
          break;
        }
        // Like OpenSCAD: a one-line block comment sets the group (or clears
        // it when it is not a [header]), effective from the next line.
        final m = _groupHeader.firstMatch(line.substring(i + 2, end));
        lineGroup = m == null ? '' : m.group(1)!.trim();
        i = end + 2;
      } else {
        code.write(c);
        i++;
      }
    }
    final text = code.toString();
    lines.add(_Line(text, comment, group, prevComment ?? ''));
    prevComment = (text.trim().isEmpty && comment != null && !sawBlock)
        ? comment.trim()
        : null;
    group = lineGroup;
  }
  return lines;
}

/// Splits the code into top-level statements. Scanning stops at the first
/// statement containing a `{` block (module definition, `if (..) {`, ...);
/// that statement's whole line and everything after it is dropped, as in
/// OpenSCAD's customizer.
List<_Statement> _statements(List<_Line> lines) {
  final out = <_Statement>[];
  final buf = StringBuffer();
  var start = -1;
  var nest = 0;

  for (var ln = 0; ln < lines.length; ln++) {
    final code = lines[ln].code;
    var i = 0;
    while (i < code.length) {
      final c = code[i];
      if (start < 0 && c.trim().isNotEmpty) {
        final inc = _includeUse.firstMatch(code.substring(i));
        if (inc != null) {
          i += inc.end;
          continue;
        }
        start = ln;
      }
      if (c == '"') {
        final s = i++;
        while (i < code.length && code[i] != '"') {
          i += code[i] == r'\' ? 2 : 1;
        }
        i = i < code.length ? i + 1 : code.length;
        buf.write(code.substring(s, i));
        continue;
      }
      if (c == '{') {
        final cut = start < 0 ? ln : start;
        return out.where((s) => s.line < cut).toList();
      }
      if (c == '(' || c == '[') nest++;
      if ((c == ')' || c == ']') && nest > 0) nest--;
      if (c == ';' && nest == 0) {
        if (start >= 0) out.add(_Statement(buf.toString().trim(), start));
        buf.clear();
        start = -1;
      } else {
        buf.write(c);
      }
      i++;
    }
    buf.write(' ');
  }
  return out;
}

List<ScadParam> parseScadParams(String source) {
  final lines = _splitLines(source);
  final statements = _statements(lines);
  final perLine = <int, int>{};
  for (final s in statements) {
    perLine[s.line] = (perLine[s.line] ?? 0) + 1;
  }

  final params = <ScadParam>[];
  for (final s in statements) {
    final line = lines[s.line];
    if (line.group == 'Hidden') continue;
    final m = _assignment.firstMatch(s.text);
    if (m == null) continue;
    final value = _parseLiteral(m.group(2)!.trim());
    if (value == null) continue;
    // OpenSCAD reads the annotation from the line the name is on, and not
    // at all when several statements share that line.
    final note = perLine[s.line] == 1 ? line.comment?.trim() : null;
    params.add(_build(m.group(1)!, value, line.group, line.description, note));
  }
  return params;
}

ScadParam _build(
  String name,
  Object value,
  String group,
  String description,
  String? note,
) {
  ScadParam make(
    ParamWidget w, {
    num? min,
    num? max,
    num? step,
    List<ScadOption>? options,
    int? len,
  }) => ScadParam(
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
      // Like OpenSCAD, widen the range so it contains the default.
      final v = value as num;
      return make(
        ParamWidget.slider,
        min: v < n.first ? v : n.first,
        max: v > n.last ? v : n.last,
        step: parts.length == 3 ? n[1] : null,
      );
    }
    final options = _options(
      spec,
      (s) => _number.hasMatch(s) ? _toNum(s) : null,
    );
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
