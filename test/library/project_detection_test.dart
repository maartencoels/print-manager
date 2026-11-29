import 'package:flutter_test/flutter_test.dart';
import 'package:print_browser/library/project_detection.dart';

FolderNode n(String path, {List<FolderNode> c = const [], int models = 0}) =>
    FolderNode(path, children: c, directModelCount: models);

void main() {
  final tree = n(
    '/r',
    c: [
      n(
        '/r/Ender 3 mods',
        c: [
          n(
            '/r/Ender 3 mods/43371439',
            c: [
              n('/r/Ender 3 mods/43371439/files', models: 1),
              n('/r/Ender 3 mods/43371439/images'),
            ],
          ),
        ],
      ),
      n('/r/decoratie', c: [n('/r/decoratie/Articulated Tree', models: 5)]),
      n(
        '/r/corona',
        models: 8,
        c: [n('/r/corona/face shield opitmized', models: 2)],
      ),
      n('/r/voor anderen', c: [n('/r/voor anderen/Karl', models: 1)]),
      n('/r/Files', models: 3),
      n('/r/piano', c: [n('/r/piano/docs')]),
    ],
  );

  test('thingiverse layout', () {
    final r = detectRoles(tree);
    expect(r['/r/Ender 3 mods/43371439'], FolderRole.project);
    expect(r['/r/Ender 3 mods/43371439/files'], FolderRole.part);
    expect(r['/r/Ender 3 mods/43371439/images'], FolderRole.part);
    expect(r['/r/Ender 3 mods'], FolderRole.category);
  });

  test('flat project, single-file project', () {
    final r = detectRoles(tree);
    expect(r['/r/decoratie/Articulated Tree'], FolderRole.project);
    expect(r['/r/decoratie'], FolderRole.category);
    expect(r['/r/voor anderen/Karl'], FolderRole.project);
  });

  test('category with loose models', () {
    final r = detectRoles(tree);
    expect(r['/r/corona'], FolderRole.category);
    expect(r['/r/corona/face shield opitmized'], FolderRole.project);
    expect(projectOf('/r/corona/Mask Strap PETG.3mf', r), isNull);
  });

  test('generic name outside a project is plain; no models is plain', () {
    // Spec rule 1 wins over the plan: a generic folder never forms a project
    // on its own, even next to project folders.
    final r = detectRoles(tree);
    expect(r['/r/Files'], FolderRole.plain);
    expect(r['/r/piano/docs'], FolderRole.plain);
    expect(r['/r/piano'], FolderRole.plain);
    expect(r['/r'], FolderRole.category);
  });

  test('force project', () {
    final r = detectRoles(
      tree,
      overrides: {'/r/corona': true, '/r/corona/face shield opitmized': false},
    );
    expect(r['/r/corona'], FolderRole.project);
    expect(r['/r/corona/face shield opitmized'], FolderRole.part);
  });

  test('force not-project', () {
    final r = detectRoles(
      tree,
      overrides: {'/r/decoratie/Articulated Tree': false},
    );
    expect(r['/r/decoratie/Articulated Tree'], FolderRole.plain);
    expect(projectOf('/r/decoratie/Articulated Tree/a.stl', r), isNull);
    final r2 = detectRoles(
      tree,
      overrides: {'/r/Ender 3 mods/43371439': false},
    );
    expect(r2['/r/Ender 3 mods/43371439'], FolderRole.category);
    expect(r2['/r/Ender 3 mods/43371439/files'], FolderRole.plain);
    expect(r2['/r/Ender 3 mods/43371439/images'], FolderRole.plain);
  });

  test('explicit override makes a generic folder a project', () {
    final r = detectRoles(tree, overrides: {'/r/Files': true});
    expect(r['/r/Files'], FolderRole.project);
  });

  test('projectOf', () {
    final r = detectRoles(tree);
    expect(
      projectOf('/r/Ender 3 mods/43371439/files/x.stl', r),
      '/r/Ender 3 mods/43371439',
    );
    expect(
      projectOf('/r/Ender 3 mods/43371439', r),
      '/r/Ender 3 mods/43371439',
    );
  });
}
