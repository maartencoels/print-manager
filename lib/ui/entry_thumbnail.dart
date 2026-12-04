import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/file_kind.dart';
import '../index/records.dart';
import '../library/project_detection.dart';

IconData iconForKind(FileKind k) => switch (k) {
  FileKind.folder => Icons.folder,
  FileKind.stl || FileKind.threeMf => Icons.view_in_ar,
  FileKind.image => Icons.image,
  FileKind.pdf => Icons.picture_as_pdf,
  FileKind.text || FileKind.markdown => Icons.description,
  FileKind.scad => Icons.code,
  FileKind.other => Icons.insert_drive_file,
};

/// Thumbnail image for [entry], or a type icon when it has none.
class EntryThumbnail extends StatelessWidget {
  const EntryThumbnail({
    super.key,
    required this.entry,
    this.role = FolderRole.plain,
    this.iconSize = 48,
  });
  final EntryRecord entry;
  final FolderRole role;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final isFolder = entry.kind == FileKind.folder;
    final fallback = Center(
      child: Icon(
        isFolder && role != FolderRole.project
            ? Icons.folder
            : iconForKind(isFolder ? FileKind.stl : entry.kind),
        size: iconSize,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    final thumb = entry.thumbPath;
    if (thumb == null) return fallback;
    return Image.file(
      File(thumb),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}
