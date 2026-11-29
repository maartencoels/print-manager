import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../platform/file_actions.dart';
import '../platform/native_bridge.dart';
import '../server/server_status.dart';
import 'details_pane.dart';
import 'entry_grid.dart';
import 'previews/web_preview.dart';
import 'folder_tree.dart';
import 'search_results.dart';

final _noServer = ValueNotifier<ServerStatus>(const ServerStarting());

typedef DirectoryPicker = Future<String?> Function();

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({
    super.key,
    required this.state,
    this.pickDirectory = getDirectoryPath,
    this.fileActions,
    this.copyToPasteboard,
    this.server,
    this.onRetryServer,
    this.pickZipDestination = pickDesktopDirectory,
    this.previewBuilder = defaultWebPreview,
  });

  final AppState state;
  final DirectoryPicker pickDirectory;

  /// Details pane collaborators; defaults are the real implementations.
  final FileActions? fileActions;
  final CopyToPasteboard? copyToPasteboard;
  final ValueListenable<ServerStatus>? server;
  final VoidCallback? onRetryServer;
  final DirectoryPicker pickZipDestination;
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

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    state.addListener(_syncField);
    _focus.addListener(_reclaimFocus);
  }

  @override
  void dispose() {
    state.removeListener(_syncField);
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

  @override
  Widget build(BuildContext context) {
    final pickDirectory = widget.pickDirectory;
    final fileActions = widget.fileActions;
    final copyToPasteboard = widget.copyToPasteboard;
    final server = widget.server;
    final onRetryServer = widget.onRetryServer;
    final pickZipDestination = widget.pickZipDestination;
    final previewBuilder = widget.previewBuilder;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (state.root == null) return _ChooseRoot(state, pickDirectory);
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
                _focus.requestFocus,
            const SingleActivator(LogicalKeyboardKey.escape): () {
              if (_controller.text.isNotEmpty || state.query.isNotEmpty) {
                _clear();
              }
            },
          },
          child: Focus(
            focusNode: _screenFocus,
            autofocus: true,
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
                  Expanded(
                    child: Row(
                      children: [
                        SizedBox(width: 240, child: FolderTree(state: state)),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: state.query.trim().isEmpty
                              ? EntryGrid(state: state)
                              : SearchResults(state: state),
                        ),
                        const VerticalDivider(width: 1),
                        SizedBox(
                          key: const ValueKey('details-slot'),
                          width: 320,
                          child: DetailsPane(
                            state: state,
                            actions: fileActions ?? FileActions(),
                            copyToPasteboard:
                                copyToPasteboard ??
                                NativeBridge().copyToPasteboard,
                            server: server ?? _noServer,
                            onRetryServer: onRetryServer,
                            pickDirectory: pickZipDestination,
                            previewBuilder: previewBuilder,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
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
