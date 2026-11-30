import 'package:material_ui/material_ui.dart';

import '../../organize/file_operations.dart';

/// Asks what to do about an existing item called [name]. "Apply to all" is
/// offered only when [more] items remain. Dismissing counts as Skip.
Future<({ClashAction action, bool applyToAll})> showClashDialog(
  BuildContext context,
  String name, {
  required bool isFolder,
  required bool more,
}) async {
  final res = await showDialog<({ClashAction action, bool applyToAll})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ClashDialog(name: name, isFolder: isFolder, more: more),
  );
  return res ?? (action: ClashAction.skip, applyToAll: false);
}

class _ClashDialog extends StatefulWidget {
  const _ClashDialog({
    required this.name,
    required this.isFolder,
    required this.more,
  });
  final String name;
  final bool isFolder;
  final bool more;

  @override
  State<_ClashDialog> createState() => _ClashDialogState();
}

class _ClashDialogState extends State<_ClashDialog> {
  bool _all = false;

  void _pick(ClashAction a) =>
      Navigator.of(context).pop((action: a, applyToAll: _all));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        'An item named “${widget.name}” already exists in this location.',
      ),
      content: widget.more
          ? CheckboxListTile(
              key: const ValueKey('clash-all'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Apply to all'),
              value: _all,
              onChanged: (v) => setState(() => _all = v ?? false),
            )
          : null,
      actions: [
        TextButton(
          key: const ValueKey('clash-skip'),
          onPressed: () => _pick(ClashAction.skip),
          child: const Text('Skip'),
        ),
        TextButton(
          key: const ValueKey('clash-replace'),
          onPressed: () => _pick(ClashAction.replace),
          child: const Text('Replace'),
        ),
        FilledButton(
          key: const ValueKey('clash-keep'),
          onPressed: () => _pick(ClashAction.keepBoth),
          child: const Text('Keep Both'),
        ),
      ],
    );
  }
}
