import 'dart:math' as math;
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

  test('1,000,000 triangle sphere renders fast and fills the frame', () {
    const seg = 1000, rings = 500; // 2 * seg * rings = 1,000,000 triangles
    final v = Float32List(2 * seg * rings * 9);
    var o = 0;
    void put(double th, double ph) {
      v[o++] = 50 * math.sin(ph) * math.cos(th);
      v[o++] = 50 * math.sin(ph) * math.sin(th);
      v[o++] = 50 * math.cos(ph);
    }

    for (var r = 0; r < rings; r++) {
      final p0 = math.pi * r / rings, p1 = math.pi * (r + 1) / rings;
      for (var s = 0; s < seg; s++) {
        final t0 = 2 * math.pi * s / seg, t1 = 2 * math.pi * (s + 1) / seg;
        put(t0, p0);
        put(t1, p0);
        put(t0, p1);
        put(t1, p0);
        put(t1, p1);
        put(t0, p1);
      }
    }
    final mesh = Mesh(v);
    expect(mesh.triangleCount, 1000000);
    final sw = Stopwatch()..start();
    final png = renderMeshThumbnail(mesh);
    sw.stop();
    // ignore: avoid_print
    print('sphere 1M render ms: ${sw.elapsedMilliseconds}');
    expect(sw.elapsedMilliseconds, lessThan(3000));
    final im = img.decodePng(png)!;
    final bg = rgb(im, 0, 0);
    final shades = <int>{};
    var filled = 0;
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        final c = rgb(im, x, y);
        if (c != bg) {
          filled++;
          shades.add(c);
        }
      }
    }
    expect(filled, greaterThan(256 * 256 * 0.5)); // disc ~ 55% of frame
    expect(shades.length, greaterThanOrEqualTo(2));
  });

  test('large post-stride triangles are filled correctly', () {
    // 4000 big triangles (each ~100x100 px) laid over the same region.
    const n = 4000;
    final v = Float32List(n * 9);
    for (var i = 0; i < n; i++) {
      final z = (i % 10).toDouble();
      v.setAll(i * 9, [0, 0, z, 20, 0, z, 0, 20, z + 5]);
    }
    final sw = Stopwatch()..start();
    final im = img.decodePng(renderMeshThumbnail(Mesh(v)))!;
    sw.stop();
    // ignore: avoid_print
    print('big triangles render ms: ${sw.elapsedMilliseconds}');
    final bg = rgb(im, 0, 0);
    var filled = 0;
    for (var y = 0; y < 256; y++) {
      for (var x = 0; x < 256; x++) {
        if (rgb(im, x, y) != bg) filled++;
      }
    }
    expect(filled, greaterThan(10000));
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

  test('downscaleImage applies EXIF orientation', () {
    // image's JPEG encoder does not write EXIF (and its JPEG decoder already
    // rotates by it; bakeOrientation covers the other formats), so splice in an APP1 segment
    // (big-endian TIFF, one IFD0 entry: Orientation = 6) after the SOI marker.
    final plain = img.encodeJpg(img.Image(width: 100, height: 50));
    final tiff = [
      ...'Exif\u0000\u0000'.codeUnits,
      0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // header, IFD0 at 8
      0x00, 0x01, // one entry
      0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, 0x00, 0x06, 0x00, 0x00,
      0x00, 0x00, 0x00, 0x00, // no next IFD
    ];
    final len = tiff.length + 2;
    final jpg = Uint8List.fromList([
      ...plain.sublist(0, 2),
      0xFF,
      0xE1,
      len >> 8,
      len & 0xFF,
      ...tiff,
      ...plain.sublist(2),
    ]);
    final out = img.decodePng(downscaleImage(jpg))!;
    expect(out.width, 50);
    expect(out.height, 100);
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

  test('downscaleImage rejects a truncated PNG', () {
    final png = img.encodePng(img.Image(width: 300, height: 300));
    expect(
      () => downscaleImage(Uint8List.sublistView(png, 0, png.length ~/ 2)),
      throwsFormatException,
    );
  });
}
