import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Builds a WebView-backed preview for [uri]. Injected so widget tests can
/// substitute a placeholder.
typedef WebPreviewBuilder = Widget Function(Uri uri);

Widget defaultWebPreview(Uri uri) => _WebPreview(key: ValueKey(uri), uri: uri);

class _WebPreview extends StatefulWidget {
  const _WebPreview({super.key, required this.uri});
  final Uri uri;

  @override
  State<_WebPreview> createState() => _WebPreviewState();
}

class _WebPreviewState extends State<_WebPreview> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..loadRequest(widget.uri);

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}
