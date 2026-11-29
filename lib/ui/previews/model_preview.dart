import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../server/local_server.dart';
import 'web_preview.dart';

/// Thumbnail first; the WebView viewer only loads once "3D" is toggled on.
class ModelPreview extends StatefulWidget {
  const ModelPreview({
    super.key,
    required this.path,
    required this.thumbPath,
    required this.server,
    required this.webPreview,
  });

  final String path;
  final String? thumbPath;
  final LocalServer? server;
  final WebPreviewBuilder webPreview;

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
    final server = widget.server;
    final thumb = widget.thumbPath;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 260,
          child: _show3d && server != null
              ? widget.webPreview(server.viewerUri(widget.path))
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
        Align(
          alignment: Alignment.centerLeft,
          child: FilterChip(
            key: const ValueKey('toggle-3d'),
            label: Text(server == null ? '3D (starting viewer...)' : '3D'),
            selected: _show3d,
            onSelected: server == null
                ? null
                : (v) => setState(() => _show3d = v),
          ),
        ),
      ],
    );
  }
}
