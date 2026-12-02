import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Builds a WebView-backed preview for [uri]. Injected so widget tests can
/// substitute a placeholder. [onKey] receives the names of keys the page
/// forwards (see `assets/viewer/viewer.js`), since key presses inside the
/// WebView never reach Flutter's focus system.
typedef WebPreviewBuilder = Widget Function(
  Uri uri, {
  void Function(String key)? onKey,
});

Widget defaultWebPreview(Uri uri, {void Function(String key)? onKey}) =>
    _WebPreview(key: ValueKey(uri), uri: uri, onKey: onKey);

class _WebPreview extends StatefulWidget {
  const _WebPreview({super.key, required this.uri, this.onKey});
  final Uri uri;
  final void Function(String key)? onKey;

  @override
  State<_WebPreview> createState() => _WebPreviewState();
}

class _WebPreviewState extends State<_WebPreview> {
  late final WebViewController _controller = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..addJavaScriptChannel(
      'PrintBrowserKeys',
      onMessageReceived: (m) => widget.onKey?.call(m.message),
    )
    ..loadRequest(widget.uri);

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _controller);
}
