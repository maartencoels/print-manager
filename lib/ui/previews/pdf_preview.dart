import 'package:material_ui/material_ui.dart';

import '../../server/local_server.dart';
import 'web_preview.dart';

/// WKWebView renders PDFs natively.
class PdfPreview extends StatelessWidget {
  const PdfPreview({
    super.key,
    required this.path,
    required this.server,
    required this.webPreview,
  });

  final String path;
  final LocalServer? server;
  final WebPreviewBuilder webPreview;

  @override
  Widget build(BuildContext context) {
    final s = server;
    return SizedBox(
      height: 380,
      child: s == null
          ? const Center(child: CircularProgressIndicator())
          : webPreview(s.fileUri(path)),
    );
  }
}
