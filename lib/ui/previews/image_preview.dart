import 'dart:io';

import 'package:material_ui/material_ui.dart';

class ImagePreview extends StatelessWidget {
  const ImagePreview({super.key, required this.path});
  final String path;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 260,
    child: Image.file(
      File(path),
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) =>
          const Center(child: Icon(Icons.broken_image, size: 64)),
    ),
  );
}
