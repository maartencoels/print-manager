import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/platform/file_actions.dart';
import 'package:print_browser/server/local_server.dart';
import 'package:print_browser/server/server_status.dart';
import 'package:print_browser/ui/details_pane.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

class FakeServer implements LocalServer {
  @override
  Uri viewerUri(String f) => Uri.parse('http://x/viewer?f=$f');
  @override
  Uri fileUri(String f) => Uri.parse('http://x/file?p=$f');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late Directory tmp;
  late String root;
  late IndexDb db;
  late AppState state;
  late FakeActions actions;
  late ValueNotifier<ServerStatus> server;
  late int retries;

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
    server = ValueNotifier(const ServerStarting());
    retries = 0;
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
    File(state.settingsFile.path).existsSync()
        ? state.settingsFile.deleteSync()
        : null;
  });

  Future<void> pumpPane(WidgetTester t, String? rel) async {
    t.view.physicalSize = const Size(400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    if (rel != null) state.select('$root/$rel');
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetailsPane(
            state: state,
            actions: actions,
            server: server,
            onRetryServer: () => retries++,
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

  Future<void> pumpPaneNoSelection(WidgetTester t) => pumpPane(t, null);

  testWidgets('no selection shows the open folder', (t) async {
    state.openFolder('$root/Proj');
    await pumpPaneNoSelection(t);
    expect(find.text('Proj'), findsOneWidget);
    expect(find.byKey(const ValueKey('override-not-project')), findsOneWidget);
    expect(find.text('Model files'), findsOneWidget);
  });

  testWidgets('root with no selection hides override controls', (t) async {
    expect(db.get(root), isNull); // matches real indexer output
    await pumpPaneNoSelection(t);
    expect(find.byKey(const ValueKey('details-list')), findsOneWidget);
    expect(find.text(root.split('/').last), findsOneWidget);
    expect(find.text('Select a file or folder'), findsNothing);
    expect(find.byKey(const ValueKey('override-treat-project')), findsNothing);
    expect(find.byKey(const ValueKey('override-not-project')), findsNothing);
  });

  testWidgets('open folder missing from index shows placeholder', (t) async {
    state.currentFolder = '$root/gone';
    await pumpPaneNoSelection(t);
    expect(find.text('Select a file or folder'), findsOneWidget);
  });

  testWidgets('STL shows name and size, no action buttons', (t) async {
    await pumpPane(t, 'loose.stl');
    expect(find.text('loose.stl'), findsOneWidget);
    expect(find.textContaining('1 B'), findsOneWidget);
    expect(find.byKey(const ValueKey('action-open')), findsNothing);
    expect(find.byKey(const ValueKey('action-reveal')), findsNothing);
    expect(find.byKey(const ValueKey('action-copy')), findsNothing);
    expect(find.text('Zip'), findsNothing);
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

  testWidgets('no 3D toggle while the large viewer shows the model', (t) async {
    server.value = ServerReady(FakeServer());
    state.openViewer('$root/loose.stl', ['$root/loose.stl']);
    await pumpPane(t, null);
    expect(find.text('loose.stl'), findsOneWidget);
    expect(find.byKey(const ValueKey('toggle-3d')), findsNothing);
    expect(find.byKey(const ValueKey('web')), findsNothing);
    expect(find.byIcon(Icons.view_in_ar), findsOneWidget); // thumbnail slot
    expect(find.byKey(const ValueKey('details-open')), findsOneWidget);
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

  testWidgets('project shows README markdown, models and override', (t) async {
    await pumpPane(t, 'Proj');
    expect(find.text('Hello readme'), findsOneWidget); // rendered, no '#'
    expect(find.text('plain notes'), findsNothing);
    expect(find.byKey(ValueKey('open:$root/Proj/a.stl')), findsOneWidget);
    expect(find.byKey(ValueKey('open:$root/Proj/files/b.3mf')), findsOneWidget);
    await t.tap(find.byKey(ValueKey('open:$root/Proj/files/b.3mf')));
    await t.pump();
    expect(actions.calls, ['open:$root/Proj/files/b.3mf']);

    expect(find.text('Zip'), findsNothing);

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

  testWidgets('part folder shows a note instead of Treat as project', (
    t,
  ) async {
    await pumpPane(t, 'Proj/files');
    expect(find.text('Treat as project'), findsNothing);
    expect(find.text('Part of Proj'), findsOneWidget);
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

  testWidgets('unsupported type shows generic icon', (t) async {
    await pumpPane(t, 'gadget.f3d');
    expect(find.byKey(const ValueKey('generic-icon')), findsOneWidget);
  });

  group('details Open button', () {
    const key = ValueKey('details-open');
    testWidgets('STL: button opens that file', (t) async {
      await pumpPane(t, 'loose.stl');
      expect(find.byKey(key), findsOneWidget);
      await t.tap(find.byKey(key));
      await t.pump();
      expect(actions.calls, ['open:$root/loose.stl']);
    });

    testWidgets('3MF: button present', (t) async {
      await pumpPane(t, 'thing.3mf');
      expect(find.byKey(key), findsOneWidget);
    });

    testWidgets('folder and PDF: no button', (t) async {
      write('doc.pdf');
      db.upsert(rec('$root/doc.pdf', FileKind.pdf));
      await pumpPane(t, 'Cat');
      expect(find.byKey(key), findsNothing);
      state.select('$root/doc.pdf');
      await t.pump();
      expect(find.byKey(key), findsNothing);
    });

    testWidgets('open error shows snackbar', (t) async {
      actions.error = FileActionException('Cannot open it');
      await pumpPane(t, 'loose.stl');
      await t.tap(find.byKey(key));
      await t.pump();
      expect(find.text('Cannot open it'), findsOneWidget);
    });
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
