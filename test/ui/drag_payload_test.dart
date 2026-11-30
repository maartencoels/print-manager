import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/ui/organize/drag_payload.dart';

void main() {
  group('canDropOn', () {
    test('rejects dropping on itself', () {
      expect(canDropOn(['/r/Sub'], '/r/Sub'), isFalse);
    });
    test('rejects a descendant of a dragged folder', () {
      expect(canDropOn(['/r/Sub'], '/r/Sub/Deep/X'), isFalse);
    });
    test('accepts a prefix-named sibling', () {
      expect(canDropOn(['/r/Sub'], '/r/Sub2'), isTrue);
      expect(canDropOn(['/r/Sub2'], '/r/Sub'), isTrue);
    });
    test('rejects the current parent of all items', () {
      expect(canDropOn(['/r/a.stl', '/r/b.stl'], '/r'), isFalse);
    });
    test('accepts when only some items already live in the target', () {
      expect(canDropOn(['/r/a.stl', '/r/Sub/c.stl'], '/r'), isTrue);
    });
    test('rejects when any item is the target or contains it', () {
      expect(canDropOn(['/r/a.stl', '/r/Sub'], '/r/Sub'), isFalse);
      expect(canDropOn(['/r/a.stl', '/r/Sub'], '/r/Sub/In'), isFalse);
    });
    test('rejects an empty payload', () {
      expect(canDropOn([], '/r/Sub'), isFalse);
    });
  });
}
