import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../formats/stl.dart';
import '../formats/three_mf.dart';

/// Loopback HTTP server for the preview WebView: serves the vendored viewer
/// assets and, read-only, files inside [root]. Every URL starts with a random
/// token so other local processes/pages cannot probe it.
class LocalServer {
  LocalServer._(
    this._server,
    this._token,
    this._root,
    this._loadAsset,
    this._scadMesh,
    this._scadUnavailable,
  ) {
    _server.listen(_handle);
  }

  static Future<LocalServer> start({
    required String root,
    required Future<Uint8List> Function(String assetPath) loadAsset,
    Future<String?> Function(String scadPath)? scadMesh,
    String? scadUnavailable,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final rnd = Random.secure();
    final token = List.generate(
      16,
      (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return LocalServer._(
      server,
      token,
      _canonical(root),
      loadAsset,
      scadMesh,
      scadUnavailable,
    );
  }

  final HttpServer _server;
  final String _token;
  final String _root;
  final Future<Uint8List> Function(String) _loadAsset;
  final Future<String?> Function(String)? _scadMesh;

  /// When set, scad requests fail with 503 and this text, which the viewer
  /// shows instead of a status code.
  final String? _scadUnavailable;

  /// Absolute, canonical paths of generated files the viewer may fetch from
  /// outside the root.
  final _generated = <String>{};

  Uri fileUri(String filePath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'file'],
    queryParameters: {'path': filePath},
  );

  /// Serves a 3MF's merged mesh as binary STL.
  Uri meshUri(String filePath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'mesh'],
    queryParameters: {'path': filePath},
  );

  /// Serves a `.scad` file's rendered STL.
  Uri scadUri(String filePath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'scad'],
    queryParameters: {'path': filePath},
  );

