import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../scad/scad_customizer.dart';
import '../../scad/scad_params.dart';

/// The Customize form for one `.scad`: a widget per parameter (grouped), the
/// Generate / Save buttons and the render error.
class ScadCustomizeSection extends StatelessWidget {
  const ScadCustomizeSection({super.key, required this.customizer});

  final ScadCustomizer customizer;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: customizer,
      builder: (context, _) => _form(context),
    );
  }

  Widget _form(BuildContext context) {
    final c = customizer;
    final groups = <String, List<ScadParam>>{};
    for (final q in c.params) {
      groups.putIfAbsent(q.group, () => []).add(q);
    }
    final rendering = c.status == CustomizeStatus.rendering;
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('customize-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in groups.entries)
          if (g.key.isEmpty)
            for (final q in g.value) _ParamField(customizer: c, param: q)
          else
            ExpansionTile(
              key: PageStorageKey('group:${g.key}'),
              initiallyExpanded: true,
              tilePadding: EdgeInsets.zero,
              title: Text(g.key),
              children: [
                for (final q in g.value) _ParamField(customizer: c, param: q),
              ],
            ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton(
              key: const ValueKey('customize-generate'),
              onPressed: c.generate,
              child: Text(rendering ? 'Regenerate' : 'Generate'),
            ),
            if (rendering) ...[
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              OutlinedButton(
                key: const ValueKey('customize-cancel'),
                onPressed: c.cancel,
                child: const Text('Cancel'),
              ),
            ],
            OutlinedButton(
              key: const ValueKey('customize-save'),
              onPressed: c.generatedStl == null
                  ? null
                  : () => _guard(context, c.saveToProject),
              child: const Text('Save to project'),
            ),
            OutlinedButton(
              key: const ValueKey('customize-default'),
              onPressed: c.sidecarError != null
                  ? null
                  : () => _guard(context, c.saveAsDefault),
              child: const Text('Save as default'),
            ),
            TextButton(
              key: const ValueKey('customize-reset'),
              onPressed: c.resetToOriginal,
              child: const Text('Reset to original'),
            ),
          ],
        ),
        if (c.sidecarError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              c.sidecarError!,
              key: const ValueKey('customize-sidecar-error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (c.error != null)
          Container(
            key: const ValueKey('customize-error'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(maxHeight: 240),
            color: theme.colorScheme.surfaceContainerHighest,
            child: SingleChildScrollView(
              child: SelectableText(
                c.error!,
                style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _guard(
    BuildContext context,
    Future<void> Function() body,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await body();
    } catch (e) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$e')));
    }
  }
}

num? _parseNum(String s) => num.tryParse(s.trim());

/// Digits after the decimal point in [x] as written (at most 10).
int _decimals(num? x) {
  if (x == null || x is int) return 0;
  final s = x.toString();
  if (s.contains('e')) return 10;
  final dot = s.indexOf('.');
  return dot < 0 ? 0 : math.min(s.length - dot - 1, 10);
}

class _ParamField extends StatelessWidget {
  const _ParamField({required this.customizer, required this.param});

  final ScadCustomizer customizer;
  final ScadParam param;

  @override
  Widget build(BuildContext context) {
    final q = param;
    final value = customizer.values[q.name] ?? q.defaultValue;
    void set(Object v) => customizer.setValue(q.name, v);
    final label = Tooltip(
      message: q.description,
      child: Text(q.name, style: Theme.of(context).textTheme.bodyMedium),
    );
    final Widget field;
    switch (q.widget) {
      case ParamWidget.slider:
        final lo = (q.min ?? 0).toDouble();
        final hi = (q.max ?? 100).toDouble();
        final step = q.step?.toDouble();
        final n = value is num ? value : (q.defaultValue as num);
        final whole = q.defaultValue is int && (q.step ?? 1) is int;
        final divisions = step != null && step > 0 && hi > lo
            ? ((hi - lo) / step).round()
            : null;
        field = Row(
          children: [
            Expanded(
              child: Slider(
                key: ValueKey('param-${q.name}'),
                min: lo,
                max: hi > lo ? hi : lo + 1,
                divisions:
                    divisions != null && divisions > 0 && divisions <= 1000
                    ? divisions
                    : null,
                value: n.toDouble().clamp(lo, hi > lo ? hi : lo + 1),
                onChanged: (v) {
                  if (step == null || step <= 0) {
                    set(whole ? v.round() : v);
                    return;
                  }
                  final snapped = lo + ((v - lo) / step).round() * step;
                  if (whole) {
                    set(snapped.round());
                    return;
                  }
                  // lo + k*step carries float noise (3.3000000000000003);
                  // round to the decimals the annotation was written with.
                  final places = [
                    q.step,
                    q.min,
                    q.defaultValue as num,
                  ].map(_decimals).reduce(math.max);
                  set(double.parse(snapped.toStringAsFixed(places)));
                },
              ),
            ),
            SizedBox(
              width: 80,
              child: _NumberBox(
                key: ValueKey('param-${q.name}-field'),
                value: n,
                onValid: set,
              ),
            ),
          ],
        );
      case ParamWidget.number:
        field = SizedBox(
          width: 120,
          child: _NumberBox(
            key: ValueKey('param-${q.name}'),
            value: value is num ? value : 0,
            onValid: set,
          ),
        );
      case ParamWidget.dropdown:
        Object? current;
        for (final o in q.options) {
          if (o.value == value) current = o.value;
        }
        field = DropdownButton<Object>(
          key: ValueKey('param-${q.name}'),
          value: current,
          isDense: true,
          items: [
            for (final o in q.options)
              DropdownMenuItem<Object>(value: o.value, child: Text(o.label)),
          ],
          onChanged: (v) {
            if (v != null) set(v);
          },
        );
      case ParamWidget.checkbox:
        field = Align(
          alignment: Alignment.centerLeft,
          child: Checkbox(
            key: ValueKey('param-${q.name}'),
            value: value == true,
            onChanged: (v) => set(v ?? false),
          ),
        );
      case ParamWidget.text:
        field = _TextBox(
          key: ValueKey('param-${q.name}'),
          value: '$value',
          maxLength: q.maxLength,
          onChanged: set,
        );
      case ParamWidget.vector:
        final list = value is List ? value : (q.defaultValue as List);
        field = Wrap(
          spacing: 8,
          children: [
            for (var i = 0; i < list.length; i++)
              SizedBox(
                width: 80,
                child: _NumberBox(
                  key: ValueKey('param-${q.name}-$i'),
                  value: list[i] as num,
                  onValid: (v) {
                    final next = [...list];
                    next[i] = v;
                    set(next);
                  },
                ),
              ),
          ],
        );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [label, field],
      ),
    );
  }
}

/// A numeric text field that follows [value] but only reports valid numbers.
class _NumberBox extends StatefulWidget {
  const _NumberBox({super.key, required this.value, required this.onValid});

  final num value;
  final void Function(num) onValid;

  @override
  State<_NumberBox> createState() => _NumberBoxState();
}

class _NumberBoxState extends State<_NumberBox> {
  late final TextEditingController _c = TextEditingController(
    text: _fmt(widget.value),
  );

  static String _fmt(num n) =>
      n is double && n == n.truncateToDouble() ? '${n.toInt()}' : '$n';

  @override
  void didUpdateWidget(_NumberBox old) {
    super.didUpdateWidget(old);
    // Keep what the user is typing unless the value really changed.
    if (_parseNum(_c.text) != widget.value) _c.text = _fmt(widget.value);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _c,
      keyboardType: const TextInputType.numberWithOptions(
        signed: true,
        decimal: true,
      ),
      onChanged: (s) {
        final n = _parseNum(s);
        if (n != null && n.isFinite) widget.onValid(n);
      },
    );
  }
}

class _TextBox extends StatefulWidget {
  const _TextBox({
    super.key,
    required this.value,
    required this.onChanged,
    this.maxLength,
  });

  final String value;
  final int? maxLength;
  final void Function(String) onChanged;

  @override
  State<_TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<_TextBox> {
  late final TextEditingController _c = TextEditingController(
    text: widget.value,
  );

  @override
  void didUpdateWidget(_TextBox old) {
    super.didUpdateWidget(old);
    if (_c.text != widget.value) _c.text = widget.value;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _c,
      maxLength: widget.maxLength,
      onChanged: widget.onChanged,
    );
  }
}
