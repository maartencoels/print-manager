import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/folder_info.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';

import '../fixtures/fakes.dart';

EntryRecord withMtime(String path, FileKind kind, int mtime, {String? thumb}) {
  final r = rec(path, kind, thumb: thumb);
  return EntryRecord(
    path: r.path,
    parent: r.parent,
    name: r.name,
    kind: r.kind,
    size: r.size,
    mtimeMs: mtime,
    thumbPath: r.thumbPath,
  );
}

void main() {
  test('newest mtime is the deepest newest file', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/P', FileKind.folder),
        rec('/r/C/Q', FileKind.folder),
        withMtime('/r/C/P/a.stl', FileKind.stl, 5),
        withMtime('/r/C/Q/b.stl', FileKind.stl, 9),
      ],
      {
        '/r/C': FolderRole.category,
        '/r/C/P': FolderRole.project,
        '/r/C/Q': FolderRole.project,
      },
      {},
    );
    expect(info['/r/C']!.newestMs, 9);
    expect(info['/r/C/P']!.newestMs, 5);
  });

  test('empty folder falls back to own mtime', () {
    final info = computeFolderInfo(
      [withMtime('/r/E', FileKind.folder, 3)],
      {'/r/E': FolderRole.plain},
      {},
    );
    expect(info['/r/E']!.newestMs, 3);
    expect(info['/r/E']!.mosaic, isEmpty);
    expect(info['/r/E']!.projectCount, 0);
  });

  test('project count is any depth', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/Y', FileKind.folder),
        rec('/r/C/Y/P1', FileKind.folder),
        rec('/r/C/Y/P2', FileKind.folder),
        rec('/r/C/P3', FileKind.folder),
      ],
      {
        '/r/C': FolderRole.category,
        '/r/C/Y': FolderRole.plain,
        '/r/C/Y/P1': FolderRole.project,
        '/r/C/Y/P2': FolderRole.project,
        '/r/C/P3': FolderRole.project,
      },
      {},
    );
    expect(info['/r/C']!.projectCount, 3);
    expect(info['/r/C/Y']!.projectCount, 2);
  });

  test('category mosaic takes one thumb per child project', () {
    final names = ['B', 'a', 'C', 'D', 'E'];
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        for (final n in names) rec('/r/C/$n', FileKind.folder),
      ],
      {
        '/r/C': FolderRole.category,
        for (final n in names) '/r/C/$n': FolderRole.project,
      },
      {for (final n in names) '/r/C/$n': 't${n.toLowerCase()}'},
    );
    expect(info['/r/C']!.mosaic, ['ta', 'tb', 'tc', 'td']);
  });

  test('mosaic falls through plain children', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/2023', FileKind.folder),
        rec('/r/C/2023/P', FileKind.folder),
      ],
      {
        '/r/C': FolderRole.category,
        '/r/C/2023': FolderRole.plain,
        '/r/C/2023/P': FolderRole.project,
      },
      {'/r/C/2023/P': 'tp'},
    );
    expect(info['/r/C/2023']!.mosaic, ['tp']);
    expect(info['/r/C']!.mosaic, ['tp']);
  });

  test('mosaic fills from own files by rank', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/P', FileKind.folder),
        rec('/r/C/x.stl', FileKind.stl, thumb: 'ts'),
        rec('/r/C/y.png', FileKind.image, thumb: 'ti'),
        rec('/r/C/z_preview_featured.jpg', FileKind.image, thumb: 'tf'),
      ],
      {'/r/C': FolderRole.category, '/r/C/P': FolderRole.project},
      {'/r/C/P': 'tp'},
    );
    expect(info['/r/C']!.mosaic, ['tp', 'tf', 'ti', 'ts']);
  });

  test('own files that never yield a thumbnail stay out of the mosaic', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/doc.pdf', FileKind.pdf, thumb: 'tpdf'),
        rec('/r/C/x.stl', FileKind.stl, thumb: 'ts'),
      ],
      {'/r/C': FolderRole.category},
      {},
    );
    expect(info['/r/C']!.mosaic, ['ts']);
  });

  test('a thumb already taken from a child is not repeated', () {
    final info = computeFolderInfo(
      [
        rec('/r/C', FileKind.folder),
        rec('/r/C/P', FileKind.folder),
        rec('/r/C/x.stl', FileKind.stl, thumb: 'tp'),
        rec('/r/C/y.stl', FileKind.stl, thumb: 'ty'),
      ],
      {'/r/C': FolderRole.category, '/r/C/P': FolderRole.project},
      {'/r/C/P': 'tp'},
    );
    expect(info['/r/C']!.mosaic, ['tp', 'ty']);
  });

  test('project folders have no mosaic', () {
    final info = computeFolderInfo(
      [
        rec('/r/P', FileKind.folder),
        rec('/r/P/a.stl', FileKind.stl, thumb: 'ta'),
      ],
      {'/r/P': FolderRole.project},
      {'/r/P': 'tp'},
    );
    expect(info['/r/P']!.mosaic, isEmpty);
  });
}
