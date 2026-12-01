import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/server/server_status.dart';
import 'package:print_browser/ui/browser_screen.dart';

import '../fixtures/fakes.dart';

void main() {
  late Directory tmp;
  late IndexDb db;
  late AppState state;
  late ValueNotifier<ServerStatus> server;
  late int retries;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('large_viewer_test');
    db = IndexDb.memory(root: '/r');
    for (final r in [
      rec('/r/A', FileKind.folder),
      rec('/r/A/Sub', FileKind.folder),
      rec('/r/A/a.stl', FileKind.stl),
      rec('/r/A/b.3mf', FileKind.threeMf),
      rec('/r/A/c.stl', FileKind.stl),
      rec('/r/A/note.txt', FileKind.text),
      rec('/r/Solo', FileKind.folder),
      rec('/r/Solo/only.stl', FileKind.stl),
    ]) {
      db.upsert(r);
    }
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: FakeIndexer()),
    );
    await state.chooseRoot('/r');
    state.openFolder('/r/A');
    server = ValueNotifier(ServerReady(FakeServer()));
    retries = 0;
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpScreen(WidgetTester t) async {
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: BrowserScreen(
          state: state,
          fileActions: FakeActions(),
          server: server,
          onRetryServer: () => retries++,
          previewBuilder: (uri) => Text('WEB $uri'),
        ),
      ),
    );
    await t.pump();
  }

  Future<void> doubleTap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(f);
    await t.pump(const Duration(milliseconds: 500));
  }

  Finder card(String path) => find.byKey(ValueKey('card:$path'));
  final header = find.byKey(const ValueKey('viewer-header'));
  final position = find.byKey(const ValueKey('viewer-position'));
  final prev = find.byKey(const ValueKey('viewer-prev'));
  final next = find.byKey(const ValueKey('viewer-next'));
  Finder inDetails(String text) => find.descendant(
    of: find.byKey(const ValueKey('details-slot')),
    matching: find.text(text),
  );
  bool enabled(WidgetTester t, Finder button) =>
      t.widget<IconButton>(button).onPressed != null;

  testWidgets('double-click on a model opens the large viewer', (t) async {
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/a.stl'));
    expect(state.viewerPath, '/r/A/a.stl');
    expect(header, findsOneWidget);
    expect(find.text('WEB http://x/viewer?f=/r/A/a.stl'), findsOneWidget);
    expect(card('/r/A/b.3mf'), findsNothing); // grid is replaced
  });

  testWidgets('cmd-click on a model card toggles selection at once', (t) async {
    await pumpScreen(t);
    state.select('/r/A/a.stl');
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.tap(card('/r/A/c.stl'));
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(state.selection, {'/r/A/a.stl', '/r/A/c.stl'});
  });

  testWidgets('a quick double click on a model opens the viewer', (t) async {
    await pumpScreen(t);
    await t.tap(card('/r/A/b.3mf'));
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(card('/r/A/b.3mf'));
    await t.pump();
    expect(state.viewerPath, '/r/A/b.3mf');
  });

  testWidgets('two clicks further apart than the timeout only select', (
    t,
  ) async {
    await pumpScreen(t);
    await t.tap(card('/r/A/b.3mf'));
    await t.pump(kDoubleTapTimeout + const Duration(milliseconds: 50));
    await t.tap(card('/r/A/b.3mf'));
    await t.pump();
    expect(state.viewerOpen, isFalse);
    expect(state.selectedPath, '/r/A/b.3mf');
  });

  testWidgets('clicks on two different cards are not a double click', (
    t,
  ) async {
    await pumpScreen(t);
    await t.tap(card('/r/A/a.stl'));
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(card('/r/A/c.stl'));
    await t.pump();
    expect(state.viewerOpen, isFalse);
    expect(state.selectedPath, '/r/A/c.stl');
  });

  testWidgets('double-click on a folder still opens the folder', (t) async {
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/Sub'));
    expect(state.currentFolder, '/r/A/Sub');
    expect(state.viewerOpen, isFalse);
    expect(header, findsNothing);
  });

  testWidgets('header shows position; prev / next step', (t) async {
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/b.3mf'));
    expect(t.widget<Text>(position).data, '2 of 3');
    expect(inDetails('b.3mf'), findsOneWidget);

    await t.tap(next);
    await t.pump();
    expect(t.widget<Text>(position).data, '3 of 3');
    expect(inDetails('c.stl'), findsOneWidget);
    expect(find.text('WEB http://x/viewer?f=/r/A/c.stl'), findsOneWidget);
    expect(enabled(t, next), isFalse);
    expect(enabled(t, prev), isTrue);

    await t.tap(prev);
    await t.tap(prev);
    await t.pump();
    expect(t.widget<Text>(position).data, '1 of 3');
    expect(inDetails('a.stl'), findsOneWidget);
    expect(enabled(t, prev), isFalse);
  });

  testWidgets('a single model shows 1 of 1 with both steps disabled', (
    t,
  ) async {
    state.openFolder('/r/Solo');
    await pumpScreen(t);
    await doubleTap(t, card('/r/Solo/only.stl'));
    expect(t.widget<Text>(position).data, '1 of 1');
    expect(enabled(t, prev), isFalse);
    expect(enabled(t, next), isFalse);
  });

  testWidgets('Back returns to the grid with the model selected', (t) async {
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/c.stl'));
    await t.tap(find.byKey(const ValueKey('viewer-back')));
    await t.pump();
    expect(header, findsNothing);
    expect(card('/r/A/c.stl'), findsOneWidget);
    expect(state.selectedPath, '/r/A/c.stl');
  });

  testWidgets('server starting, then failed with Retry', (t) async {
    server.value = const ServerStarting();
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/a.stl'));
    expect(find.text('Starting viewer…'), findsOneWidget);
    expect(find.textContaining('WEB'), findsNothing);

    server.value = const ServerFailed('boom');
    await t.pump();
    expect(find.byKey(const ValueKey('viewer-unavailable')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('viewer-retry')));
    expect(retries, 1);
  });

  testWidgets('double-click on a search result model opens the viewer', (
    t,
  ) async {
    await pumpScreen(t);
    state.setQuery('stl');
    await t.pump();
    final row = find.byKey(const ValueKey('result:/r/A/c.stl'));
    await doubleTap(t, row);
    expect(state.viewerPath, '/r/A/c.stl');
    expect(header, findsOneWidget);
    expect(state.viewerList, [
      for (final h in state.searchResults)
        if (h.path.endsWith('.stl')) h.path,
    ]);
  });
}
