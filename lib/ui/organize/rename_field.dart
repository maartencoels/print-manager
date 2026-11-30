import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/app_state.dart';
import '../../organize/names.dart';

/// Inline rename in a card's name line. Enter commits through
/// [AppState.renameItem]; Esc (or losing focus) cancels. A rejected name is
/// shown under the field, which stays open.
class RenameField extends StatefulWidget {
  const RenameField({
    super.key,
    required this.state,
    required this.path,
    required this.name,
    required this.isFolder,
  });
  final AppState state;
  final String path;
  final String name;
  final bool isFolder;

  @override
  State<RenameField> createState() => _RenameFieldState();
}

class _RenameFieldState extends State<RenameField> {
  late final TextEditingController _c;
  final _focus = FocusNode();
  String? _error;
  bool _busy = false;
  bool _hadFocus = false;

  @override
  void initState() {
    super.initState();
    final dot = widget.name.lastIndexOf('.');
    final end = widget.isFolder || dot <= 0 ? widget.name.length : dot;
    _c = TextEditingController(text: widget.name)
      ..selection = TextSelection(baseOffset: 0, extentOffset: end);
    _focus.addListener(_onFocus);
    // autofocus is ignored when the screen already holds focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _hadFocus = true;
    } else if (_hadFocus && !_busy) {
      widget.state.endRename();
    }
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _c.dispose();
    super.dispose();
  }

  Future<void> _commit() async {
    if (_busy) return;
    final name = _c.text;
    if (name == widget.name) return widget.state.endRename();
    final bad = validateNewName(name);
    if (bad != null) return setState(() => _error = bad);
    _busy = true;
    final msg = await widget.state.renameItem(widget.path, name);
    _busy = false;
    if (!mounted) return;
    if (msg == null) {
      widget.state.endRename();
    } else {
      setState(() => _error = msg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Focus(
          onKeyEvent: (_, e) {
            if (e is KeyDownEvent &&
                e.logicalKey == LogicalKeyboardKey.escape) {
              widget.state.endRename();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: TextField(
            controller: _c,
            focusNode: _focus,
            maxLines: 1,
            style: Theme.of(context).textTheme.bodyMedium,
            decoration: const InputDecoration(
              isDense: true,
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            // onEditingComplete (not onSubmitted) so the field keeps focus on errors.
            onEditingComplete: _commit,
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.error),
          ),
      ],
    );
  }
}
