enum FileKind { folder, stl, threeMf, image, pdf, text, markdown, other, scad }

const genericFolderNames = {
  'files',
  'images',
  'img',
  'stl',
  'stls',
  'models',
  'print',
  'prints',
  'photos',
};

const _imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'gif'};

FileKind kindForPath(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  if (dot < 0) return FileKind.other;
  final ext = name.substring(dot + 1).toLowerCase();
  if (_imageExtensions.contains(ext)) return FileKind.image;
  return switch (ext) {
    'stl' => FileKind.stl,
    '3mf' => FileKind.threeMf,
    'pdf' => FileKind.pdf,
    'scad' => FileKind.scad,
    'txt' => FileKind.text,
    'md' || 'markdown' => FileKind.markdown,
    _ => FileKind.other,
  };
}

bool isHiddenName(String name) => name.startsWith('.');

bool isModelKind(FileKind k) => k == FileKind.stl || k == FileKind.threeMf;
