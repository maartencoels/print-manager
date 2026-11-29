import 'dart:convert';
import 'dart:io';

import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:material_ui/material_ui.dart';

const textPreviewLimit = 200 * 1024;

/// First 200 kB of [path], utf8-decoded leniently.
Future<String> readTextHead(String path) async {
  final raf = await File(path).open();
  try {
    final bytes = await raf.read(textPreviewLimit);
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    await raf.close();
  }
}

class TextPreview extends StatefulWidget {
  const TextPreview({super.key, required this.path, this.markdown = false});
  final String path;
  final bool markdown;

  @override
  State<TextPreview> createState() => _TextPreviewState();
}

class _TextPreviewState extends State<TextPreview> {
  late Future<String> _text = readTextHead(widget.path);

  @override
  void didUpdateWidget(TextPreview old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _text = readTextHead(widget.path);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _text,
      builder: (context, snap) {
        if (snap.hasError) {
          return Text('Could not read file: ${snap.error}');
        }
        final text = snap.data;
        if (text == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (widget.markdown) return MarkdownBody(data: text, selectable: true);
        return SelectableText(
          text,
          style: const TextStyle(fontFamily: 'Menlo', fontSize: 12),
        );
      },
    );
  }
}
