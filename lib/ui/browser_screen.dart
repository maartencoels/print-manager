import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../platform/file_actions.dart';
import '../server/server_status.dart';
import 'action_toolbar.dart';
import 'details_pane.dart';
import 'entry_grid.dart';
import 'previews/web_preview.dart';
import 'folder_tree.dart';
import 'large_model_viewer.dart';
import 'organize/clash_dialog.dart';
import 'organize/operation_bar.dart';
import 'pane_divider.dart';
import 'search_results.dart';
import 'version_label.dart';

final _noServer = ValueNotifier<ServerStatus>(const ServerStarting());

typedef DirectoryPicker = Future<String?> Function();

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({
    super.key,
    required this.state,
    this.pickDirectory = getDirectoryPath,
    this.fileActions,
    this.server,
    this.onRetryServer,
    this.previewBuilder = defaultWebPreview,
  });

  final AppState state;
  final DirectoryPicker pickDirectory;

  /// Toolbar and details pane collaborators; defaults are the real implementations.
  final FileActions? fileActions;
  final ValueListenable<ServerStatus>? server;
  final VoidCallback? onRetryServer;
  final WebPreviewBuilder previewBuilder;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  static const _debounce = Duration(milliseconds: 200);

  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _screenFocus = FocusNode(debugLabel: 'browser-screen');
  Timer? _timer;

  static const _minTree = 160.0;
  static const _minDetails = 260.0;
  static const _minMiddle = 300.0;
  static const _dividers = PaneDivider.width * 2;

  // In-flight drag widths; null when not dragging (settings are used).
  double? _dragTree;
  double? _dragDetails;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_syncField);
    state.addListener(_syncRenaming);
    state.addListener(_syncViewer);
    state.clashResolver = (name, {required isFolder, required more}) =>
        showClashDialog(context, name, isFolder: isFolder, more: more);
    _focus.addListener(_reclaimFocus);
  }

  @override
  void dispose() {
    state.removeListener(_syncField);
    state.removeListener(_syncRenaming);
    state.removeListener(_syncViewer);
    state.clashResolver = null;
    _timer?.cancel();
    _controller.dispose();
    _focus.removeListener(_reclaimFocus);
    _focus.dispose();
    _screenFocus.dispose();
    super.dispose();
  }

  /// Keeps the field in step when the query is cleared from outside (opening
  /// a folder from a result, switching root).
  void _syncField() {
    if (state.query.isEmpty &&
        _controller.text.isNotEmpty &&
        !(_timer?.isActive ?? false)) {
      _controller.clear();
    }
  }

  String? _wasRenaming;

  /// Hands focus back to the screen when inline rename closes, so shortcuts
  /// keep working.
  void _syncRenaming() {
    final now = state.renamingPath;
    if (_wasRenaming != null && now == null && !_focus.hasFocus) {
      _screenFocus.requestFocus();
    }
    _wasRenaming = now;
  }

  bool _wasViewing = false;

  /// Hands focus back to the screen when the viewer closes (Back, Esc, or
  /// Esc forwarded from the WebView, which held the keyboard), so Cmd+F and
  /// Esc keep working. The search field keeps focus if it has it.
  void _syncViewer() {
    final now = state.viewerOpen;
    if (_wasViewing && !now && !_focus.hasFocus) _screenFocus.requestFocus();
    _wasViewing = now;
  }

  /// True while a text field (search or inline rename) has focus; organizer
  /// shortcuts must not steal its keys.
  bool get _typing {
    if (_focus.hasFocus) return true;
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  bool get _searching => state.query.trim().isNotEmpty;

  /// Screen shortcuts. Those with `whileTyping: false` are not handled at all
  /// while a text field has focus, so the key reaches the field (⌘A/⌘C/⌘V
  /// edit text, Enter commits a rename).
  late final List<({SingleActivator key, bool whileTyping, VoidCallback run})>
  _bindings = [
    (
      key: const SingleActivator(LogicalKeyboardKey.keyF, meta: true),
      whileTyping: true,
      run: () => _focus.requestFocus(),
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.escape),
      whileTyping: true,
      run: () {
        if (_controller.text.isNotEmpty || state.query.isNotEmpty) _clear();
      },
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.keyA, meta: true),
      whileTyping: false,
      run: () => state.selectAll([
        if (!_searching)
          for (final e in state.gridEntries) e.path
        else
          for (final h in state.searchResults) h.path,
      ]),
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.keyC, meta: true),
      whileTyping: false,
      run: () => state.copySelection(),
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.keyV, meta: true),
      whileTyping: false,
      run: () {
        if (!_searching) state.paste();
      },
    ),
    (
      key: const SingleActivator(
        LogicalKeyboardKey.keyV,
        meta: true,
        alt: true,
      ),
      whileTyping: false,
      run: () {
        if (!_searching) state.paste(move: true);
      },
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.backspace, meta: true),
      whileTyping: false,
      run: () => state.trashSelection(),
    ),
    (
      key: const SingleActivator(
        LogicalKeyboardKey.keyN,
        meta: true,
        shift: true,
      ),
      whileTyping: false,
      run: () {
        if (!_searching) state.newFolderAndRename();
      },
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.enter),
      whileTyping: false,
      run: () {
        final sel = state.selectedPath;
        if (!_searching && sel != null && sel != state.root) {
          state.startRename(sel);
        }
      },
    ),
  ];

  /// Checked before [_bindings] while the viewer is open. Enter (rename),
  /// Cmd+A, Cmd+V, Opt+Cmd+V and Shift+Cmd+N act on the hidden grid or open
  /// folder, so they do nothing here; Esc closes the viewer instead of
  /// clearing the search.
  late final List<({SingleActivator key, bool whileTyping, VoidCallback run})>
  _viewerBindings = [
    (
      key: const SingleActivator(LogicalKeyboardKey.escape),
      whileTyping: true,
      run: state.closeViewer,
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.arrowLeft),
      whileTyping: false,
      run: () => state.viewerStep(-1),
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.arrowRight),
      whileTyping: false,
      run: () => state.viewerStep(1),
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.enter),
      whileTyping: false,
      run: () {},
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.keyA, meta: true),
      whileTyping: false,
      run: () {},
    ),
    (
      key: const SingleActivator(LogicalKeyboardKey.keyV, meta: true),
      whileTyping: false,
      run: () {},
    ),
    (
      key: const SingleActivator(
        LogicalKeyboardKey.keyV,
        meta: true,
        alt: true,
      ),
      whileTyping: false,
      run: () {},
    ),
    (
      key: const SingleActivator(
        LogicalKeyboardKey.keyN,
        meta: true,
        shift: true,
      ),
      whileTyping: false,
      run: () {},
    ),
  ];

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    for (final b in [if (state.viewerOpen) ..._viewerBindings, ..._bindings]) {
      if (!b.key.accepts(event, HardwareKeyboard.instance)) continue;
      if (!b.whileTyping && _typing) return KeyEventResult.ignored;
      b.run();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// When the field gives up focus and nothing else takes it, hand focus to
  /// the screen node so Cmd+F and Esc keep working.
  void _reclaimFocus() {
    if (_focus.hasFocus) return;
    scheduleMicrotask(() {
      if (!mounted) return;
      final f = FocusManager.instance.primaryFocus;
      if (f == null || f is FocusScopeNode) _screenFocus.requestFocus();
    });
  }

  void _onChanged(String text) {
    _timer?.cancel();
    _timer = Timer(_debounce, () => state.setQuery(text));
  }

  void _clear() {
    _timer?.cancel();
    _controller.clear();
    state.setQuery('');
  }

  /// Effective pane widths: stored (or in-drag) values clamped to the window.
  /// Minimums win if the window is too narrow. Never touches settings.
  (double, double) _widths(double total) {
    final avail = total - _dividers;
    final d = (_dragDetails ?? state.settings.detailsWidth).clamp(
      _minDetails,
      (avail - _minMiddle - _minTree).clamp(_minDetails, double.infinity),
    );
    final t = (_dragTree ?? state.settings.treeWidth).clamp(
      _minTree,
      (avail - _minMiddle - d).clamp(_minTree, double.infinity),
    );
    return (t.toDouble(), d.toDouble());
  }

  void _endDrag(double total) {
    if (_dragTree == null && _dragDetails == null) return;
    final (t, d) = _widths(total);
    final tree = _dragTree == null ? null : t;
    final details = _dragDetails == null ? null : d;
    setState(() {
      _dragTree = null;
      _dragDetails = null;
    });
    state.setPaneWidths(tree: tree, details: details);
  }

  @override
  Widget build(BuildContext context) {
    final pickDirectory = widget.pickDirectory;
    final fileActions = widget.fileActions;
    final server = widget.server;
    final onRetryServer = widget.onRetryServer;
    final previewBuilder = widget.previewBuilder;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (state.root == null) return _ChooseRoot(state, pickDirectory);
        final toolbar = ActionToolbar(
          state: state,
          actions: fileActions ?? FileActions(),
          viewer: state.viewerOpen,
        );
        return Focus(
          focusNode: _screenFocus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Scaffold(
            body: Column(
              children: [
                _TopBar(
                  state: state,
                  controller: _controller,
                  focusNode: _focus,
                  onChanged: _onChanged,
                  pickDirectory: pickDirectory,
                ),
                _ErrorBar(state: state),
                SizedBox(
                  height: 3,
                  child: state.indexing
                      ? const LinearProgressIndicator()
                      : null,
                ),
                OperationBar(state: state),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final total = box.maxWidth;
                      final (tree, details) = _widths(total);
                      return Row(
                        children: [
                          SizedBox(
                            key: const ValueKey('tree-slot'),
                            width: tree,
                            child: Column(
                              children: [
                                Expanded(
                                  child: FolderTree(
                                    state: state,
                                    actions: fileActions,
                                  ),
                                ),
                                const VersionLabel(),
                              ],
                            ),
                          ),
                          PaneDivider(
                            key: const ValueKey('divider-tree'),
                            onDrag: (dx) => setState(
                              () => _dragTree = (_dragTree ?? tree) + dx,
                            ),
                            onDragEnd: () => _endDrag(total),
                          ),
                          Expanded(
                            child: state.viewerOpen
                                ? LargeModelViewer(
                                    state: state,
                                    server: server ?? _noServer,
                                    onRetry: onRetryServer,
                                    webPreview: previewBuilder,
                                    actions: toolbar,
                                  )
                                : Column(
                                    children: [
                                      toolbar,
                                      Expanded(
                                        child: state.query.trim().isEmpty
                                            ? EntryGrid(
                                                state: state,
                                                actions: fileActions,
                                              )
                                            : SearchResults(
                                                state: state,
                                                actions: fileActions,
                                              ),
                                      ),
                                    ],
                                  ),
                          ),
                          PaneDivider(
                            key: const ValueKey('divider-details'),
                            onDrag: (dx) => setState(
                              () =>
                                  _dragDetails = (_dragDetails ?? details) - dx,
                            ),
                            onDragEnd: () => _endDrag(total),
                          ),
                          SizedBox(
                            key: const ValueKey('details-slot'),
                            width: details,
                            child: DetailsPane(
                              state: state,
                              actions: fileActions ?? FileActions(),
                              server: server ?? _noServer,
                              onRetryServer: onRetryServer,
                              previewBuilder: previewBuilder,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ChooseRoot extends StatelessWidget {
  const _ChooseRoot(this.state, this.pick);
  final AppState state;
  final DirectoryPicker pick;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ErrorBar(state: state),
            FilledButton.icon(
              icon: const Icon(Icons.folder_open),
              label: const Text('Choose your 3D printing folder'),
              onPressed: () async {
                final dir = await pick();
                if (dir != null) await state.chooseRoot(dir);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.state,
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.pickDirectory,
  });
  final DirectoryPicker pickDirectory;
  final AppState state;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              onTapOutside: (_) => focusNode.unfocus(),
              decoration: const InputDecoration(
                hintText: 'Search',
                prefixIcon: Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: onChanged,
            ),
          ),
          IconButton(
            tooltip: 'Refresh everything',
            icon: const Icon(Icons.refresh),
            onPressed: state.refreshAll,
          ),
          IconButton(
            tooltip: 'Change folder…',
            icon: const Icon(Icons.folder_open),
            onPressed: () async {
              final dir = await pickDirectory();
              if (dir != null) await state.chooseRoot(dir);
            },
          ),
        ],
      ),
    );
  }
}

class _ErrorBar extends StatelessWidget {
  const _ErrorBar({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final e = state.lastError;
    if (e == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('error-bar'),
      color: scheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text('$e', style: TextStyle(color: scheme.onErrorContainer)),
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(Icons.close),
            onPressed: state.dismissError,
          ),
        ],
      ),
    );
  }
}