  /// Registers [stlFile] (an app-generated model, possibly outside the root)
  /// and returns a viewer URI that shows it.
  Uri generatedViewerUri(String stlFile) {
    _generated.add(_resolveLenient(p.canonicalize(stlFile)));
    return _viewerFor(
      Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: _server.port,
        pathSegments: [_token, 'generated'],
        queryParameters: {'path': stlFile},
      ),
    );
  }

  Uri _viewerFor(Uri file) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'viewer', 'index.html'],
    queryParameters: {'file': file.toString()},
  );

  Uri viewerUri(String filePath) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, 'viewer', 'index.html'],
    queryParameters: {
      'file': (switch (p.extension(filePath).toLowerCase()) {
        '.3mf' => meshUri(filePath),
        '.scad' => scadUri(filePath),
        _ => fileUri(filePath),
      }).toString(),
    },
  );

  Future<void> close() => _server.close(force: true);

  static String _canonical(String path) {
    final abs = p.canonicalize(path);
    try {
      return File(abs).resolveSymbolicLinksSync();
    } on FileSystemException {
      return abs;
    }
  }

  /// Resolves symlinks of the longest existing ancestor of [canonical] and
  /// re-appends the missing tail, so missing paths compare correctly
  /// (e.g. /var vs /private/var).
  static String _resolveLenient(String canonical) {
    var existing = canonical;
    final tail = <String>[];
    while (FileSystemEntity.typeSync(existing) ==
        FileSystemEntityType.notFound) {
      final parent = p.dirname(existing);
      if (parent == existing) return canonical;
      tail.insert(0, p.basename(existing));
      existing = parent;
    }
    final resolved = File(existing).resolveSymbolicLinksSync();
    return p.joinAll([resolved, ...tail]);
  }

  bool _insideRoot(String path) => path == _root || p.isWithin(_root, path);

  Future<void> _handle(HttpRequest req) async {
    try {
      if (req.method != 'GET' && req.method != 'HEAD') {
        return await _fail(req, HttpStatus.methodNotAllowed);
      }
      final segs = req.uri.pathSegments;
      if (segs.length < 2 || segs[0] != _token) {
        return await _fail(req, HttpStatus.notFound);
      }
      if (segs[1] == 'file' && segs.length == 2) {
        return await _serveFile(req, req.uri.queryParameters['path']);
      }
      if (segs[1] == 'mesh' && segs.length == 2) {
        return await _serveMesh(req, req.uri.queryParameters['path']);
      }
      if (segs[1] == 'scad' && segs.length == 2) {
        return await _serveScad(req, req.uri.queryParameters['path']);
      }
      if (segs[1] == 'generated' && segs.length == 2) {
        return await _serveGenerated(req, req.uri.queryParameters['path']);
      }
      if (segs[1] == 'viewer' && segs.length > 2) {
        return await _serveAsset(req, segs.sublist(2));
      }
      return await _fail(req, HttpStatus.notFound);
    } catch (_) {
      try {
        await _fail(req, HttpStatus.internalServerError);
      } catch (_) {}
    }
  }

  Future<void> _serveAsset(HttpRequest req, List<String> rel) async {
    if (rel.any(
      (s) =>
          s.isEmpty ||
          s == '.' ||
          s == '..' ||
          s.contains('/') ||
          s.contains('\\') ||
          s.contains('\u0000'),
    )) {
      return await _fail(req, HttpStatus.notFound);
    }
    final assetPath = p.posix.normalize('assets/viewer/${rel.join('/')}');
    if (!assetPath.startsWith('assets/viewer/')) {
      return await _fail(req, HttpStatus.notFound);
    }
    final Uint8List data;
    try {
      data = await _loadAsset(assetPath);
    } catch (_) {
      return await _fail(req, HttpStatus.notFound);
    }
    req.response
      ..headers.contentType = _contentType(rel.last)
      ..contentLength = data.length;
    if (req.method != 'HEAD') req.response.add(data);
    await req.response.close();
  }

  /// Validates a requested absolute [path] (absolute, inside the root, an
  /// existing file). Sends the error response and returns null otherwise.
  Future<String?> _checkedFile(HttpRequest req, String? path) async {
    if (path == null || path.isEmpty || !p.isAbsolute(path)) {
      await _fail(req, HttpStatus.notFound);
      return null;
    }
    final resolved = _resolveLenient(p.canonicalize(path));
    if (!_insideRoot(resolved)) {
      await _fail(req, HttpStatus.forbidden);
      return null;
    }
    if (FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file) {
      await _fail(req, HttpStatus.notFound);
      return null;
    }
    return resolved;
  }

  Future<void> _serveFile(HttpRequest req, String? path) async {
    final resolved = await _checkedFile(req, path);
    if (resolved == null) return;
    final file = File(resolved);
    req.response
      ..headers.contentType = _contentType(resolved)
      ..contentLength = await file.length();
    if (req.method == 'HEAD') return await req.response.close();
    await req.response.addStream(file.openRead());
    await req.response.close();
  }

  Future<void> _serveMesh(HttpRequest req, String? path) async {
    final resolved = await _checkedFile(req, path);
    if (resolved == null) return;
    final Uint8List stl;
    try {
      stl = await Isolate.run(() {
        final mesh = readThreeMfMesh(File(resolved).readAsBytesSync());
        if (mesh.triangleCount == 0) {
          throw const FormatException('3MF contains no triangles');
        }
        return encodeBinaryStl(mesh);
      });
    } on FormatException {
      return await _fail(req, HttpStatus.unprocessableEntity);
    }
    req.response
      ..headers.contentType = ContentType('model', 'stl')
      ..contentLength = stl.length;
    if (req.method != 'HEAD') req.response.add(stl);
    await req.response.close();
  }

  Future<void> _serveScad(HttpRequest req, String? path) async {
    final resolved = await _checkedFile(req, path);
    if (resolved == null) return;
    final unavailable = _scadUnavailable;
    if (unavailable != null) {
      return await _fail(
        req,
        HttpStatus.serviceUnavailable,
        message: unavailable,
      );
    }
    final render = _scadMesh;
    final stlPath = render == null ? null : await render(resolved);
    if (stlPath == null || !File(stlPath).existsSync()) {
      return await _fail(req, HttpStatus.unprocessableEntity);
    }
    await _sendFile(req, File(stlPath), ContentType('model', 'stl'));
  }

  Future<void> _serveGenerated(HttpRequest req, String? path) async {
    if (path == null || path.isEmpty || !p.isAbsolute(path)) {
      return await _fail(req, HttpStatus.notFound);
    }
    final resolved = _resolveLenient(p.canonicalize(path));
    if (!_generated.contains(resolved)) {
      return await _fail(req, HttpStatus.forbidden);
    }
    if (FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file) {
      return await _fail(req, HttpStatus.notFound);
    }
    await _sendFile(req, File(resolved), _contentType(resolved));
  }

  Future<void> _sendFile(HttpRequest req, File file, ContentType type) async {
    req.response
      ..headers.contentType = type
      ..contentLength = await file.length();
    if (req.method == 'HEAD') return await req.response.close();
    await req.response.addStream(file.openRead());
    await req.response.close();
  }

  Future<void> _fail(HttpRequest req, int status, {String? message}) async {
    req.response.statusCode = status;
    if (message != null) {
      req.response
        ..headers.contentType = ContentType.text
        ..write(message);
    }
    await req.response.close();
  }

  static ContentType _contentType(String name) {
    switch (p.extension(name).toLowerCase()) {
      case '.html':
        return ContentType('text', 'html', charset: 'utf-8');
      case '.js':
        return ContentType('text', 'javascript', charset: 'utf-8');
      case '.css':
        return ContentType('text', 'css', charset: 'utf-8');
      case '.json':
        return ContentType('application', 'json', charset: 'utf-8');
      case '.txt':
      case '.md':
        return ContentType('text', 'plain', charset: 'utf-8');
      case '.stl':
        return ContentType('model', 'stl');
      case '.3mf':
        return ContentType('model', '3mf');
      case '.pdf':
        return ContentType('application', 'pdf');
      case '.png':
        return ContentType('image', 'png');
      case '.jpg':
      case '.jpeg':
        return ContentType('image', 'jpeg');
      case '.webp':
        return ContentType('image', 'webp');
      case '.gif':
        return ContentType('image', 'gif');
      default:
        return ContentType('application', 'octet-stream');
    }
  }
}
