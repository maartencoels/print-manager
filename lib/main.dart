import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app_state.dart';
import 'app/cache.dart';
import 'app/settings.dart';
import 'index/index_db.dart';
import 'index/indexer.dart';
import 'platform/native_bridge.dart';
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
  );
  runApp(PrintBrowserApp(state: state));
  unawaited(state.start());
}

// Task 10 creates the LocalServer and passes it down; it is not started here.
class PrintBrowserApp extends StatelessWidget {
  const PrintBrowserApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Print Browser',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: BrowserScreen(state: state),
    );
  }
}
