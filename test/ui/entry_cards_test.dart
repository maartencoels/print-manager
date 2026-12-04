import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:print_browser/core/file_kind.dart';
import 'package:print_browser/index/folder_info.dart';
import 'package:print_browser/index/records.dart';
import 'package:print_browser/library/project_detection.dart';
import 'package:print_browser/ui/entry_cards.dart';

EntryRecord _rec(String name, FileKind kind, {int size = 2048}) => EntryRecord(
  path: '/lib/$name',
  parent: '/lib',
  name: name,
  kind: kind,
  size: size,
  mtimeMs: 1,
);

Future<void> _pump(WidgetTester tester, Widget face, {ThemeData? theme}) =>
    tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Center(child: SizedBox(width: 180, height: 200, child: face)),
        ),
      ),
    );

void main() {
  test('cardKindOf classifies', () {
    final folder = _rec('f', FileKind.folder);
    expect(cardKindOf(folder, FolderRole.project), CardKind.project);
    expect(cardKindOf(folder, FolderRole.category), CardKind.folder);
    expect(cardKindOf(folder, FolderRole.plain), CardKind.folder);
    expect(cardKindOf(folder, FolderRole.part), CardKind.folder);
    expect(
      cardKindOf(_rec('a.stl', FileKind.stl), FolderRole.plain),
      CardKind.file,
    );
  });

  test('labels', () {
    expect(projectCountLabel(1), '1 project');
    expect(projectCountLabel(12), '12 projects');
    expect(typeTag('a.stl'), 'STL');
    expect(typeTag('b.3mf'), '3MF');
    expect(typeTag('README'), isNull);
  });

  testWidgets('mosaic shows one slot per thumb', (tester) async {
    await _pump(
      tester,
      EntryCardFace(
        kind: CardKind.folder,
        entry: _rec('f', FileKind.folder),
        info: const FolderInfo(
          mosaic: ['/no/a.png', '/no/b.png', '/no/c.png'],
          newestMs: 1,
        ),
        title: const Text('f'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('face:folder')), findsOneWidget);
    expect(find.byKey(const ValueKey('mosaic-slot')), findsNWidgets(3));
  });

  testWidgets('empty mosaic shows folder icon', (tester) async {
    await _pump(
      tester,
      EntryCardFace(
        kind: CardKind.folder,
        entry: _rec('f', FileKind.folder),
        info: const FolderInfo(newestMs: 1),
        title: const Text('f'),
      ),
    );
    expect(find.byIcon(Icons.folder), findsOneWidget);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('file face shows type tag', (tester) async {
    await _pump(
      tester,
      EntryCardFace(
        kind: CardKind.file,
        entry: _rec('bracket.stl', FileKind.stl),
        title: const Text('bracket.stl'),
        subtitle: '2.0 kB',
      ),
    );
    expect(find.byKey(const ValueKey('face:file')), findsOneWidget);
    expect(find.text('STL'), findsOneWidget);
  });

  testWidgets('scad card without thumbnail shows the code icon', (
    tester,
  ) async {
    await _pump(
      tester,
      EntryCardFace(
        kind: CardKind.file,
        entry: _rec('box.scad', FileKind.scad),
        title: const Text('box.scad'),
        subtitle: '2.0 kB',
      ),
    );
    expect(find.byIcon(Icons.code), findsOneWidget);
  });

  testWidgets('project selection is distinct', (tester) async {
    Widget face(bool selected) => EntryCardFace(
      kind: CardKind.project,
      entry: _rec('p', FileKind.folder),
      title: const Text('p'),
      subtitle: '3 files',
      selected: selected,
    );
    await _pump(tester, face(false));
    expect(find.byKey(const ValueKey('face:project')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-ring')), findsNothing);
    await _pump(tester, face(true));
    expect(find.byKey(const ValueKey('selection-ring')), findsOneWidget);
  });

  for (final brightness in Brightness.values) {
    testWidgets('all faces render in ${brightness.name} theme', (tester) async {
      final theme = ThemeData(brightness: brightness);
      final faces = [
        for (final selected in [false, true])
          for (final highlighted in [false, true])
            for (final compact in [false, true]) ...[
              EntryCardFace(
                kind: CardKind.folder,
                entry: _rec('f', FileKind.folder),
                info: const FolderInfo(mosaic: ['/no/a.png'], newestMs: 1),
                title: const Text('f'),
                subtitle: '2 projects',
                selected: selected,
                highlighted: highlighted,
                compact: compact,
              ),
              EntryCardFace(
                kind: CardKind.folder,
                entry: _rec('g', FileKind.folder),
                info: const FolderInfo(
                  mosaic: ['/no/a.png', '/no/b.png'],
                  newestMs: 1,
                ),
                title: const Text('g'),
                selected: selected,
                highlighted: highlighted,
                compact: compact,
              ),
              EntryCardFace(
                kind: CardKind.project,
                entry: _rec('p', FileKind.folder),
                title: const Text('p'),
                subtitle: '3 files',
                selected: selected,
                highlighted: highlighted,
                compact: compact,
              ),
              EntryCardFace(
                kind: CardKind.file,
                entry: _rec('a.3mf', FileKind.threeMf),
                title: const Text('a.3mf'),
                subtitle: '1.0 MB',
                selected: selected,
                highlighted: highlighted,
                compact: compact,
              ),
            ],
      ];
      for (final face in faces) {
        final size = face.compact ? const Size(120, 90) : const Size(180, 200);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Center(
                child: SizedBox.fromSize(size: size, child: face),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }
}
