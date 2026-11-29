import 'package:material_ui/material_ui.dart';

import '../../server/server_status.dart';
import 'viewer_unavailable.dart';
import 'web_preview.dart';

/// WKWebView renders PDFs natively.
class PdfPreview extends StatelessWidget {
  const PdfPreview({
    super.key,
    required this.path,
    required this.server,
    this.onRetry,
    required this.webPreview,
  });

  final String path;
  final ServerStatus server;
  final VoidCallback? onRetry;
  final WebPreviewBuilder webPreview;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 380,
      child: switch (server) {
        ServerReady(:final server) => webPreview(server.fileUri(path)),
        final ServerFailed f => ViewerUnavailable(failure: f, onRetry: onRetry),
        ServerStarting() => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}
