import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app/app_state.dart';
import '../platform/file_actions.dart';
import '../platform/native_bridge.dart';
import '../server/server_status.dart';
import 'details_pane.dart';
import 'entry_grid.dart';
import 'previews/web_preview.dart';
import 'folder_tree.dart';

final _noServer = ValueNotifier<ServerStatus>(const ServerStarting());

typedef DirectoryPicker = Future<String?> Function();

class BrowserScreen extends StatelessWidget {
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
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (state.root == null) return _ChooseRoot(state, pickDirectory);
        return Scaffold(
          body: Column(
            children: [
              _TopBar(state: state),
              _ErrorBar(state: state),
              SizedBox(
                height: 3,
                child: state.indexing ? const LinearProgressIndicator() : null,
              ),
              Expanded(
                child: Row(
                  children: [
                    SizedBox(width: 240, child: FolderTree(state: state)),
                    const VerticalDivider(width: 1),
                    // Task 11 replaces the grid with search results while
                    // state.query is non-empty.
                    Expanded(child: EntryGrid(state: state)),
                    const VerticalDivider(width: 1),
                    SizedBox(
                      key: const ValueKey('details-slot'),
                      width: 320,
                      child: DetailsPane(
                        state: state,
                        actions: fileActions ?? FileActions(),
                        copyToPasteboard:
                            copyToPasteboard ?? NativeBridge().copyToPasteboard,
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
  const _TopBar({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Search',
                prefixIcon: Icon(Icons.search),
                isDense: true,
                border: OutlineInputBorder(),
              ),
              onChanged: state.setQuery,
            ),
          ),
          IconButton(
            tooltip: 'Refresh everything',
            icon: const Icon(Icons.refresh),
            onPressed: state.refreshAll,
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
