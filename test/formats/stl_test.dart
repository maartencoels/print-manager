import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/core/mesh.dart';
import 'package:print_browser/formats/stl.dart';

import '../fixtures/fixtures.dart';

void expectUnitTetra(Mesh m) {
  expect(m.triangleCount, 4);
  final b = m.bounds;
  expect([b.minX, b.minY, b.minZ], [0, 0, 0]);
  expect([b.maxX, b.maxY, b.maxZ], [1, 1, 1]);
}

void main() {
  test('binary stl', () => expectUnitTetra(parseStl(binaryStl(unitTetra))));

  test(
    'ascii stl',
    () => expectUnitTetra(
      parseStl(Uint8List.fromList(utf8.encode(asciiStl(unitTetra)))),
    ),
  );

  test('binary stl with solid header', () {
    final m = parseStl(binaryStl(unitTetra, header: 'solid part exported'));
    expectUnitTetra(m);
  });

  test('truncated binary throws', () {
    final bytes = binaryStl(unitTetra).sublist(0, 100);
    expect(() => parseStl(bytes), throwsFormatException);
  });

  test('empty input throws', () {
    expect(() => parseStl(Uint8List(0)), throwsFormatException);
  });

  test('ascii mesh is a trimmed copy', () {
    final m = parseStl(Uint8List.fromList(utf8.encode(asciiStl(unitTetra))));
    expect(m.vertices.length, 36);
    expect(m.vertices.buffer.lengthInBytes, 36 * 4);
  });

  test('ascii stl with non-finite vertex values is rejected', () {
    for (final bad in ['nan', 'NaN', 'Infinity', '-Infinity']) {
      final text = asciiStl(unitTetra)
          .replaceFirstMapped(RegExp(r'vertex \S+'), (_) => 'vertex $bad');
      expect(
        () => parseStl(Uint8List.fromList(utf8.encode(text))),
        throwsFormatException,
        reason: bad,
      );
    }
  });

  test('encodeBinaryStl round-trips through parseStl', () {
    final m = parseStl(binaryStl(unitTetra));
    final out = encodeBinaryStl(m);
    expect(out.length, 84 + 50 * 4);
    final back = parseStl(out);
    expect(back.triangleCount, 4);
    expect(back.vertices, m.vertices);
  });
}
