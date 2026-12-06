import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../scad/param_sets.dart';
import '../../scad/scad_customizer.dart';
import '../../scad/scad_params.dart';

/// The parameter fields of the Customize form for one `.scad`, grouped. They
/// scroll with the details pane; [ScadCustomizeControls] is pinned under it.
class ScadCustomizeFields extends StatelessWidget {
  const ScadCustomizeFields({super.key, required this.customizer});

  final ScadCustomizer customizer;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: customizer,
      builder: (context, _) => _fields(),
    );
  }

  Widget _fields() {
    final c = customizer;
    final groups = <String, List<ScadParam>>{};
    for (final q in c.params) {
      groups.putIfAbsent(q.group, () => []).add(q);
    }
    return Column(
      key: const ValueKey('customize-section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final g in groups.entries)
          if (g.key.isEmpty)
            for (final q in g.value) _ParamField(customizer: c, param: q)
          else
            ExpansionTile(
              // Not a PageStorageKey: the fields' Scrollables would share its
              // storage slot and read the tile's bool as their scroll offset.
              key: ValueKey('group:${g.key}'),
              initiallyExpanded: !c.collapsedGroups.contains(g.key),
              onExpansionChanged: (open) => open
                  ? c.collapsedGroups.remove(g.key)
                  : c.collapsedGroups.add(g.key),
              tilePadding: EdgeInsets.zero,
              expandedAlignment: Alignment.centerLeft,
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              title: Text(g.key),
              children: [
                for (final q in g.value) _ParamField(customizer: c, param: q),
              ],
            ),
      ],
    );
  }
}

/// The controls of the Customize form for one `.scad`: the parameter-set row,
/// Generate / Export / Reset and the render error. Pinned under the details
/// pane so they stay in view however many fields there are.
class ScadCustomizeControls extends StatelessWidget {
  const ScadCustomizeControls({super.key, required this.customizer});

