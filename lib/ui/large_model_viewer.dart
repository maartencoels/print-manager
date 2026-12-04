import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/app_state.dart';
import '../server/local_server.dart';
import '../server/server_status.dart';
import 'previews/viewer_unavailable.dart';
import 'previews/web_preview.dart';

/// The middle panel's large 3D view of [AppState.viewerPath]: a header with
/// Back, name, position, previous / next and [actions], over the web viewer.
class LargeModelViewer extends StatelessWidget {
  const LargeModelViewer({
    super.key,
    required this.state,
    required this.server,
    this.onRetry,
    required this.webPreview,
    required this.actions,
  });

  final AppState state;
  final ValueListenable<ServerStatus> server;
  final VoidCallback? onRetry;
  final WebPreviewBuilder webPreview;

  /// The action toolbar, shown at the end of the header.
  final Widget actions;

  /// Keys forwarded from inside the WebView, which Flutter never sees.
  void _onWebKey(String key) {
    switch (key) {
      case 'Escape':
        state.closeViewer();
      case 'ArrowLeft':
        state.viewerStep(-1);
      case 'ArrowRight':
        state.viewerStep(1);
    }
  }

  /// A scad shows the model its customizer generated, if any.
  Widget _viewer(String path, LocalServer server) {
    final renderer = state.scad;
    if (!path.toLowerCase().endsWith('.scad') || renderer == null) {
      return KeyedSubtree(
        key: ValueKey(path),
        child: webPreview(server.viewerUri(path), onKey: _onWebKey),
      );
    }
    final customizer = state.customizerFor(path);
    return ListenableBuilder(
      listenable: customizer,
      builder: (context, _) {
        final stl = customizer.generatedStl;
        final uri = stl != null
            ? server.generatedViewerUri(stl)
            : server.viewerUri(path);
        return KeyedSubtree(
          key: ValueKey(uri),
          child: webPreview(uri, onKey: _onWebKey),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, server]),
      builder: (context, _) {
        final path = state.viewerPath;
        if (path == null) return const SizedBox.shrink();
        final i = state.viewerIndex;
        final n = state.viewerList.length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              key: const ValueKey('viewer-header'),
              children: [
                IconButton(
                  key: const ValueKey('viewer-back'),
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: state.closeViewer,
                ),
                Flexible(
                  child: Text(
                    p.basename(path),
                    style: Theme.of(context).textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${i + 1} of $n',
                  key: const ValueKey('viewer-position'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                IconButton(
                  key: const ValueKey('viewer-prev'),
                  tooltip: 'Previous model',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: i > 0 ? () => state.viewerStep(-1) : null,
                ),
                IconButton(
                  key: const ValueKey('viewer-next'),
                  tooltip: 'Next model',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: i < n - 1 ? () => state.viewerStep(1) : null,
                ),
                Expanded(child: actions),
              ],
            ),
            Expanded(
              child: switch (server.value) {
                ServerReady(:final server) => _viewer(path, server),
                ServerStarting() => const Center(
                  child: Text('Starting viewer…'),
                ),
                final ServerFailed failure => ViewerUnavailable(
                  failure: failure,
                  onRetry: onRetry,
                ),
              },
            ),
          ],
        );
      },
    );
  }
}
