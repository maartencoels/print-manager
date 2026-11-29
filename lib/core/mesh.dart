import 'dart:typed_data';

class Bounds {
  const Bounds(
    this.minX,
    this.minY,
    this.minZ,
    this.maxX,
    this.maxY,
    this.maxZ,
  );

  final double minX, minY, minZ, maxX, maxY, maxZ;
}

/// Triangle soup: 9 floats (3 vertices x xyz) per triangle.
class Mesh {
  Mesh(this.vertices);

  final Float32List vertices;

  int get triangleCount => vertices.length ~/ 9;

  Bounds? _bounds;

  Bounds get bounds => _bounds ??= _computeBounds();

  Bounds _computeBounds() {
    if (vertices.length < 3) return const Bounds(0, 0, 0, 0, 0, 0);
    var minX = vertices[0], minY = vertices[1], minZ = vertices[2];
    var maxX = minX, maxY = minY, maxZ = minZ;
    for (var i = 3; i + 2 < vertices.length; i += 3) {
      final x = vertices[i], y = vertices[i + 1], z = vertices[i + 2];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      if (z < minZ) minZ = z;
      if (z > maxZ) maxZ = z;
    }
    return Bounds(minX, minY, minZ, maxX, maxY, maxZ);
  }
}
