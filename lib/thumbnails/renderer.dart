import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../core/mesh.dart';

const _bgR = 238, _bgG = 238, _bgB = 238;
const _modelR = 110, _modelG = 125, _modelB = 150;
const _margin = 0.08;
const _yaw = 45 * math.pi / 180;
const _pitch = 35 * math.pi / 180;

/// Renders [mesh] (Z-up) as an isometric, orthographic, flat-shaded PNG of
/// [size] x [size]. Pure Dart; safe to call inside an isolate. When the mesh
/// has more than [maxTriangles] triangles, an even stride of them is drawn.
Uint8List renderMeshThumbnail(
  Mesh mesh, {
  int size = 256,
  int maxTriangles = 400000,
}) {
  final pixels = Uint8List(size * size * 3);
  for (var i = 0; i < pixels.length; i += 3) {
    pixels[i] = _bgR;
    pixels[i + 1] = _bgG;
    pixels[i + 2] = _bgB;
  }
  _rasterize(mesh, size, maxTriangles, pixels);
  final image = img.Image.fromBytes(
    width: size,
    height: size,
    bytes: pixels.buffer,
    numChannels: 3,
  );
  return img.encodePng(image);
}

void _rasterize(Mesh mesh, int size, int maxTriangles, Uint8List pixels) {
  final v = mesh.vertices;
  final count = mesh.triangleCount;
  if (count == 0 || maxTriangles <= 0) return;
  final stride = count > maxTriangles
      ? (count + maxTriangles - 1) ~/ maxTriangles
      : 1;

  // View: yaw around Z, then pitch. sx right, su up, d depth (larger = farther).
  final cy = math.cos(_yaw), sy = math.sin(_yaw);
  final cp = math.cos(_pitch), sp = math.sin(_pitch);

  // Pass 1: screen extents of finite triangles.
  var minX = double.infinity, maxX = -double.infinity;
  var minU = double.infinity, maxU = -double.infinity;
  for (var t = 0; t < count; t += stride) {
    final o = t * 9;
    if (!_finite(v, o)) continue;
    for (var k = 0; k < 9; k += 3) {
      final x = v[o + k], y = v[o + k + 1], z = v[o + k + 2];
      final y1 = x * sy + y * cy;
      final sx = x * cy - y * sy;
      final su = z * cp + y1 * sp;
      if (sx < minX) minX = sx;
      if (sx > maxX) maxX = sx;
      if (su < minU) minU = su;
      if (su > maxU) maxU = su;
    }
  }
  if (minX > maxX) return; // nothing finite
  final extent = math.max(maxX - minX, maxU - minU);
  final scale = extent > 0 ? size * (1 - 2 * _margin) / extent : 1.0;
  final midX = (minX + maxX) / 2, midU = (minU + maxU) / 2;
  final half = size / 2;

  // Light direction (toward light) in view space; camera looks along +d.
  const lx = -0.35, ly = 0.55, lz = -0.75;
  final ll = math.sqrt(lx * lx + ly * ly + lz * lz);

  final depth = Float32List(size * size)
    ..fillRange(0, size * size, double.infinity);

  for (var t = 0; t < count; t += stride) {
    final o = t * 9;
    if (!_finite(v, o)) continue;
    // Vertex 0..2 in view space.
    var ax = 0.0, au = 0.0, ad = 0.0;
    var bx = 0.0, bu = 0.0, bd = 0.0;
    var cx = 0.0, cu = 0.0, cd = 0.0;
    for (var k = 0; k < 3; k++) {
      final x = v[o + k * 3], y = v[o + k * 3 + 1], z = v[o + k * 3 + 2];
      final y1 = x * sy + y * cy;
      final sx = x * cy - y * sy;
      final su = z * cp + y1 * sp;
      final d = y1 * cp - z * sp;
      if (k == 0) {
        ax = sx;
        au = su;
        ad = d;
      } else if (k == 1) {
        bx = sx;
        bu = su;
        bd = d;
      } else {
        cx = sx;
        cu = su;
        cd = d;
      }
    }
    // Face normal in view space, flipped toward the camera (double-sided).
    final e1x = bx - ax, e1y = bu - au, e1z = bd - ad;
    final e2x = cx - ax, e2y = cu - au, e2z = cd - ad;
    var nx = e1y * e2z - e1z * e2y;
    var ny = e1z * e2x - e1x * e2z;
    var nz = e1x * e2y - e1y * e2x;
    final nl = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (nl == 0) continue;
    if (nz > 0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    final lambert = math.max(0.0, (nx * lx + ny * ly + nz * lz) / (nl * ll));
    final shade = 0.3 + 0.7 * lambert;
    final r = (_modelR * shade).round().clamp(0, 255);
    final g = (_modelG * shade).round().clamp(0, 255);
    final b = (_modelB * shade).round().clamp(0, 255);

    // Screen space (y down).
    final x0 = (ax - midX) * scale + half, y0 = half - (au - midU) * scale;
    final x1 = (bx - midX) * scale + half, y1s = half - (bu - midU) * scale;
    final x2 = (cx - midX) * scale + half, y2 = half - (cu - midU) * scale;
    final area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1s - y0);
    if (area == 0) continue;
    final inv = 1 / area;

    var px0 = math.min(x0, math.min(x1, x2)).floor();
    var px1 = math.max(x0, math.max(x1, x2)).ceil();
    var py0 = math.min(y0, math.min(y1s, y2)).floor();
    var py1 = math.max(y0, math.max(y1s, y2)).ceil();
    if (px0 < 0) px0 = 0;
    if (py0 < 0) py0 = 0;
    if (px1 > size - 1) px1 = size - 1;
    if (py1 > size - 1) py1 = size - 1;

    var drawn = false;
    for (var py = py0; py <= py1; py++) {
      final qy = py + 0.5;
      for (var px = px0; px <= px1; px++) {
        final qx = px + 0.5;
        final w0 = ((x1 - qx) * (y2 - qy) - (x2 - qx) * (y1s - qy)) * inv;
        final w1 = ((x2 - qx) * (y0 - qy) - (x0 - qx) * (y2 - qy)) * inv;
        final w2 = 1 - w0 - w1;
        if (w0 < 0 || w1 < 0 || w2 < 0) continue;
        final z = w0 * ad + w1 * bd + w2 * cd;
        final i = py * size + px;
        if (z >= depth[i]) continue;
        depth[i] = z;
        final p = i * 3;
        pixels[p] = r;
        pixels[p + 1] = g;
        pixels[p + 2] = b;
        drawn = true;
      }
    }
    if (!drawn) {
      // Sub-pixel triangle that missed every pixel centre: splat its centroid
      // so dense meshes do not lose coverage.
      final cxp = ((x0 + x1 + x2) / 3).floor();
      final cyp = ((y0 + y1s + y2) / 3).floor();
      if (cxp >= 0 && cyp >= 0 && cxp < size && cyp < size) {
        final z = (ad + bd + cd) / 3;
        final i = cyp * size + cxp;
        if (z < depth[i]) {
          depth[i] = z;
          final p = i * 3;
          pixels[p] = r;
          pixels[p + 1] = g;
          pixels[p + 2] = b;
        }
      }
    }
  }
}

bool _finite(Float32List v, int o) {
  for (var k = 0; k < 9; k++) {
    if (!v[o + k].isFinite) return false;
  }
  return true;
}

/// Decodes [encoded] and re-encodes it as PNG fitting inside [size] x [size],
/// keeping aspect ratio. Smaller images are not upscaled.
/// Throws [FormatException] if [encoded] cannot be decoded.
Uint8List downscaleImage(Uint8List encoded, {int size = 256}) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(encoded);
  } catch (e) {
    throw FormatException('Cannot decode image: $e');
  }
  if (decoded == null) {
    throw const FormatException('Cannot decode image');
  }
  decoded = img.bakeOrientation(decoded);
  var out = decoded;
  if (decoded.width > size || decoded.height > size) {
    out = decoded.width >= decoded.height
        ? img.copyResize(
            decoded,
            width: size,
            interpolation: img.Interpolation.average,
          )
        : img.copyResize(
            decoded,
            height: size,
            interpolation: img.Interpolation.average,
          );
  }
  return img.encodePng(out);
}
