import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/core/file_kind.dart';

void main() {
  test('kindForPath classifies by extension', () {
    expect(kindForPath('/a/Benchy.STL'), FileKind.stl);
    expect(kindForPath('/a/mc - Articulated Tree.3mf'), FileKind.threeMf);
    expect(kindForPath('/a/x_preview_featured.JPG'), FileKind.image);
    expect(kindForPath('/a/README.txt'), FileKind.text);
    expect(kindForPath('/a/README.md'), FileKind.markdown);
    expect(kindForPath('/a/manual.pdf'), FileKind.pdf);
    expect(kindForPath('/a/part.f3d'), FileKind.other);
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
}
