import 'dart:async';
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
import 'package:print_browser/scad/openscad_renderer.dart';
import 'package:print_browser/scad/scad_customizer.dart';
import 'package:print_browser/server/server_status.dart';
import 'package:print_browser/ui/details_pane.dart';

import '../fixtures/fakes.dart';
import '../fixtures/fixtures.dart';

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
            previewBuilder: (uri, {onKey}) =>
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

  late FakeIndexer scadIndexer;
  FakeScadRenderer useScad() {
    final r = FakeScadRenderer();
    scadIndexer = FakeIndexer();
    state = AppState(
      settings: Settings(),
      settingsFile: File('$root/../details_settings2_${tmp.hashCode}.json'),
      openIndex: (rt, {previousRoot}) => (db: db, indexer: scadIndexer),
      scad: r,
    );
    return r;
  }

  Future<void> addScad(String rel, {String? thumb, String? src}) async {
    write(rel, src ?? 'width = 20; // [10:1:50]\ncube(width);\n');
    final e = rec('$root/$rel', FileKind.scad);
    db.upsert(
      EntryRecord(
        path: e.path,
        parent: e.parent,
        name: e.name,
        kind: e.kind,
        size: e.size,
        mtimeMs: e.mtimeMs,
        thumbPath: thumb,
      ),
    );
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

  group('scad', () {
    final source = find.byKey(const ValueKey('scad-source'));
    final generate = find.byKey(const ValueKey('customize-generate'));
    final bar = find.byKey(const ValueKey('customize-bar'));

    Future<void> pumpManyParams(WidgetTester t) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      final src = [for (var i = 0; i < 40; i++) 'p$i = $i; // [0:100]']
          .join('\n');
      await addScad('p.scad', thumb: '$root/none.png', src: '$src\ncube(1);\n');
      await pumpPane(t, 'p.scad'); // 400 x 1400
    }

    testWidgets('controls stay on screen with many parameters', (t) async {
      await pumpManyParams(t);
      expect(bar, findsOneWidget);
      expect(generate.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('customize-export')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('customize-set-picker')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('param-p39')).hitTestable(),
        findsNothing,
      );
      // The bar sits at the bottom of the pane.
      expect(
        t.getBottomLeft(bar).dy,
        t.getBottomLeft(find.byType(DetailsPane)).dy,
      );
    });

    testWidgets('a narrow pane wraps the bar without overflow', (t) async {
      await pumpManyParams(t);
      t.view.physicalSize = const Size(300, 1400);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(generate.hitTestable(), findsOneWidget);
    });

    testWidgets('selecting another file removes the bar', (t) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      expect(bar, findsOneWidget);
      state.select('$root/loose.stl');
      await t.pump();
      expect(bar, findsNothing);
      expect(find.byKey(const ValueKey('details-list')), findsOneWidget);
    });

    testWidgets('without a thumbnail shows the source card and no form', (
      t,
    ) async {
      final r = useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad');
      await pumpPane(t, 'p.scad');
      expect(source, findsOneWidget);
      expect(find.text('OpenSCAD source'), findsOneWidget);
      expect(find.byKey(const ValueKey('toggle-3d')), findsNothing);
      expect(find.byKey(const ValueKey('param-width')), findsNothing);
      expect(generate, findsNothing);
      expect(r.calls.map((c) => c.path), [
        '$root/p.scad',
      ]); // error lookup on selection
      expect(scadIndexer.calls, isNot(contains('requeue:$root/p.scad')));
      expect(bar, findsNothing);
    });

    testWidgets('with a thumbnail shows the model preview and the form', (
      t,
    ) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      expect(source, findsNothing);
      expect(find.byKey(const ValueKey('toggle-3d')), findsOneWidget);
      expect(find.byKey(const ValueKey('param-width')), findsOneWidget);
    });

    testWidgets('no Save as default button', (t) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      expect(generate, findsOneWidget);
      expect(find.byKey(const ValueKey('customize-default')), findsNothing);
    });

    testWidgets('a render that works now queues a new index render', (t) async {
      final r = useScad();
      r.results['$root/p.scad'] = ScadOk('$root/p.stl');
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad');
      await pumpPane(t, 'p.scad');
      expect(scadIndexer.calls, contains('requeue:$root/p.scad'));
    });

    testWidgets('an edited scad shows its new parameters when re-selected', (
      t,
    ) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      expect(find.byKey(const ValueKey('param-width')), findsOneWidget);
      await t.runAsync(() async {
        File('$root/p.scad')
          ..writeAsStringSync('depth = 5; // [1:10]\ncube(depth);\n')
          ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      });
      state.select('$root/loose.stl');
      await t.pump();
      await pumpPane(t, 'p.scad');
      expect(find.byKey(const ValueKey('param-width')), findsNothing);
      expect(find.byKey(const ValueKey('param-depth')), findsOneWidget);
    });

    testWidgets('a source that cannot be read shows why', (t) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await t.runAsync(() async {
        Process.runSync('chmod', ['000', '$root/p.scad']);
      });
      await pumpPane(t, 'p.scad');
      expect(find.textContaining('Could not read p.scad'), findsOneWidget);
      expect(generate, findsNothing);
      expect(bar, findsNothing);
    });

    testWidgets('a failed index render shows its error', (t) async {
      final r = useScad();
      r.results['$root/p.scad'] = ScadError('ERROR: bad syntax');
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad');
      await pumpPane(t, 'p.scad');
      expect(find.text('ERROR: bad syntax'), findsOneWidget);
    });

    testWidgets('unavailable renderer says so and has no form', (t) async {
      final r = useScad();
      r.available = false;
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad');
      await pumpPane(t, 'p.scad');
      expect(find.text(openScadMissingMessage), findsOneWidget);
      expect(generate, findsNothing);
      expect(r.calls, isEmpty);
      expect(bar, findsNothing);
    });

    testWidgets('no parameters shows no form', (t) async {
      useScad();
      await t.runAsync(() => state.chooseRoot(root));
      await addScad(
        'lib.scad',
        thumb: '$root/none.png',
        src: 'module m() { cube(1); }\n',
      );
      await pumpPane(t, 'lib.scad');
      expect(generate, findsNothing);
      expect(bar, findsNothing);
    });

    testWidgets('deselecting mid-render cancels it', (t) async {
      final r = useScad();
      final hold = Completer<void>();
      r.valueHolds.add(hold);
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      await t.tap(generate);
      await t.pump();
      expect(
        state.customizerFor('$root/p.scad').status,
        CustomizeStatus.rendering,
      );
      state.select('$root/loose.stl');
      await t.pump();
      expect(r.valueCalls.single.cancel!.isCancelled, isTrue);
      expect(state.customizerFor('$root/p.scad').status, CustomizeStatus.idle);
    });

    testWidgets('a short pane keeps a running render and the controls', (
      t,
    ) async {
      final r = useScad();
      r.valueHolds.add(Completer<void>());
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      await t.tap(generate);
      await t.pump();
      // So short that the form scrolls out of the list's build range.
      t.view.physicalSize = const Size(400, 340);
      await t.pump();
      expect(find.byKey(const ValueKey('param-width')), findsNothing);
      expect(r.valueCalls.single.cancel!.isCancelled, isFalse);
      expect(
        state.customizerFor('$root/p.scad').status,
        CustomizeStatus.rendering,
      );
      expect(bar, findsOneWidget);
    });

    testWidgets('a pane shorter than the controls caps the bar', (t) async {
      final r = useScad();
      r.valueHolds.add(Completer<void>());
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      await t.tap(generate); // rendering: the tallest set of controls
      await t.pump();
      t.view.physicalSize = const Size(300, 200);
      await t.pump();
      expect(t.takeException(), isNull);
      expect(t.getSize(bar).height, lessThanOrEqualTo(100));
      // The controls scroll inside the bar instead of spilling out.
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('customize-reset')),
        50,
        scrollable: find
            .descendant(of: bar, matching: find.byType(Scrollable))
            .first,
      );
      expect(
        find.byKey(const ValueKey('customize-reset')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('unmounting the pane cancels a running render', (t) async {
      final r = useScad();
      r.valueHolds.add(Completer<void>());
      await t.runAsync(() => state.chooseRoot(root));
      await addScad('p.scad', thumb: '$root/none.png');
      await pumpPane(t, 'p.scad');
      await t.tap(generate);
      await t.pump();
      await t.pumpWidget(const SizedBox());
      expect(r.valueCalls.single.cancel!.isCancelled, isTrue);
    });
  });
}
