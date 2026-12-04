import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../server/server_status.dart';
import 'viewer_unavailable.dart';
import 'web_preview.dart';

/// Thumbnail first; the WebView viewer only loads once "3D" is toggled on.
/// With [allow3d] false it stays a thumbnail and has no toggle.
class ModelPreview extends StatefulWidget {
  const ModelPreview({
    super.key,
    required this.path,
    required this.thumbPath,
    required this.server,
    this.onRetry,
    this.onOpen,
    required this.webPreview,
    this.allow3d = true,
    this.generatedStl,
  });

  final String path;
  final String? thumbPath;
  final ServerStatus server;
  final VoidCallback? onRetry;

  /// Optional shortcut that opens the file in its default app.
  final VoidCallback? onOpen;
  final WebPreviewBuilder webPreview;

  /// False while the same model is shown in the large viewer, to avoid a
  /// second WebView.
  final bool allow3d;

  /// A generated model (from the Customize form) to show in 3D at once,
  /// instead of the file at [path].
  final String? generatedStl;

  @override
  State<ModelPreview> createState() => _ModelPreviewState();
}

class _ModelPreviewState extends State<ModelPreview> {
  bool _show3d = false;

  @override
  void didUpdateWidget(ModelPreview old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _show3d = false;
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.server;
    final server = status is ServerReady ? status.server : null;
    final thumb = widget.thumbPath;
    final generated = widget.generatedStl;
    final show3d = (_show3d || generated != null) && widget.allow3d;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 260,
          child: show3d && status is ServerFailed
              ? ViewerUnavailable(failure: status, onRetry: widget.onRetry)
              : show3d && server != null
              ? widget.webPreview(
                  generated != null
                      ? server.generatedViewerUri(generated)
                      : server.viewerUri(widget.path),
                )
              : thumb == null
              ? const Center(child: Icon(Icons.view_in_ar, size: 64))
              : Image.file(
                  File(thumb),
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) =>
                      const Center(child: Icon(Icons.view_in_ar, size: 64)),
                ),
        ),
        const SizedBox(height: 4),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          children: [
            if (widget.allow3d)
              FilterChip(
                key: const ValueKey('toggle-3d'),
                label: Text(switch (status) {
                  ServerStarting() => '3D (starting viewer...)',
                  ServerFailed() => '3D (unavailable)',
                  ServerReady() => '3D',
                }),
                selected: show3d,
                // Enabled when failed too, so the error and Retry are reachable.
                onSelected: status is ServerStarting
                    ? null
                    : (v) => setState(() => _show3d = v),
              ),
            if (widget.onOpen != null) ...[
              TextButton.icon(
                key: const ValueKey('details-open'),
                onPressed: widget.onOpen,
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Open'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
