import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:print_browser/core/mesh.dart';
import 'package:print_browser/thumbnails/renderer.dart';

import '../fixtures/fixtures.dart';

Mesh meshOf(List<List<double>> tris) =>
    Mesh(Float32List.fromList([for (final t in tris) ...t]));

/// Triangles of an axis-aligned box.
Mesh boxMesh(double x, double y, double z) {
  final v = [
    for (final i in [0, 1])
      for (final j in [0, 1])
        for (final k in [0, 1]) [i * x, j * y, k * z],
  ];
  int ix(int i, int j, int k) => i * 4 + j * 2 + k;
  final quads = <List<int>>[
    [ix(0, 0, 0), ix(1, 0, 0), ix(1, 1, 0), ix(0, 1, 0)],
    [ix(0, 0, 1), ix(1, 0, 1), ix(1, 1, 1), ix(0, 1, 1)],
    [ix(0, 0, 0), ix(1, 0, 0), ix(1, 0, 1), ix(0, 0, 1)],
    [ix(0, 1, 0), ix(1, 1, 0), ix(1, 1, 1), ix(0, 1, 1)],
    [ix(0, 0, 0), ix(0, 1, 0), ix(0, 1, 1), ix(0, 0, 1)],
    [ix(1, 0, 0), ix(1, 1, 0), ix(1, 1, 1), ix(1, 0, 1)],
  ];
  final tris = <List<double>>[];
  for (final q in quads) {
    tris.add([...v[q[0]], ...v[q[1]], ...v[q[2]]]);
    tris.add([...v[q[0]], ...v[q[2]], ...v[q[3]]]);
  }
  return meshOf(tris);
}

int rgb(img.Image im, int x, int y) {
  final p = im.getPixel(x, y);
  return (p.r.toInt() << 16) | (p.g.toInt() << 8) | p.b.toInt();
}

void main() {
  test('tetra renders shaded model on uniform background', () {
    final im = img.decodePng(renderMeshThumbnail(meshOf(unitTetra)))!;
    expect(im.width, 256);
    expect(im.height, 256);
    final bg = rgb(im, 0, 0);
    expect(rgb(im, 255, 0), bg);
    expect(rgb(im, 0, 255), bg);
    expect(rgb(im, 255, 255), bg);
    expect(rgb(im, 128, 128), isNot(bg));
    final shades = <int>{};
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        final c = rgb(im, x, y);
        if (c != bg) shades.add(c);
      }
    }
    expect(shades.length, greaterThanOrEqualTo(2));
  });

  test('long thin box stays inside the frame', () {
    final im = img.decodePng(renderMeshThumbnail(boxMesh(20, 1, 1)))!;
    final bg = rgb(im, 0, 0);
    var model = 0;
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        final border = x < 4 || y < 4 || x >= 252 || y >= 252;
        final c = rgb(im, x, y);
        if (c != bg) {
          model++;
          expect(border, isFalse, reason: 'model pixel in border at $x,$y');
        }
      }
    }
    expect(model, greaterThan(500));
  });

  test('1,000,000 triangle mesh renders in under 3 s', () {
    const n = 1000000;
    final v = Float32List(n * 9);
    for (var i = 0; i < n; i++) {
      final gx = (i % 1000).toDouble(), gy = ((i ~/ 1000) % 1000).toDouble();
      final z = (gx * 0.01) + (gy * 0.005);
      final o = i * 9;
      v[o] = gx;
      v[o + 1] = gy;
      v[o + 2] = z;
      v[o + 3] = gx + 0.9;
      v[o + 4] = gy;
      v[o + 5] = z;
      v[o + 6] = gx;
      v[o + 7] = gy + 0.9;
      v[o + 8] = z + 0.1;
    }
    final mesh = Mesh(v);
    final sw = Stopwatch()..start();
    final png = renderMeshThumbnail(mesh);
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(3000));
    expect(img.decodePng(png)!.width, 256);
  });

  test('degenerate meshes give a valid background PNG', () {
    final same = Mesh(Float32List.fromList(List.filled(18, 5.0)));
    final nan = Mesh(Float32List.fromList(List.filled(9, double.nan)));
    for (final m in [same, nan, Mesh(Float32List(0))]) {
      final im = img.decodePng(renderMeshThumbnail(m))!;
      expect(im.width, 256);
      expect(rgb(im, 128, 128), rgb(im, 0, 0));
    }
  });

  test('downscaleImage fits inside and keeps aspect', () {
    final big = img.encodePng(img.Image(width: 1000, height: 500));
    final out = img.decodePng(downscaleImage(big))!;
    expect(out.width, 256);
    expect(out.height, 128);
  });

  test('downscaleImage does not upscale small images', () {
    final small = img.encodePng(img.Image(width: 100, height: 50));
    final out = img.decodePng(downscaleImage(small))!;
    expect(out.width, 100);
    expect(out.height, 50);
  });

  test('downscaleImage rejects undecodable bytes', () {
    expect(
      () => downscaleImage(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });
}
