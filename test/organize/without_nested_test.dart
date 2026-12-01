import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/organize/file_operations.dart';

void main() {
  group('withoutNested', () {
    test('drops descendants, ignoring lookalike siblings', () {
      expect(
        withoutNested(['/r/a', '/r/a b', '/r/a/x', '/r/a-b/y', '/r/a.b']),
        ['/r/a', '/r/a b', '/r/a-b/y', '/r/a.b'],
      );
    });
    test('drops a descendant listed before its ancestor', () {
      expect(withoutNested(['/r/a/x/y', '/r/b', '/r/a']), ['/r/b', '/r/a']);
    });
    test('removes duplicates, keeping the first, and preserves order', () {
      expect(
        withoutNested(['/r/c', '/r/a', '/r/c', '/r/b/', '/r/b', '/r/a/z']),
        ['/r/c', '/r/a', '/r/b/'],
      );
    });
    test('handles deep nesting and empty input', () {
      expect(withoutNested([]), isEmpty);
      expect(withoutNested(['/r/a/b/c', '/r/a', '/r/a/b']), ['/r/a']);
    });
    test('is fast for thousands of paths', () {
      final paths = [
        for (var i = 0; i < 5000; i++) '/root/dir${i % 50}/sub$i/file$i.stl',
        for (var i = 0; i < 50; i += 2) '/root/dir$i',
      ];
      final sw = Stopwatch()..start();
      final out = withoutNested(paths);
      sw.stop();
      expect(out.length, 5000 - 5000 ~/ 50 * 25 + 25);
      expect(sw.elapsedMilliseconds, lessThan(200));
    });
  });
}
