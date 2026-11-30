import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/app/app_state.dart';
import 'package:print_browser/app/settings.dart';
import 'package:print_browser/index/index_db.dart';
import 'package:print_browser/platform/file_actions.dart';
import 'package:print_browser/ui/action_toolbar.dart';

import '../fixtures/fakes.dart';

void main() {
  late Directory tmp;
  late String root;
  late AppState state;
  late FakeActions actions;
  late List<List<String>> copied;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('toolbar_test');
    root = tmp.path;
    state = AppState(
      settings: Settings(),
      settingsFile: File('$root/../toolbar_settings_${tmp.hashCode}.json'),
      openIndex: (r, {previousRoot}) =>
          (db: IndexDb.memory(root: r), indexer: FakeIndexer()),
      writePasteboard: (paths) async => copied.add(paths),
    );
    await state.chooseRoot(root);
    actions = FakeActions();
    copied = [];
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
    final f = state.settingsFile;
    if (f.existsSync()) f.deleteSync();
  });

  Future<void> pump(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ActionToolbar(state: state, actions: actions),
      ),
    ),
  );

  Future<void> tapAll(WidgetTester t) async {
    for (final k in ['action-open', 'action-reveal', 'action-copy']) {
      await t.tap(find.byKey(ValueKey(k)));
    }
    await t.pump();
  }

  testWidgets('acts on the selection', (t) async {
    state.select('$root/loose.stl');
    await pump(t);
    await tapAll(t);
    expect(actions.calls, ['open:$root/loose.stl', 'reveal:$root/loose.stl']);
    expect(copied, [
      ['$root/loose.stl'],
    ]);
  });

  testWidgets('nothing selected opens the open folder; Copy is disabled', (
    t,
  ) async {
    await pump(t);
    await tapAll(t);
    expect(actions.calls, ['open:$root', 'reveal:$root']);
    expect(copied, isEmpty);
    expect(
      t.widget<IconButton>(find.byKey(const ValueKey('action-copy'))).onPressed,
      isNull,
    );
  });

  testWidgets('follows selection changes', (t) async {
    await pump(t);
    state.select('$root/a.stl');
    await t.pump();
    await t.tap(find.byKey(const ValueKey('action-open')));
    await t.pump();
    expect(actions.calls, ['open:$root/a.stl']);
  });

  testWidgets('has tooltips', (t) async {
    await pump(t);
    expect(find.byTooltip('Open'), findsOneWidget);
    expect(find.byTooltip('Show in Finder'), findsOneWidget);
    expect(find.byTooltip('Copy'), findsOneWidget);
  });

  testWidgets('open error shows snackbar', (t) async {
    state.select('$root/loose.stl');
    await pump(t);
    actions.error = FileActionException('nope');
    await t.tap(find.byKey(const ValueKey('action-open')));
    await t.pump();
    expect(find.text('nope'), findsOneWidget);
  });
}
