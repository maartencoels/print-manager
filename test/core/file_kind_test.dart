import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/records.dart';

void main() {
  test('kindForPath classifies by extension', () {
    expect(kindForPath('/a/Benchy.STL'), FileKind.stl);
    expect(kindForPath('/a/mc - Articulated Tree.3mf'), FileKind.threeMf);
    expect(kindForPath('/a/x_preview_featured.JPG'), FileKind.image);
    expect(kindForPath('/a/README.txt'), FileKind.text);
    expect(kindForPath('/a/README.md'), FileKind.markdown);
    expect(kindForPath('/a/manual.pdf'), FileKind.pdf);
    expect(kindForPath('/a/part.f3d'), FileKind.other);
    expect(kindForPath('/a/B.SCAD'), FileKind.scad);
    expect(kindForPath('/a/noext'), FileKind.other);
  });

  test('isHiddenName', () {
    expect(isHiddenName('.DS_Store'), isTrue);
    expect(isHiddenName('custom gcode '), isFalse);
  });

  test('isModelKind', () {
    expect(isModelKind(FileKind.threeMf), isTrue);
    expect(isModelKind(FileKind.image), isFalse);
  });

  test('isModelEntry needs a thumbnail for scad', () {
    EntryRecord rec(FileKind k, {String? thumb}) => EntryRecord(
      path: '/a/x',
      parent: '/a',
      name: 'x',
      kind: k,
      size: 1,
      mtimeMs: 1,
      thumbPath: thumb,
    );
    expect(isModelKind(FileKind.scad), isFalse);
    expect(isModelEntry(rec(FileKind.scad, thumb: 't.png')), isTrue);
    expect(isModelEntry(rec(FileKind.scad)), isFalse);
    expect(isModelEntry(rec(FileKind.stl)), isTrue);
    expect(isModelEntry(rec(FileKind.image, thumb: 't.png')), isFalse);
  });
}
