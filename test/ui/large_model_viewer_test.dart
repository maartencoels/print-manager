import 'dart:async';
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
  void Function(String key)? webKey;

  /// Stands in for the WebView's own focus.
  late FocusNode webFocus;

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
    webFocus = FocusNode(debugLabel: 'web');
  });

  tearDown(() {
    webFocus.dispose();
    tmp.deleteSync(recursive: true);
  });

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
          previewBuilder: (uri, {onKey}) {
            webKey = onKey;
            return Focus(focusNode: webFocus, child: Text('WEB $uri'));
          },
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

  testWidgets('a scad with a generated model uses the generated URI', (
    t,
  ) async {
    final renderer = FakeScadRenderer();
    state = AppState(
      settings: Settings(),
      settingsFile: File('${tmp.path}/settings2.json'),
      openIndex: (root, {previousRoot}) => (db: db, indexer: FakeIndexer()),
      scad: renderer,
    );
    db.upsert(rec('/r/A/p.scad', FileKind.scad, thumb: '/t/p.png'));
    await t.runAsync(() => state.chooseRoot('/r'));
    state.openFolder('/r/A');
    state.openViewer('/r/A/p.scad', ['/r/A/p.scad']);
    await pumpScreen(t);
    expect(find.text('WEB http://x/viewer?f=/r/A/p.scad'), findsOneWidget);
    unawaited(state.customizerFor('/r/A/p.scad').generate());
    await t.pump();
    await t.pump();
    expect(
      find.text('WEB http://x/viewer?g=/r/A/p.scad.generated.stl'),
      findsOneWidget,
    );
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

  testWidgets('the header toolbar has only the model actions', (t) async {
    await pumpScreen(t);
    await doubleTap(t, card('/r/A/b.3mf'));
    Finder action(String id) => find.byKey(ValueKey('action-$id'));
    for (final id in ['open', 'reveal', 'copy', 'trash']) {
      expect(
        find.descendant(of: header, matching: action(id)),
        findsOneWidget,
        reason: id,
      );
      expect(enabled(t, action(id)), isTrue, reason: id);
    }
    for (final id in ['paste', 'move-here', 'new-folder', 'rename']) {
      expect(action(id), findsNothing, reason: id);
    }

    await t.tap(find.byKey(const ValueKey('viewer-back')));
    await t.pump();
    for (final id in ['open', 'paste', 'new-folder', 'rename', 'trash']) {
      expect(action(id), findsOneWidget, reason: id);
    }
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

  group('keyboard', () {
    final searchField = find.byType(TextField);

    Future<void> search(WidgetTester t, String text) async {
      await t.enterText(searchField, text);
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('Esc closes the viewer and leaves the search untouched', (
      t,
    ) async {
      await pumpScreen(t);
      await search(t, 'stl');
      await doubleTap(t, find.byKey(const ValueKey('result:/r/A/c.stl')));
      expect(state.viewerOpen, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(state.viewerOpen, isFalse);
      expect(state.query, 'stl');
      expect(t.widget<TextField>(searchField).controller!.text, 'stl');
      expect(state.selectedPath, '/r/A/c.stl');

      // Also when the search field itself has focus.
      await doubleTap(t, find.byKey(const ValueKey('result:/r/A/c.stl')));
      await t.tap(searchField);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(state.viewerOpen, isFalse);
      expect(state.query, 'stl');
      expect(t.widget<TextField>(searchField).controller!.text, 'stl');
    });

    testWidgets('Esc with the viewer closed still clears the search', (
      t,
    ) async {
      await pumpScreen(t);
      await search(t, 'stl');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      expect(state.query, '');
      expect(t.widget<TextField>(searchField).controller!.text, '');
    });

    testWidgets('left / right step through the models, clamped', (t) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/b.3mf'));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(state.viewerPath, '/r/A/c.stl');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(state.viewerPath, '/r/A/c.stl');
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(state.viewerPath, '/r/A/a.stl');
      expect(t.widget<Text>(position).data, '1 of 3');
    });

    testWidgets('left / right are left to a focused text field', (t) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/b.3mf'));
      await t.tap(searchField);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump();
      expect(state.viewerPath, '/r/A/b.3mf');
    });

    testWidgets('Enter and Cmd+A do nothing while the viewer is open', (
      t,
    ) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/b.3mf'));
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(state.renamingPath, isNull);
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyA);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
      expect(state.selection, {'/r/A/b.3mf'});
      expect(state.viewerOpen, isTrue);
    });

    testWidgets('keys from inside the web view step and close', (t) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/a.stl'));
      expect(webKey, isNotNull);
      webKey!('ArrowRight');
      await t.pump();
      expect(state.viewerPath, '/r/A/b.3mf');
      expect(find.text('WEB http://x/viewer?f=/r/A/b.3mf'), findsOneWidget);
      webKey!('ArrowLeft');
      await t.pump();
      expect(state.viewerPath, '/r/A/a.stl');
      webKey!('Unknown');
      await t.pump();
      expect(state.viewerPath, '/r/A/a.stl');
      webKey!('Escape');
      await t.pump();
      expect(state.viewerOpen, isFalse);
      expect(card('/r/A/a.stl'), findsOneWidget);
    });

    bool searchFocused(WidgetTester t) =>
        t.widget<TextField>(searchField).focusNode!.hasFocus;

    Future<void> cmdF(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyF);
      await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await t.pump();
    }

    /// The native WebView holds the keyboard while shown; Flutter's focus is
    /// left on the route's scope, outside the screen's shortcut handler.
    Future<void> webViewTakesFocus(WidgetTester t) async {
      webFocus.requestFocus();
      await t.pump();
      webFocus.unfocus(disposition: UnfocusDisposition.scope);
      await t.pump();
      expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());
    }

    testWidgets('after Esc from the web view, Cmd+F still works', (t) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/a.stl'));
      await webViewTakesFocus(t);
      webKey!('Escape');
      await t.pump();
      await t.pump();
      expect(state.viewerOpen, isFalse);
      await cmdF(t);
      expect(searchFocused(t), isTrue);
    });

    testWidgets('after Back, Cmd+F still works', (t) async {
      await pumpScreen(t);
      await doubleTap(t, card('/r/A/a.stl'));
      await webViewTakesFocus(t);
      await t.tap(find.byKey(const ValueKey('viewer-back')));
      await t.pump();
      await t.pump();
      await cmdF(t);
      expect(searchFocused(t), isTrue);
    });

    double gridOffset(WidgetTester t) => t
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(GridView),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;

    testWidgets('closing on a card that is already visible does not scroll', (
      t,
    ) async {
      for (var i = 0; i < 80; i++) {
        db.upsert(
          rec('/r/Many/m${i.toString().padLeft(2, '0')}.stl', FileKind.stl),
        );
      }
      db.upsert(rec('/r/Many', FileKind.folder));
      state.openFolder('/r/Many');
      await pumpScreen(t);
      // A card below the first row that is fully on screen.
      final target = card('/r/Many/m10.stl');
      expect(
        t.getRect(target).top,
        greaterThan(t.getRect(card('/r/Many/m00.stl')).bottom),
      );
      expect(t.getRect(target).bottom, lessThan(1000));
      await doubleTap(t, card('/r/Many/m09.stl'));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await t.pump();
      expect(state.selectedPath, '/r/Many/m10.stl');
      expect(target, findsOneWidget);
      expect(gridOffset(t), 0);
    });

    testWidgets('closing scrolls the shown model into view in the grid', (
      t,
    ) async {
      for (var i = 0; i < 80; i++) {
        db.upsert(
          rec('/r/Many/m${i.toString().padLeft(2, '0')}.stl', FileKind.stl),
        );
      }
      db.upsert(rec('/r/Many', FileKind.folder));
      state.openFolder('/r/Many');
      await pumpScreen(t);
      await doubleTap(t, card('/r/Many/m00.stl'));
      for (var i = 0; i < 79; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await t.pump();
      expect(state.viewerPath, '/r/Many/m79.stl');

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump();
      await t.pump();
      final last = card('/r/Many/m79.stl');
      expect(last, findsOneWidget);
      final r = t.getRect(last);
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(1000));
      expect(card('/r/Many/m00.stl'), findsNothing);
      expect(gridOffset(t), greaterThan(0));
    });
    group('search results', () {
      Finder row(String path) => find.byKey(ValueKey('result:$path'));
      final list = find
          .descendant(
            of: find.byWidgetPredicate(
              (w) => w is ListView && w.padding == const EdgeInsets.all(12),
            ),
            matching: find.byType(Scrollable),
          )
          .first;
      double listOffset(WidgetTester t) =>
          t.state<ScrollableState>(list).position.pixels;

      Future<void> manyResults(WidgetTester t) async {
        for (var i = 0; i < 60; i++) {
          db.upsert(
            rec('/r/Many/q${i.toString().padLeft(2, '0')}.stl', FileKind.stl),
          );
        }
        db.upsert(rec('/r/Many', FileKind.folder));
        await pumpScreen(t);
        await search(t, 'q');
      }

      testWidgets('closing keeps the scroll offset when not stepped', (
        t,
      ) async {
        await manyResults(t);
        t.state<ScrollableState>(list).position.jumpTo(300);
        await t.pump();
        final target = state.searchResults
            .map((h) => h.path)
            .firstWhere((p) => t.any(row(p)) && t.getRect(row(p)).top > 200);
        await doubleTap(t, row(target));
        expect(state.viewerPath, target);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pump();
        expect(listOffset(t), 300);
        expect(state.selectedPath, target);
      });

      testWidgets('closing scrolls the shown model into view', (t) async {
        await manyResults(t);
        final first = state.searchResults.first.path;
        await doubleTap(t, row(first));
        final last = state.viewerList.last;
        expect(row(last), findsNothing);
        for (var i = 0; i < state.viewerList.length; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        }
        await t.pump();
        expect(state.viewerPath, last);

        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        await t.pump();
        await t.pump();
        expect(row(last), findsOneWidget);
        final viewport = t.getRect(list);
        final r = t.getRect(row(last));
        expect(r.top, greaterThanOrEqualTo(viewport.top));
        expect(r.bottom, lessThanOrEqualTo(viewport.bottom));
        expect(listOffset(t), greaterThan(0));
      });
    });
  });
}