  final ScadCustomizer customizer;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: customizer,
      builder: (context, _) => _controls(context),
    );
  }

  Widget _controls(BuildContext context) {
    final c = customizer;
    final rendering = c.status == CustomizeStatus.rendering;
    final theme = Theme.of(context);
    final parsable = c.sidecarError == null;
    final noSet = c.selectedSet == null;
    final saveAndExport = parsable && (c.isDirty || noSet);
    return Column(
      key: const ValueKey('customize-controls'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _setRow(context, c, parsable, noSet),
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
              key: const ValueKey('customize-export'),
              onPressed: rendering ? null : () => _export(context),
              child: Text(saveAndExport ? 'Save & Export STL' : 'Export STL'),
            ),
            TextButton(
              key: const ValueKey('customize-reset'),
              onPressed: c.resetToOriginal,
              child: const Text('Reset to original'),
            ),
          ],
        ),
        if (c.error != null)
          Container(
            key: const ValueKey('customize-error'),
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(8),
            constraints: const BoxConstraints(maxHeight: 120),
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

  Widget _setRow(
    BuildContext context,
    ScadCustomizer c,
    bool parsable,
    bool noSet,
  ) {
    final theme = Theme.of(context);
    if (!parsable) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                c.sidecarError!,
                key: const ValueKey('customize-sidecar-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
            ..._setActions(context, c, parsable: false, noSet: noSet),
          ],
        ),
      );
    }
    final selected = c.selectedSet;
    final names = c.setNames;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Set:'),
          DropdownButton<String>(
            key: const ValueKey('customize-set-picker'),
            value: names.contains(selected) ? selected : null,
            isDense: true,
            hint: const Text('No saved sets'),
            items: [
              for (final n in names)
                DropdownMenuItem<String>(
                  value: n,
                  child: Text(n == selected && c.isDirty ? '$n •' : n),
                ),
            ],
            onChanged: names.isEmpty ? null : (v) => _pick(context, v),
          ),
          ..._setActions(context, c, parsable: true, noSet: noSet),
        ],
      ),
    );
  }

  List<Widget> _setActions(
    BuildContext context,
    ScadCustomizer c, {
    required bool parsable,
    required bool noSet,
  }) {
    return [
      TextButton(
        key: const ValueKey('customize-save'),
        onPressed: parsable && (c.isDirty || noSet)
            ? () => _guard(context, () => _save(context))
            : null,
        child: const Text('Save'),
      ),
      TextButton(
        key: const ValueKey('customize-save-as-new'),
        onPressed: parsable
            ? () => _guard(context, () => _saveAsNew(context))
            : null,
        child: const Text('Save as new…'),
      ),
      PopupMenuButton<String>(
        key: const ValueKey('customize-set-menu'),
        enabled: parsable && !noSet,
        tooltip: 'Rename or delete this set',
        onSelected: (v) => _guard(
          context,
          () => v == 'rename' ? _rename(context) : _delete(context),
        ),
        itemBuilder: (_) => const [
          PopupMenuItem(
            key: ValueKey('customize-rename'),
            value: 'rename',
            child: Text('Rename…'),
          ),
          PopupMenuItem(
            key: ValueKey('customize-delete'),
            value: 'delete',
            child: Text('Delete'),
          ),
        ],
      ),
    ];
  }

  Future<void> _pick(BuildContext context, String? name) async {
    final c = customizer;
    if (name == null || name == c.selectedSet) return;
    if (c.isDirty) {
      final ok = await _confirm(
        context,
        title: 'Discard changes to ${c.selectedSet ?? 'the parameters'}?',
        action: 'Discard',
        key: 'confirm-discard',
      );
      if (!ok) return;
    }
    if (!context.mounted) return;
    await _guard(context, () async => c.selectSet(name));
  }

  /// Asks for a name; null if cancelled.
  Future<String?> _askName(
    BuildContext context, {
    required String title,
    String initial = '',
    required Iterable<String> existing,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) =>
          _NameDialog(title: title, initial: initial, existing: existing),
    );
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String action,
    required String key,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: ValueKey(key),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  /// Asks for a name and saves the form as a new set; false if cancelled.
  Future<bool> _saveAsNew(BuildContext context) async {
    final c = customizer;
    final name = await _askName(
      context,
      title: 'Save parameter set',
      existing: c.setNames,
    );
    if (name == null) return false;
    c.saveAsNew(name);
    return true;
  }

  Future<void> _save(BuildContext context) async {
    final c = customizer;
    if (c.selectedSet == null) {
      await _saveAsNew(context);
    } else {
      c.save();
    }
  }

  Future<void> _rename(BuildContext context) async {
    final c = customizer;
    final current = c.selectedSet;
    if (current == null) return;
    final name = await _askName(
      context,
      title: 'Rename parameter set',
      initial: current,
      existing: c.setNames.where((n) => n != current),
    );
    if (name != null) c.renameSet(name);
  }

  Future<void> _delete(BuildContext context) async {
    final c = customizer;
    final current = c.selectedSet;
    if (current == null) return;
    final ok = await _confirm(
      context,
      title: 'Delete set $current?',
      action: 'Delete',
      key: 'confirm-delete',
    );
    if (ok) c.deleteSet();
  }

  Future<void> _export(BuildContext context) => _guard(context, () async {
    final c = customizer;
    // The sidecar or scad may have changed on disk since the pane loaded.
    await c.ensureLoaded();
    if (!context.mounted) return;
    if (c.sidecarError == null && c.selectedSet == null) {
      if (!await _saveAsNew(context)) return;
    }
    await c.exportStl();
  });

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
        ..showSnackBar(
          SnackBar(
            content: Text(switch (e) {
              ArgumentError(:final message) => '$message',
              StateError(:final message) => message,
              _ => '$e',
            }),
          ),
        );
    }
  }
}

/// Asks for a set name, validating it live against [existing].
class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.initial,
    required this.existing,
  });

  final String title;
  final String initial;
  final Iterable<String> existing;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = setNameError(_c.text, widget.existing);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('set-name-field'),
        controller: _c,
        autofocus: true,
        decoration: InputDecoration(errorText: error),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (error == null) Navigator.pop(context, _c.text.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('set-name-ok'),
          onPressed: error == null
              ? () => Navigator.pop(context, _c.text.trim())
              : null,
          child: const Text('OK'),
        ),
      ],
    );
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
