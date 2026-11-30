import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app_state.dart';
import 'app/cache.dart';
import 'app/settings.dart';
import 'index/index_db.dart';
import 'index/indexer.dart';
import 'organize/file_operations.dart';
import 'platform/file_actions.dart';
import 'platform/native_bridge.dart';
import 'server/local_server.dart';
import 'server/server_status.dart';
import 'ui/browser_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = (await getApplicationSupportDirectory()).path;
  final settingsFile = File(p.join(support, 'settings.json'));
  final settings = await Settings.load(settingsFile);
  final bridge = NativeBridge();

  ({IndexDb db, Indexer indexer}) openIndex(
    String root, {
    String? previousRoot,
  }) {
    final cache = Directory(p.join(support, 'cache'));
    final thumbs = Directory(p.join(cache.path, 'thumbs'));
    prepareCacheForRoot(cache, previousRoot, root);
    IndexDb open() {
      thumbs.createSync(recursive: true);
      return IndexDb.open(p.join(cache.path, 'index.db'), root: root);
    }

    IndexDb db;
    try {
      db = open();
    } catch (_) {
      // The cache is disposable: rebuild it from scratch.
      if (cache.existsSync()) cache.deleteSync(recursive: true);
      db = open();
    }
    return (
      db: db,
      indexer: Indexer(
        root: root,
        db: db,
        thumbsDir: thumbs.path,
        pdfText: bridge.pdfText,
        overrides: settings.projectOverrides,
      ),
    );
  }

  final state = AppState(
    settings: settings,
    settingsFile: settingsFile,
    openIndex: openIndex,
    fileOpsFor: (root) => FileOperations(root: root, trash: bridge.trash),
    readPasteboard: bridge.readPasteboardFiles,
    writePasteboard: bridge.copyToPasteboard,
  );
  runApp(PrintBrowserApp(state: state, bridge: bridge));
  unawaited(state.start());
}

/// Owns the [LocalServer] (one per root) and wires the real collaborators.
class PrintBrowserApp extends StatefulWidget {
  const PrintBrowserApp({super.key, required this.state, required this.bridge});
  final AppState state;
  final NativeBridge bridge;

  @override
  State<PrintBrowserApp> createState() => _PrintBrowserAppState();
}

class _PrintBrowserAppState extends State<PrintBrowserApp> {
  final _server = ValueNotifier<ServerStatus>(const ServerStarting());
  final _actions = FileActions();
  String? _serverRoot;
  int _generation = 0;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_syncServer);
    _syncServer();
  }

  void _syncServer() {
    final root = widget.state.root;
    if (root == _serverRoot) return;
    _startServer(root);
  }

  void _closeServer(LocalServer s) {
    unawaited(
      s.close().catchError((Object e) {
        debugPrint('Print Browser: could not close local server: $e');
      }),
    );
  }

  void _startServer(String? root) {
    _serverRoot = root;
    final gen = ++_generation;
    final old = _server.value;
    _server.value = const ServerStarting();
    if (old is ServerReady) _closeServer(old.server);
    if (root == null) return;
    LocalServer.start(
          root: root,
          loadAsset: (a) async =>
              (await rootBundle.load(a)).buffer.asUint8List(),
        )
        .then((s) {
          if (_disposed || gen != _generation) {
            _closeServer(s); // stale start (root changed or retried meanwhile)
          } else {
            _server.value = ServerReady(s);
          }
        })
        .catchError((Object e) {
          if (_disposed || gen != _generation) return;
          debugPrint('Print Browser: could not start local server: $e');
          _server.value = ServerFailed(e);
          widget.state.reportError('Could not start the preview server: $e');
        });
  }

  void _retryServer() => _startServer(widget.state.root);

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    widget.state.removeListener(_syncServer);
    final s = _server.value;
    if (s is ServerReady) _closeServer(s.server);
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Print Browser',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: BrowserScreen(
        state: widget.state,
        fileActions: _actions,
        copyToPasteboard: widget.bridge.copyToPasteboard,
        server: _server,
        onRetryServer: _retryServer,
      ),
    );
  }
}
