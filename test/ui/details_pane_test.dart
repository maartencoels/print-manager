import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/indexer.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/platform/file_actions.dart';
import 'package:print_browser/server/local_server.dart';
import 'package:print_browser/server/server_status.dart';
import 'package:print_browser/ui/details_pane.dart';

import '../fixtures/fixtures.dart';

class FakeActions implements FileActions {
  final calls = <String>[];
  Object? error;
  String zipResult = '/dest/Proj.zip';
  Completer<void>? zipGate;
  @override
  Future<void> open(String path) async {
    calls.add('open:$path');
    if (error != null) throw error!;
  }

  @override
  Future<void> reveal(String path) async => calls.add('reveal:$path');
  @override
  Future<String> zipFolder(String folder, String destDir) async {
    calls.add('zip:$folder:$destDir');
    await zipGate?.future;
    if (error != null) throw error!;
    return zipResult;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeServer implements LocalServer {
  @override
  Uri viewerUri(String f) => Uri.parse('http://x/viewer?f=$f');
  @override
  Uri fileUri(String f) => Uri.parse('http://x/file?p=$f');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class FakeIndexer implements Indexer {
  final overrides = <Map<String, bool>>[];
  @override
  Stream<void> get changes => const Stream.empty();
  @override
  void setOverrides(Map<String, bool> o) => overrides.add(o);
  @override
  Future<ScanStats> scan() async => const ScanStats();
  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late Directory tmp;
  late String root;
  late IndexDb db;
  late AppState state;
  late FakeActions actions;
  late List<List<String>> copied;
  late ValueNotifier<ServerStatus> server;
  late int retries;
  String? picked;

  EntryRecord rec(String path, FileKind kind, {int size = 2048}) {
    final f = File(path);
    final stat = f.existsSync() ? f.statSync() : null;
    return EntryRecord(
      path: path,
      parent: f.parent.path,
      name: path.split('/').last,
      kind: kind,
      size: stat?.size ?? size,
      mtimeMs: stat?.modified.millisecondsSinceEpoch ?? 1,
    );
  }

  void write(String rel, [Object content = 'x']) {
    final f = File('$root/$rel')..createSync(recursive: true);
    if (content is List<int>) {
      f.writeAsBytesSync(content);
    } else {
      f.writeAsStringSync('$content');
    }
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('details_test');
    root = tmp.path;
    write('loose.stl');
    write(
      'thing.3mf',
      threeMf(metadata: {'Title': 'Cool Bracket', 'Designer': 'Jane Doe'}),
    );
    write('broken.3mf', 'not a zip');
    write('gadget.f3d');
    write('Proj/Readme.MD', '# Hello readme');
    write('Proj/notes.txt', 'plain notes');
    write('Proj/a.stl');
    write('Proj/files/b.3mf', threeMf());
    write('NoReadme/a.stl');
    write('NoReadme/instructions.txt', 'steps');
    write('NoReadme/z.md', 'zed');
    write('Cat/x.stl');
    db = IndexDb.memory(root: root);
    for (final d in ['Proj', 'Proj/files', 'NoReadme', 'Cat']) {
      db.upsert(rec('$root/$d', FileKind.folder));
    }
    for (final f in [
      'loose.stl',
      'thing.3mf',
      'broken.3mf',
      'gadget.f3d',
      'Proj/Readme.MD',
      'Proj/notes.txt',
      'Proj/a.stl',
      'Proj/files/b.3mf',
      'NoReadme/a.stl',
      'NoReadme/instructions.txt',
      'NoReadme/z.md',
      'Cat/x.stl',
    ]) {
      db.upsert(rec('$root/$f', kindForPath(f)));
    }
    db.setRoles({
      '$root/Proj': FolderRole.project,
      '$root/Proj/files': FolderRole.part,
      '$root/NoReadme': FolderRole.project,
      '$root/Cat': FolderRole.category,
    });
    state = AppState(
      settings: Settings(),
      settingsFile: File('$root/../details_settings_${tmp.hashCode}.json'),
      openIndex: (r, {previousRoot}) => (db: db, indexer: FakeIndexer()),
    );
    await state.chooseRoot(root);
    actions = FakeActions();
    copied = [];
    server = ValueNotifier(const ServerStarting());
    retries = 0;
    picked = '/dest';
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
    File(state.settingsFile.path).existsSync()
        ? state.settingsFile.deleteSync()
        : null;
  });

  Future<void> pumpPane(WidgetTester t, String rel) async {
    t.view.physicalSize = const Size(400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    state.select('$root/$rel');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetailsPane(
            state: state,
            actions: actions,
            copyToPasteboard: (paths) async => copied.add(paths),
            server: server,
            onRetryServer: () => retries++,
            pickDirectory: () async => picked,
            previewBuilder: (uri) =>
                Text('WEB $uri', key: const ValueKey('web')),
          ),
        ),
      ),
    );
    // Let real IO / isolates finish.
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await t.pump();
    }
  }

  testWidgets('STL shows name, size and actions, no Zip', (t) async {
    await pumpPane(t, 'loose.stl');
    expect(find.text('loose.stl'), findsOneWidget);
    expect(find.textContaining('1 B'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Show in Finder'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Zip'), findsNothing);
    await t.tap(find.text('Open'));
    await t.tap(find.text('Show in Finder'));
    await t.tap(find.text('Copy'));
    await t.pump();
    expect(actions.calls, ['open:$root/loose.stl', 'reveal:$root/loose.stl']);
    expect(copied, [
      ['$root/loose.stl'],
    ]);
  });

  testWidgets('3D toggle loads the web preview only on demand', (t) async {
    await pumpPane(t, 'loose.stl');
    expect(find.byKey(const ValueKey('web')), findsNothing);
    // Server not started yet: toggle disabled.
    expect(
      t.widget<FilterChip>(find.byKey(const ValueKey('toggle-3d'))).onSelected,
      isNull,
    );
    server.value = ServerReady(FakeServer());
    await t.pump();
    await t.tap(find.byKey(const ValueKey('toggle-3d')));
    await t.pump();
    expect(find.text('WEB http://x/viewer?f=$root/loose.stl'), findsOneWidget);
  });

  testWidgets('3MF shows Title and Designer', (t) async {
    await pumpPane(t, 'thing.3mf');
    expect(find.textContaining('Cool Bracket'), findsOneWidget);
    expect(find.textContaining('Jane Doe'), findsOneWidget);
  });

  testWidgets('unreadable 3MF has no metadata section and no crash', (t) async {
    await pumpPane(t, 'broken.3mf');
    expect(find.byKey(const ValueKey('threemf-metadata')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('PDF uses the file URI web preview', (t) async {
    write('doc.pdf');
    db.upsert(rec('$root/doc.pdf', FileKind.pdf));
    server.value = ServerReady(FakeServer());
    await pumpPane(t, 'doc.pdf');
    expect(find.text('WEB http://x/file?p=$root/doc.pdf'), findsOneWidget);
  });

  testWidgets('project shows README markdown, models, zip and override', (
    t,
  ) async {
    await pumpPane(t, 'Proj');
    expect(find.text('Hello readme'), findsOneWidget); // rendered, no '#'
    expect(find.text('plain notes'), findsNothing);
    expect(find.byKey(ValueKey('open:$root/Proj/a.stl')), findsOneWidget);
    expect(find.byKey(ValueKey('open:$root/Proj/files/b.3mf')), findsOneWidget);
    await t.tap(find.byKey(ValueKey('open:$root/Proj/files/b.3mf')));
    await t.pump();
    expect(actions.calls, ['open:$root/Proj/files/b.3mf']);

    await t.tap(find.text('Zip'));
    await t.pump();
    expect(actions.calls.last, 'zip:$root/Proj:/dest');
    expect(find.text('Created /dest/Proj.zip'), findsOneWidget);

    expect(find.text('Reset to automatic'), findsNothing);
    await t.runAsync(() async {
      await t.tap(find.text('Not a project'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    expect(state.settings.projectOverrides['$root/Proj'], false);
    expect(find.text('Reset to automatic'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('Reset to automatic'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    expect(state.settings.projectOverrides, isEmpty);
  });

  testWidgets('project without README lists txt/md files', (t) async {
    await pumpPane(t, 'NoReadme');
    expect(
      find.byKey(ValueKey('doc:$root/NoReadme/instructions.txt')),
      findsOneWidget,
    );
    expect(find.byKey(ValueKey('doc:$root/NoReadme/z.md')), findsOneWidget);
    expect(find.text('steps'), findsNothing);
  });

  testWidgets('zip cancel does nothing, zip error shows snackbar', (t) async {
    await pumpPane(t, 'Proj');
    picked = null;
    await t.tap(find.text('Zip'));
    await t.pump();
    expect(actions.calls, isEmpty);
    picked = '/dest';
    actions.error = FileActionException('disk full');
    await t.tap(find.text('Zip'));
    await t.pump();
    expect(find.text('disk full'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('zip shows a Zipping state and disables the button', (t) async {
    await pumpPane(t, 'Proj');
    picked = '/dest';
    actions.zipGate = Completer<void>();
    await t.tap(find.text('Zip'));
    await t.pump();
    expect(find.text('Zipping…'), findsOneWidget);
    final btn = t.widget<OutlinedButton>(
      find.byKey(const ValueKey('action-zip')),
    );
    expect(btn.onPressed, isNull);
    actions.zipGate!.complete();
    await t.pump();
    await t.pump();
    expect(find.text('Zipping…'), findsNothing);
    expect(find.text('Created /dest/Proj.zip'), findsOneWidget);
  });

  testWidgets('part folder shows a note instead of Treat as project', (
    t,
  ) async {
    await pumpPane(t, 'Proj/files');
    expect(find.text('Treat as project'), findsNothing);
    expect(find.text('Part of Proj'), findsOneWidget);
  });

  testWidgets('open error shows snackbar', (t) async {
    await pumpPane(t, 'loose.stl');
    actions.error = FileActionException('no app');
    await t.tap(find.text('Open'));
    await t.pump();
    expect(find.text('no app'), findsOneWidget);
  });

  testWidgets('category offers Treat as project', (t) async {
    await pumpPane(t, 'Cat');
    expect(find.text('Treat as project'), findsOneWidget);
    expect(find.text('Not a project'), findsNothing);
    await t.runAsync(() async {
      await t.tap(find.text('Treat as project'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    expect(state.settings.projectOverrides['$root/Cat'], true);
  });

  testWidgets('unsupported type shows generic icon and actions', (t) async {
    await pumpPane(t, 'gadget.f3d');
    expect(find.byKey(const ValueKey('generic-icon')), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Show in Finder'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
  });

  for (final rel in ['loose.stl', 'doc.pdf']) {
    testWidgets('failed server shows message and Retry for $rel', (t) async {
      write('doc.pdf');
      db.upsert(rec('$root/doc.pdf', FileKind.pdf));
      server.value = ServerFailed('port in use');
      await pumpPane(t, rel);
      if (rel.endsWith('.stl')) {
        await t.tap(find.byKey(const ValueKey('toggle-3d')));
        await t.pump();
      }
      expect(find.text('Viewer unavailable: port in use'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await t.tap(find.byKey(const ValueKey('viewer-retry')));
      expect(retries, 1);
    });
  }
}
